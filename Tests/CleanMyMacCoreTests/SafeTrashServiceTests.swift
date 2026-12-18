import Foundation
import Testing
@testable import CleanMyMacCore

private final class MockTrashExecutor: TrashExecutor, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var trashedURLs: [URL] = []
    let fakeTrashDir: URL

    init(fakeTrashDir: URL) {
        self.fakeTrashDir = fakeTrashDir
    }

    func moveToTrash(_ url: URL, intent: SafetyIntent) async throws -> URL {
        let destination = fakeTrashDir.appendingPathComponent(url.lastPathComponent)
        lock.withLock {
            trashedURLs.append(url)
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

@Suite("SafeTrashService and TrashSessionLog tests")
struct SafeTrashServiceTests {

    private func makeFixture() throws -> (home: URL, fakeTrash: URL, logFile: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacTrashTests-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("Home", isDirectory: true)
        let fakeTrash = base.appendingPathComponent("FakeTrash", isDirectory: true)
        let logFile = base.appendingPathComponent("trash-history.json")
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Caches/com.test.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        return (home, fakeTrash, logFile)
    }

    @Test func rejectsProtectedItemsAndTrashesAllowedItemsOnly() async throws {
        let (home, fakeTrash, logFile) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let safeFile = home.appendingPathComponent("Library/Caches/com.test.app/cache.bin")
        let payload = Data(repeating: 0xAB, count: 4096)
        try payload.write(to: safeFile)

        let protectedDoc = home.appendingPathComponent("Documents/important.txt")
        try Data("do not delete".utf8).write(to: protectedDoc)

        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let mockExecutor = MockTrashExecutor(fakeTrashDir: fakeTrash)
        let sessionLog = TrashSessionLog(storageURL: logFile)
        let trashService = SafeTrashService(
            safetyGuard: guardService,
            executor: mockExecutor,
            sessionLog: sessionLog
        )

        let result = await trashService.trash([
            TrashRequest(url: safeFile, intent: .systemJunk, knownSizeBytes: 4096, sourceFeature: "SystemJunk"),
            TrashRequest(url: protectedDoc, intent: .systemJunk, knownSizeBytes: 13, sourceFeature: "SystemJunk")
        ])

        #expect(result.trashed.count == 1)
        #expect(result.blocked.count == 1)
        #expect(result.failed.isEmpty)
        #expect(result.reclaimedBytes == 4096)
        #expect(result.blocked.first?.reason == .protectedDocuments)

        // Executor never touched protected file
        #expect(mockExecutor.trashedURLs.count == 1)
        #expect(FileManager.default.fileExists(atPath: protectedDoc.path))
        #expect(!FileManager.default.fileExists(atPath: safeFile.path))
        #expect(FileManager.default.fileExists(atPath: fakeTrash.appendingPathComponent("cache.bin").path))

        // Session log persisted accurately
        let entries = await sessionLog.recentEntries()
        #expect(entries.count == 1)
        #expect(entries.first?.byteSize == 4096)
        #expect(entries.first?.sourceFeature == "SystemJunk")

        // Reloading from disk preserves entries
        let reloadedLog = TrashSessionLog(storageURL: logFile)
        let reloadedEntries = await reloadedLog.recentEntries()
        #expect(reloadedEntries.count == 1)
        #expect(reloadedEntries.first?.originalPath == entries.first?.originalPath)
    }

    @Test func trashSessionLogEnforcesMaxCap() async throws {
        let (home, _, logFile) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: home.deletingLastPathComponent()) }

        let sessionLog = TrashSessionLog(storageURL: logFile, maxEntries: 5)
        for i in 0..<8 {
            await sessionLog.append(
                TrashLogEntry(
                    originalPath: "/tmp/file-\(i)",
                    trashPath: "/Users/test/.Trash/file-\(i)",
                    byteSize: UInt64(i * 100),
                    sourceFeature: "Test"
                )
            )
        }
        let entries = await sessionLog.recentEntries()
        #expect(entries.count == 5)
        #expect(entries.first?.originalPath == "/tmp/file-7")
    }
}
