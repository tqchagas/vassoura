import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("LargeOldFileService tests")
struct LargeOldFileServiceTests {

    private func writeFile(_ url: URL, size: Int, modifiedDaysAgo: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: size).write(to: url)
        let date = Date().addingTimeInterval(TimeInterval(-modifiedDaysAgo * 86_400))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test func filtersBySizeCategoryAgeAndExcludesProtectedSubtrees() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacLargeOldTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        // Protected Documents file — MUST be excluded
        try writeFile(home.appendingPathComponent("Documents/huge-secret.mov"), size: 200_000, modifiedDaysAgo: 200)

        // Protected Photos library — MUST be excluded
        try writeFile(home.appendingPathComponent("Pictures/Photos Library.photoslibrary/originals/pic.heic"), size: 200_000, modifiedDaysAgo: 200)

        // Cleanable files in Downloads/Movies
        try writeFile(home.appendingPathComponent("Movies/old-clip.mp4"), size: 120_000, modifiedDaysAgo: 120)
        try writeFile(home.appendingPathComponent("Downloads/installer.dmg"), size: 90_000, modifiedDaysAgo: 45)
        try writeFile(home.appendingPathComponent("Downloads/recent-archive.zip"), size: 100_000, modifiedDaysAgo: 5)
        try writeFile(home.appendingPathComponent("Downloads/small.txt"), size: 2_048, modifiedDaysAgo: 400)

        // Package bundle (.xcarchive) treated atomically, not exposing inner binary
        try writeFile(home.appendingPathComponent("Downloads/OldBuild.xcarchive/Products/App.bin"), size: 150_000, modifiedDaysAgo: 100)

        let safetyGuard = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let scanner = FastDiskScanner()
        let scanResult = try await scanner.scanTree(rootURL: home, safetyGuard: safetyGuard)

        let service = LargeOldFileService(safetyGuard: safetyGuard)

        // Filter >= 50 KB, all categories, any age
        let allLarge = service.extractItems(
            from: scanResult.arena,
            filter: LargeOldFilter(
                minSizeBytes: 50_000,
                category: .all,
                age: .any,
                sortOrder: .largestFirst
            )
        )

        let names = allLarge.map(\.name)
        #expect(!names.contains("huge-secret.mov"))
        #expect(!names.contains("pic.heic"))
        #expect(!names.contains("small.txt"))
        #expect(!names.contains("App.bin")) // package interior NOT exposed
        #expect(names.contains("OldBuild.xcarchive")) // package reported atomically
        #expect(names.contains("old-clip.mp4"))
        #expect(names.contains("installer.dmg"))
        #expect(names.contains("recent-archive.zip"))

        // Filter by category: diskImage
        let diskImages = service.extractItems(
            from: scanResult.arena,
            filter: LargeOldFilter(minSizeBytes: 50_000, category: .diskImages, age: .any)
        )
        #expect(diskImages.map(\.name) == ["installer.dmg"])

        // Filter by category: video
        let videos = service.extractItems(
            from: scanResult.arena,
            filter: LargeOldFilter(minSizeBytes: 50_000, category: .videos, age: .any)
        )
        #expect(videos.map(\.name) == ["old-clip.mp4"])

        // Filter by age > 90 days (uses modification date since test just created files; we pass referenceDate)
        let oldOnly = service.extractItems(
            from: scanResult.arena,
            filter: LargeOldFilter(minSizeBytes: 50_000, category: .all, age: .olderThan90Days),
            useModificationDateOnly: true
        )
        let oldNames = Set(oldOnly.map(\.name))
        #expect(oldNames.contains("old-clip.mp4"))
        #expect(!oldNames.contains("recent-archive.zip"))
        #expect(!oldNames.contains("installer.dmg"))
    }
}
