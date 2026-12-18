import Foundation
import Testing
@testable import CleanMyMacCore

private struct StubVolumeCapacityProvider: VolumeCapacityProviding {
    let snapshot: VolumeCapacitySnapshot
    func readVolumeCapacity(for url: URL) -> VolumeCapacitySnapshot { snapshot }
}

private struct StubLeftoverDetector: LeftoverDetecting {
    let items: [LeftoverItem]
    func scanLeftovers() async -> [LeftoverItem] { items }
}

private final class RecordingTrashExecutor: TrashExecutor, @unchecked Sendable {
    let fakeTrashDir: URL
    init(fakeTrashDir: URL) { self.fakeTrashDir = fakeTrashDir }
    func moveToTrash(_ url: URL, intent: SafetyIntent) async throws -> URL {
        let dest = fakeTrashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: dest)
        return dest
    }
}

@Suite("SmartScanService and VolumeCapacityService tests")
struct SmartScanServiceTests {

    @Test func liveVolumeCapacityReturnsReasonableValues() {
        let service = VolumeCapacityService()
        let snap = service.readVolumeCapacity(for: URL(fileURLWithPath: "/"))
        #expect(snap.totalBytes > 0)
        #expect(snap.freeBytes > 0)
        #expect(snap.usedBytes <= snap.totalBytes)
    }

    @Test func aggregatesJunkLeftoversAndProjectedFreeSpace() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacSmartScanTests-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("Home", isDirectory: true)
        let fakeTrash = base.appendingPathComponent("FakeTrash", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let cacheFile = home.appendingPathComponent("Library/Caches/com.old.app/data.bin")
        let leftoverDir = home.appendingPathComponent("Library/Application Support/com.deleted.app")
        let leftoverFile = leftoverDir.appendingPathComponent("state.db")
        try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: leftoverDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 32_768).write(to: cacheFile)
        try Data(repeating: 0xBB, count: 16_384).write(to: leftoverFile)

        let safetyGuard = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let junkScanner = SystemJunkScanner(
            homeDirectoryURL: home,
            safetyGuard: safetyGuard,
            runningBundleIDsProvider: { [] }
        )

        let highConfidenceLeftover = LeftoverItem(
            name: "com.deleted.app",
            url: leftoverDir,
            sizeBytes: 16_384,
            confidence: .high,
            locationLabel: "Application Support"
        )
        let mediumConfidenceLeftover = LeftoverItem(
            name: "MaybeApp",
            url: home.appendingPathComponent("Library/Application Support/MaybeApp"),
            sizeBytes: 99_999,
            confidence: .medium,
            locationLabel: "Application Support"
        )

        let fakeCapacity = VolumeCapacitySnapshot(
            totalBytes: 1_000_000_000_000,
            freeBytes: 200_000_000_000,
            importantAvailableBytes: 210_000_000_000
        )

        let trashService = SafeTrashService(
            safetyGuard: safetyGuard,
            executor: RecordingTrashExecutor(fakeTrashDir: fakeTrash),
            sessionLog: TrashSessionLog(storageURL: base.appendingPathComponent("log.json"))
        )

        let smartScan = SmartScanService(
            junkScanner: junkScanner,
            leftoverDetector: StubLeftoverDetector(items: [highConfidenceLeftover, mediumConfidenceLeftover]),
            volumeCapacityProvider: StubVolumeCapacityProvider(snapshot: fakeCapacity),
            trashService: trashService
        )

        let summary = await smartScan.runSmartScan()

        #expect(summary.junkReport.defaultSelectedBytes >= 32_768)
        #expect(summary.highConfidenceLeftovers.count == 1)
        #expect(summary.leftoversBytes == 16_384)
        #expect(summary.totalReclaimableBytes == summary.junkReport.defaultSelectedBytes + 16_384)
        #expect(summary.projectedFreeBytes == fakeCapacity.importantAvailableBytes + summary.totalReclaimableBytes)

        // Cleaning Smart Scan trashes both safe junk and high-confidence leftovers (not medium)
        let cleanResult = await smartScan.clean(summary: summary)
        #expect(cleanResult.trashed.count == 2)
        #expect(cleanResult.blocked.isEmpty)
        #expect(cleanResult.failed.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cacheFile.deletingLastPathComponent().path))
        #expect(!FileManager.default.fileExists(atPath: leftoverDir.path))
    }
}
