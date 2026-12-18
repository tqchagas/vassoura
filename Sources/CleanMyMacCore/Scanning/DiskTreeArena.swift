import Foundation

public struct DiskNodeFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let directory = DiskNodeFlags(rawValue: 1 << 0)
    public static let symlink = DiskNodeFlags(rawValue: 1 << 1)
    public static let packageBundle = DiskNodeFlags(rawValue: 1 << 2)
    public static let protected = DiskNodeFlags(rawValue: 1 << 3)
    public static let removed = DiskNodeFlags(rawValue: 1 << 4)
}

public struct DiskNode: Sendable, Hashable {
    public var parentIndex: Int32
    public var firstChild: Int32
    public var nextSibling: Int32
    public var nameOffset: UInt32
    public var nameLength: UInt16
    public var flags: DiskNodeFlags
    public var allocatedSize: UInt64
    public var itemCount: UInt32
    public var modifiedTimestamp: Int64
    public var accessedTimestamp: Int64

    public var isDirectory: Bool { flags.contains(.directory) }
    public var isSymlink: Bool { flags.contains(.symlink) }
    public var isPackageBundle: Bool { flags.contains(.packageBundle) }
    public var isProtected: Bool { flags.contains(.protected) }
    public var isRemoved: Bool { flags.contains(.removed) }

    public init(
        parentIndex: Int32,
        firstChild: Int32 = -1,
        nextSibling: Int32 = -1,
        nameOffset: UInt32,
        nameLength: UInt16,
        flags: DiskNodeFlags,
        allocatedSize: UInt64,
        itemCount: UInt32,
        modifiedTimestamp: Int64,
        accessedTimestamp: Int64
    ) {
        self.parentIndex = parentIndex
        self.firstChild = firstChild
        self.nextSibling = nextSibling
        self.nameOffset = nameOffset
        self.nameLength = nameLength
        self.flags = flags
        self.allocatedSize = allocatedSize
        self.itemCount = itemCount
        self.modifiedTimestamp = modifiedTimestamp
        self.accessedTimestamp = accessedTimestamp
    }
}

/// Compact flat arena holding millions of scanned filesystem entries with minimal ARC overhead.
public struct DiskTreeArena: Sendable {
    public let rootURL: URL
    public var nodes: [DiskNode]
    public var nameBuffer: ContiguousArray<UInt8>

    public init(rootURL: URL, nodes: [DiskNode] = [], nameBuffer: ContiguousArray<UInt8> = []) {
        self.rootURL = rootURL.standardizedFileURL
        self.nodes = nodes
        self.nameBuffer = nameBuffer
    }

    public func name(for nodeIndex: Int32) -> String {
        let idx = Int(nodeIndex)
        guard idx >= 0 && idx < nodes.count else { return "" }
        if idx == 0 {
            let last = rootURL.lastPathComponent
            return last.isEmpty ? "/" : last
        }
        let node = nodes[idx]
        let start = Int(node.nameOffset)
        let end = start + Int(node.nameLength)
        guard start >= 0 && end <= nameBuffer.count else { return "" }
        return String(decoding: nameBuffer[start..<end], as: UTF8.self)
    }

    public func url(for nodeIndex: Int32) -> URL {
        let idx = Int(nodeIndex)
        guard idx > 0 && idx < nodes.count else { return rootURL }

        var parts: [String] = []
        var cursor = nodeIndex
        while cursor > 0 {
            parts.append(name(for: cursor))
            cursor = nodes[Int(cursor)].parentIndex
        }

        var result = rootURL
        for part in parts.reversed() {
            result.appendPathComponent(part)
        }
        return result
    }

    public func children(of nodeIndex: Int32) -> [Int32] {
        let idx = Int(nodeIndex)
        guard idx >= 0 && idx < nodes.count else { return [] }
        var result: [Int32] = []
        var child = nodes[idx].firstChild
        while child >= 0 {
            if !nodes[Int(child)].isRemoved {
                result.append(child)
            }
            child = nodes[Int(child)].nextSibling
        }
        return result
    }

    /// Updates node and all ancestors in-place after moving a node to Trash so Space Lens
    /// reflects freed space immediately without requiring a full rescan.
    public mutating func markRemoved(nodeIndex: Int32) {
        let idx = Int(nodeIndex)
        guard idx > 0 && idx < nodes.count else { return }
        guard !nodes[idx].isRemoved else { return }

        let removedSize = nodes[idx].allocatedSize
        let removedCount = max(1, nodes[idx].itemCount)

        nodes[idx].flags.insert(.removed)
        nodes[idx].allocatedSize = 0
        nodes[idx].itemCount = 0

        var parent = nodes[idx].parentIndex
        while parent >= 0 {
            let pIdx = Int(parent)
            nodes[pIdx].allocatedSize = nodes[pIdx].allocatedSize >= removedSize
                ? nodes[pIdx].allocatedSize - removedSize
                : 0
            nodes[pIdx].itemCount = nodes[pIdx].itemCount >= removedCount
                ? nodes[pIdx].itemCount - removedCount
                : 0
            parent = nodes[pIdx].parentIndex
        }
    }
}
