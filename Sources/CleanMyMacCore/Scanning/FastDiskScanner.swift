import CSystemScanner
import Foundation

public struct ScanProgress: Sendable, Hashable {
    public let itemsScanned: Int
    public let bytesScanned: UInt64
    public let currentPath: String

    public init(itemsScanned: Int, bytesScanned: UInt64, currentPath: String) {
        self.itemsScanned = itemsScanned
        self.bytesScanned = bytesScanned
        self.currentPath = currentPath
    }
}

public struct DiskScanResult: Sendable {
    public var arena: DiskTreeArena
    public let totalItems: Int
    public let totalAllocatedBytes: UInt64
    public let inaccessibleCount: Int
    public let durationSeconds: Double

    public init(
        arena: DiskTreeArena,
        totalItems: Int,
        totalAllocatedBytes: UInt64,
        inaccessibleCount: Int,
        durationSeconds: Double
    ) {
        self.arena = arena
        self.totalItems = totalItems
        self.totalAllocatedBytes = totalAllocatedBytes
        self.inaccessibleCount = inaccessibleCount
        self.durationSeconds = durationSeconds
    }
}

public struct DirectoryMeasurement: Sendable, Hashable {
    public let allocatedSize: UInt64
    public let itemCount: Int
    public let inaccessibleCount: Int

    public init(allocatedSize: UInt64, itemCount: Int, inaccessibleCount: Int = 0) {
        self.allocatedSize = allocatedSize
        self.itemCount = itemCount
        self.inaccessibleCount = inaccessibleCount
    }
}

/// High-performance APFS directory scanner backed by C `getattrlistbulk`.
/// Uses bounded parallel workers, hardlink deduplication via inode (`ATTR_FILE_LINKCOUNT > 1`),
/// and never follows symlinks (`O_NOFOLLOW`).
public struct FastDiskScanner: Sendable {
    private static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "xcarchive", "framework", "bundle", "pkg", "kext", "appex", "playground"
    ]

    private static let virtualSkipPaths: Set<String> = [
        "/dev",
        "/System/Volumes/Data",
        "/.Spotlight-V100",
        "/.fseventsd",
        "/Volumes"
    ]

    public let maxConcurrency: Int

    public init(maxConcurrency: Int = min(max(ProcessInfo.processInfo.activeProcessorCount, 4), 10)) {
        self.maxConcurrency = maxConcurrency
    }

    public func scanTree(
        rootURL: URL,
        safetyGuard: SafetyGuard? = nil,
        skipSubtrees: Set<String> = [],
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> DiskScanResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        let canonicalRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = canonicalRoot.path

        var rootDev: UInt64 = 0
        let hasDev = (cmm_get_dev(rootPath, &rootDev) == 0)

        let state = TreeScanState(
            rootURL: canonicalRoot,
            rootDev: rootDev,
            checkDev: hasDev,
            safetyGuard: safetyGuard,
            skipSubtrees: skipSubtrees.union(rootPath == "/" ? Self.virtualSkipPaths : []),
            onProgress: onProgress
        )

        state.enqueue(dirPath: rootPath, parentIndex: 0)

        let workers = maxConcurrency
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<workers {
                group.addTask {
                    try state.runWorkerLoop()
                }
            }
            try await group.waitForAll()
        }

        let (arena, totalItems, inaccessibleCount) = state.finalizeArena()
        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        let totalBytes = arena.nodes.first?.allocatedSize ?? 0

        return DiskScanResult(
            arena: arena,
            totalItems: totalItems,
            totalAllocatedBytes: totalBytes,
            inaccessibleCount: inaccessibleCount,
            durationSeconds: elapsed
        )
    }

    /// Lightweight measurement path for System Junk and Smart Scan without constructing a full node arena.
    public func measureDirectory(url: URL) async -> DirectoryMeasurement {
        let canonical = url.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDir) else {
            return DirectoryMeasurement(allocatedSize: 0, itemCount: 0)
        }

        if !isDir.boolValue {
            if let values = try? canonical.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]),
               let bytes = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize,
               bytes > 0 {
                return DirectoryMeasurement(allocatedSize: UInt64(bytes), itemCount: 1)
            }
            return DirectoryMeasurement(allocatedSize: 0, itemCount: 1)
        }

        let rootPath = canonical.resolvingSymlinksInPath().path
        var rootDev: UInt64 = 0
        let hasDev = (cmm_get_dev(rootPath, &rootDev) == 0)

        let state = MeasureState(rootDev: rootDev, checkDev: hasDev)
        state.enqueue(rootPath)

        let workers = min(maxConcurrency, 6)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workers {
                group.addTask {
                    state.runWorkerLoop()
                }
            }
            await group.waitForAll()
        }

        return state.result()
    }
}

// MARK: - Internal Lock-Protected Worker States

private final class TreeScanState: @unchecked Sendable {
    private struct WorkItem {
        let dirPath: String
        let parentIndex: Int32
    }

    private struct LocalEntry {
        let nameBytes: [UInt8]
        let objType: UInt8
        let fileID: UInt64
        let size: UInt64
        let linkCount: UInt32
        let modTime: Int64
        let accTime: Int64
    }

    private let condition = NSCondition()
    private var queue: [WorkItem] = []
    private var activeWorkers = 0
    private var cancelled = false

    private let arenaLock = NSLock()
    private var nodes: [DiskNode]
    private var nameBuffer: ContiguousArray<UInt8>
    private var seenHardlinks: Set<UInt64> = []
    private var totalItems = 0
    private var totalBytes: UInt64 = 0
    private var inaccessibleCount = 0
    private var lastProgressTime: CFAbsoluteTime = 0

    let rootURL: URL
    let rootDev: UInt64
    let checkDev: Bool
    let safetyGuard: SafetyGuard?
    let skipSubtrees: Set<String>
    let onProgress: (@Sendable (ScanProgress) -> Void)?

    init(
        rootURL: URL,
        rootDev: UInt64,
        checkDev: Bool,
        safetyGuard: SafetyGuard?,
        skipSubtrees: Set<String>,
        onProgress: (@Sendable (ScanProgress) -> Void)?
    ) {
        self.rootURL = rootURL
        self.rootDev = rootDev
        self.checkDev = checkDev
        self.safetyGuard = safetyGuard
        self.skipSubtrees = skipSubtrees
        self.onProgress = onProgress

        self.nodes = [
            DiskNode(
                parentIndex: -1,
                nameOffset: 0,
                nameLength: 0,
                flags: [.directory],
                allocatedSize: 0,
                itemCount: 0,
                modifiedTimestamp: 0,
                accessedTimestamp: 0
            )
        ]
        self.nodes.reserveCapacity(4096)
        self.nameBuffer = ContiguousArray<UInt8>()
        self.nameBuffer.reserveCapacity(65_536)
    }

    func enqueue(dirPath: String, parentIndex: Int32) {
        condition.lock()
        queue.append(WorkItem(dirPath: dirPath, parentIndex: parentIndex))
        condition.signal()
        condition.unlock()
    }

    private func popWork() -> WorkItem? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if cancelled { return nil }
            if let item = queue.popLast() {
                activeWorkers += 1
                return item
            }
            if activeWorkers == 0 {
                condition.broadcast()
                return nil
            }
            condition.wait()
        }
    }

    private func finishWork(newItems: [WorkItem]) {
        condition.lock()
        activeWorkers -= 1
        if !newItems.isEmpty && !cancelled {
            queue.append(contentsOf: newItems)
            condition.broadcast()
        } else if activeWorkers == 0 && queue.isEmpty {
            condition.broadcast()
        }
        condition.unlock()
    }

    func runWorkerLoop() throws {
        while let work = popWork() {
            if Task.isCancelled {
                condition.lock()
                cancelled = true
                activeWorkers -= 1
                condition.broadcast()
                condition.unlock()
                throw CancellationError()
            }

            var batch: [LocalEntry] = []
            batch.reserveCapacity(64)

            let err = withUnsafeMutablePointer(to: &batch) { batchPtr in
                cmm_scan_directory(
                    work.dirPath,
                    rootDev,
                    checkDev ? 1 : 0,
                    { entryPtr, ctx in
                        guard let entryPtr, let ctx else { return 0 }
                        let e = entryPtr.pointee
                        guard let namePtr = e.name, e.name_len > 0 else { return 0 }
                        let len = Int(e.name_len)
                        // Skip "." and ".."
                        if len == 1 && namePtr[0] == 46 { return 0 }
                        if len == 2 && namePtr[0] == 46 && namePtr[1] == 46 { return 0 }

                        let rawBuffer = UnsafeRawBufferPointer(start: namePtr, count: len)
                        let bytes = Array(rawBuffer)
                        let size = e.alloc_size > 0 ? e.alloc_size : e.total_size

                        let listPtr = ctx.assumingMemoryBound(to: [LocalEntry].self)
                        listPtr.pointee.append(
                            LocalEntry(
                                nameBytes: bytes,
                                objType: e.obj_type,
                                fileID: e.file_id,
                                size: size,
                                linkCount: e.link_count,
                                modTime: e.mod_time,
                                accTime: e.acc_time
                            )
                        )
                        return 0
                    },
                    batchPtr
                )
            }

            if err != 0 {
                if err == EACCES || err == EPERM {
                    arenaLock.withLock {
                        inaccessibleCount += 1
                    }
                }
                finishWork(newItems: [])
                continue
            }

            var subDirs: [WorkItem] = []
            var progressSnapshot: ScanProgress?

            arenaLock.lock()
            let basePrefix = work.dirPath == "/" ? "" : work.dirPath
            for entry in batch {
                let nameOffset = UInt32(nameBuffer.count)
                let nameLength = UInt16(min(entry.nameBytes.count, Int(UInt16.max)))
                nameBuffer.append(contentsOf: entry.nameBytes.prefix(Int(nameLength)))

                var flags: DiskNodeFlags = []
                var effectiveSize: UInt64 = 0
                let isDir = entry.objType == UInt8(CMM_OBJ_DIR.rawValue)
                let isSymlink = entry.objType == UInt8(CMM_OBJ_SYMLINK.rawValue)

                if isDir {
                    flags.insert(.directory)
                } else if isSymlink {
                    flags.insert(.symlink)
                } else if entry.objType == UInt8(CMM_OBJ_FILE.rawValue) {
                    if entry.linkCount > 1 && entry.fileID != 0 {
                        if seenHardlinks.insert(entry.fileID).inserted {
                            effectiveSize = entry.size
                        } else {
                            effectiveSize = 0
                        }
                    } else {
                        effectiveSize = entry.size
                    }
                }

                let nameStr = String(decoding: entry.nameBytes, as: UTF8.self)
                let childPath = basePrefix + "/" + nameStr

                if isDir {
                    if let dotIdx = nameStr.lastIndex(of: ".") {
                        let ext = String(nameStr[nameStr.index(after: dotIdx)...]).lowercased()
                        if Self.packageExtensions.contains(ext) {
                            flags.insert(.packageBundle)
                        }
                    }
                }

                if let safetyGuard, safetyGuard.isProtectedSubtree(URL(fileURLWithPath: childPath)) {
                    flags.insert(.protected)
                }

                let newIndex = Int32(nodes.count)
                let prevFirst = nodes[Int(work.parentIndex)].firstChild
                nodes.append(
                    DiskNode(
                        parentIndex: work.parentIndex,
                        firstChild: -1,
                        nextSibling: prevFirst,
                        nameOffset: nameOffset,
                        nameLength: nameLength,
                        flags: flags,
                        allocatedSize: effectiveSize,
                        itemCount: isDir ? 0 : 1,
                        modifiedTimestamp: entry.modTime,
                        accessedTimestamp: entry.accTime
                    )
                )
                nodes[Int(work.parentIndex)].firstChild = newIndex

                totalItems += 1
                totalBytes += effectiveSize

                if isDir && !skipSubtrees.contains(childPath) {
                    subDirs.append(WorkItem(dirPath: childPath, parentIndex: newIndex))
                }
            }

            if onProgress != nil {
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastProgressTime >= 0.1 {
                    lastProgressTime = now
                    progressSnapshot = ScanProgress(
                        itemsScanned: totalItems,
                        bytesScanned: totalBytes,
                        currentPath: work.dirPath
                    )
                }
            }
            arenaLock.unlock()

            if let snapshot = progressSnapshot {
                onProgress?(snapshot)
            }

            finishWork(newItems: subDirs)
        }
    }

    private static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "xcarchive", "framework", "bundle", "pkg", "kext", "appex", "playground"
    ]

    func finalizeArena() -> (DiskTreeArena, Int, Int) {
        arenaLock.lock()
        defer { arenaLock.unlock() }

        // Bottom-up aggregation: every child always has a higher index than its parent
        // because parents are inserted before their children are enqueued.
        if nodes.count > 1 {
            for idx in stride(from: nodes.count - 1, through: 1, by: -1) {
                let parent = Int(nodes[idx].parentIndex)
                if parent >= 0 {
                    nodes[parent].allocatedSize &+= nodes[idx].allocatedSize
                    let childCount = nodes[idx].isDirectory ? (nodes[idx].itemCount &+ 1) : 1
                    nodes[parent].itemCount &+= childCount
                }
            }
        }

        let arena = DiskTreeArena(rootURL: rootURL, nodes: nodes, nameBuffer: nameBuffer)
        return (arena, totalItems, inaccessibleCount)
    }
}

private final class MeasureState: @unchecked Sendable {
    private let condition = NSCondition()
    private var queue: [String] = []
    private var activeWorkers = 0

    private let statsLock = NSLock()
    private var totalBytes: UInt64 = 0
    private var totalItems = 0
    private var inaccessibleCount = 0
    private var seenHardlinks: Set<UInt64> = []

    let rootDev: UInt64
    let checkDev: Bool

    init(rootDev: UInt64, checkDev: Bool) {
        self.rootDev = rootDev
        self.checkDev = checkDev
    }

    func enqueue(_ path: String) {
        condition.lock()
        queue.append(path)
        condition.signal()
        condition.unlock()
    }

    private func popWork() -> String? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let path = queue.popLast() {
                activeWorkers += 1
                return path
            }
            if activeWorkers == 0 {
                condition.broadcast()
                return nil
            }
            condition.wait()
        }
    }

    private func finishWork(_ subDirs: [String]) {
        condition.lock()
        activeWorkers -= 1
        if !subDirs.isEmpty {
            queue.append(contentsOf: subDirs)
            condition.broadcast()
        } else if activeWorkers == 0 && queue.isEmpty {
            condition.broadcast()
        }
        condition.unlock()
    }

    func runWorkerLoop() {
        while let dirPath = popWork() {
            if Task.isCancelled {
                finishWork([])
                return
            }

            struct LocalBatch {
                var subDirs: [String] = []
                var bytes: UInt64 = 0
                var items: Int = 0
                var hardlinks: [(UInt64, UInt64)] = []
                let prefix: String
            }

            var batch = LocalBatch(prefix: dirPath == "/" ? "" : dirPath)

            let err = withUnsafeMutablePointer(to: &batch) { batchPtr in
                cmm_scan_directory(
                    dirPath,
                    rootDev,
                    checkDev ? 1 : 0,
                    { entryPtr, ctx in
                        guard let entryPtr, let ctx else { return 0 }
                        let e = entryPtr.pointee
                        guard let namePtr = e.name, e.name_len > 0 else { return 0 }
                        let len = Int(e.name_len)
                        if len == 1 && namePtr[0] == 46 { return 0 }
                        if len == 2 && namePtr[0] == 46 && namePtr[1] == 46 { return 0 }

                        let b = ctx.assumingMemoryBound(to: LocalBatch.self)
                        b.pointee.items += 1

                        if e.obj_type == UInt8(CMM_OBJ_DIR.rawValue) {
                            let rawBuffer = UnsafeRawBufferPointer(start: namePtr, count: len)
                            let name = String(decoding: rawBuffer, as: UTF8.self)
                            b.pointee.subDirs.append(b.pointee.prefix + "/" + name)
                        } else if e.obj_type == UInt8(CMM_OBJ_FILE.rawValue) {
                            let size = e.alloc_size > 0 ? e.alloc_size : e.total_size
                            if e.link_count > 1 && e.file_id != 0 {
                                b.pointee.hardlinks.append((e.file_id, size))
                            } else {
                                b.pointee.bytes &+= size
                            }
                        }
                        return 0
                    },
                    batchPtr
                )
            }

            if err != 0 {
                if err == EACCES || err == EPERM {
                    statsLock.withLock { inaccessibleCount += 1 }
                }
                finishWork([])
                continue
            }

            statsLock.lock()
            totalBytes &+= batch.bytes
            totalItems += batch.items
            for (fid, sz) in batch.hardlinks {
                if seenHardlinks.insert(fid).inserted {
                    totalBytes &+= sz
                }
            }
            statsLock.unlock()

            finishWork(batch.subDirs)
        }
    }

    func result() -> DirectoryMeasurement {
        statsLock.withLock {
            DirectoryMeasurement(
                allocatedSize: totalBytes,
                itemCount: totalItems,
                inaccessibleCount: inaccessibleCount
            )
        }
    }
}
