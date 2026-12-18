import Foundation
import Testing
@testable import CleanMyMacCore

private final class FakeTrashExecutor: TrashExecutor, @unchecked Sendable {
    let fakeTrashDir: URL
    init(fakeTrashDir: URL) { self.fakeTrashDir = fakeTrashDir }
    func moveToTrash(_ url: URL, intent: SafetyIntent) async throws -> URL {
        let dest = fakeTrashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: dest)
        return dest
    }
}

@Suite("Uninstaller and LeftoverDetector tests")
struct UninstallerAndLeftoversTests {

    private func createFakeApp(
        at appURL: URL,
        bundleID: String,
        displayName: String,
        version: String = "1.0.0",
        sparkleFeed: String? = nil,
        hasMASReceipt: Bool = false,
        payloadSize: Int = 16_384
    ) throws {
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)

        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleDisplayName": displayName,
            "CFBundleName": displayName,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": "100"
        ]
        if let sparkleFeed {
            plist["SUFeedURL"] = sparkleFeed
        }
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        try Data(repeating: 0x10, count: payloadSize).write(to: macOS.appendingPathComponent(displayName))

        if hasMASReceipt {
            let receiptDir = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
            try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
            try Data("receipt".utf8).write(to: receiptDir.appendingPathComponent("receipt"))
        }
    }

    private func writeFile(_ url: URL, size: Int = 8_192) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x44, count: size).write(to: url)
    }

    @Test func discoversAppsMapsLibraryFootprintProtectsSharedGroupAndUninstallsToTrash() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacUninstallerTests-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("Home", isDirectory: true)
        let userApps = home.appendingPathComponent("Applications", isDirectory: true)
        let fakeTrash = base.appendingPathComponent("FakeTrash", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try FileManager.default.createDirectory(at: userApps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)

        // App 1: Target to uninstall (Sparkle)
        let app1URL = userApps.appendingPathComponent("PixelForge.app")
        try createFakeApp(
            at: app1URL,
            bundleID: "com.acme.pixelforge",
            displayName: "PixelForge",
            version: "2.4.1",
            sparkleFeed: "https://example.com/appcast.xml"
        )

        // App 2: Vendor subfolder app (App Store)
        let app2URL = userApps.appendingPathComponent("AcmeSuite/AudioCraft.app")
        try createFakeApp(
            at: app2URL,
            bundleID: "com.acme.audiocraft",
            displayName: "AudioCraft",
            version: "1.2",
            hasMASReceipt: true
        )

        // Library footprint for PixelForge
        try writeFile(home.appendingPathComponent("Library/Application Support/PixelForge/db.sqlite"))
        try writeFile(home.appendingPathComponent("Library/Caches/com.acme.pixelforge/img.cache"))
        try writeFile(home.appendingPathComponent("Library/Preferences/com.acme.pixelforge.plist"))
        try writeFile(home.appendingPathComponent("Library/Saved Application State/com.acme.pixelforge.savedState/window.data"))
        try writeFile(home.appendingPathComponent("Library/Logs/PixelForge/run.log"))
        // Exclusive group container vs shared group container
        try writeFile(home.appendingPathComponent("Library/Group Containers/TEAM123.com.acme.pixelforge/local.db"))
        try writeFile(home.appendingPathComponent("Library/Group Containers/TEAM123.com.acme.shared/shared.db"))

        let safetyGuard = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let discovery = AppDiscoveryService(
            searchRoots: [userApps],
            homeDirectoryURL: home,
            safetyGuard: safetyGuard,
            sharedGroupsOverride: [
                "com.acme.pixelforge": ["TEAM123.com.acme.pixelforge", "TEAM123.com.acme.shared"],
                "com.acme.audiocraft": ["TEAM123.com.acme.shared"]
            ]
        )

        let apps = await discovery.discoverInstalledApps()
        #expect(apps.count == 2)

        let pixelForge = try #require(apps.first { $0.bundleIdentifier == "com.acme.pixelforge" })
        #expect(pixelForge.source == .sparkle)
        #expect(pixelForge.version == "2.4.1")

        let audioCraft = try #require(apps.first { $0.bundleIdentifier == "com.acme.audiocraft" })
        #expect(audioCraft.source == .appStore)

        let relatedPaths = pixelForge.relatedFiles.map(\.url.path)
        #expect(relatedPaths.contains { $0.hasSuffix("Application Support/PixelForge") })
        #expect(relatedPaths.contains { $0.hasSuffix("Caches/com.acme.pixelforge") })
        #expect(relatedPaths.contains { $0.hasSuffix("Preferences/com.acme.pixelforge.plist") })
        #expect(relatedPaths.contains { $0.hasSuffix("Saved Application State/com.acme.pixelforge.savedState") })
        #expect(relatedPaths.contains { $0.hasSuffix("Logs/PixelForge") })
        #expect(relatedPaths.contains { $0.hasSuffix("Group Containers/TEAM123.com.acme.pixelforge") })
        // Shared group container MUST NOT be included
        #expect(!relatedPaths.contains { $0.contains("TEAM123.com.acme.shared") })

        // Uninstall PixelForge + all its related files via AppUninstallerService
        let trashService = SafeTrashService(
            safetyGuard: safetyGuard,
            executor: FakeTrashExecutor(fakeTrashDir: fakeTrash),
            sessionLog: TrashSessionLog(storageURL: base.appendingPathComponent("log.json"))
        )
        let uninstaller = AppUninstallerService(trashService: trashService)
        let batch = await uninstaller.uninstall(app: pixelForge, selectedRelatedFiles: pixelForge.relatedFiles)

        #expect(batch.blocked.isEmpty)
        #expect(batch.failed.isEmpty)
        #expect(batch.trashed.count == 1 + pixelForge.relatedFiles.count)
        #expect(!FileManager.default.fileExists(atPath: app1URL.path))
        // Shared group container remains intact!
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Group Containers/TEAM123.com.acme.shared/shared.db").path))
    }

    @Test func leftoverDetectorFindsOrphansAndResistsFalsePositives() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacLeftoverTests-\(UUID().uuidString)", isDirectory: true)
        let home = base.appendingPathComponent("Home", isDirectory: true)
        let userApps = home.appendingPathComponent("Applications", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }

        // Installed app
        try createFakeApp(
            at: userApps.appendingPathComponent("StillInstalled.app"),
            bundleID: "com.active.stillinstalled",
            displayName: "StillInstalled"
        )

        // Library entries:
        // 1. Belongs to installed app -> NOT leftover
        try writeFile(home.appendingPathComponent("Library/Application Support/com.active.stillinstalled/data.db"))
        try writeFile(home.appendingPathComponent("Library/Caches/StillInstalled/cache.bin"))

        // 2. Apple system / common developer runtime -> NOT leftover (allowlist)
        try writeFile(home.appendingPathComponent("Library/Preferences/com.apple.finder.plist"))
        try writeFile(home.appendingPathComponent("Library/Caches/com.apple.Safari/cache.db"))
        try writeFile(home.appendingPathComponent("Library/Application Support/Homebrew/meta.json"))
        try writeFile(home.appendingPathComponent("Library/Application Support/Docker/config.json"))

        // 3. Genuine deleted app reverse-DNS leftovers -> HIGH confidence
        try writeFile(home.appendingPathComponent("Library/Application Support/com.ghost.oldapp/state.db"))
        try writeFile(home.appendingPathComponent("Library/Preferences/io.deleted.tool.plist"))
        try writeFile(home.appendingPathComponent("Library/Saved Application State/org.gone.editor.savedState/data"))

        // 4. Ambiguous non-reverse-DNS folder -> MEDIUM confidence
        try writeFile(home.appendingPathComponent("Library/Application Support/MysteryFolder/blob.dat"))

        let safetyGuard = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let detector = LeftoverDetectorService(
            homeDirectoryURL: home,
            installedAppRoots: [userApps],
            safetyGuard: safetyGuard,
            runningBundleIDsProvider: { [] }
        )

        let leftovers = await detector.scanLeftovers()
        let names = Set(leftovers.map(\.name))

        // Must NOT flag installed app or Apple/dev allowlisted items
        #expect(!names.contains("com.active.stillinstalled"))
        #expect(!names.contains("StillInstalled"))
        #expect(!names.contains("com.apple.finder.plist"))
        #expect(!names.contains("com.apple.Safari"))
        #expect(!names.contains("Homebrew"))
        #expect(!names.contains("Docker"))

        // Must flag high-confidence reverse-DNS orphans
        let ghost = try #require(leftovers.first { $0.name == "com.ghost.oldapp" })
        #expect(ghost.confidence == .high)
        let deletedPlist = try #require(leftovers.first { $0.name == "io.deleted.tool.plist" })
        #expect(deletedPlist.confidence == .high)
        let savedState = try #require(leftovers.first { $0.name == "org.gone.editor.savedState" })
        #expect(savedState.confidence == .high)

        // Ambiguous folder flagged as medium confidence (never auto-selected in Smart Scan)
        let mystery = try #require(leftovers.first { $0.name == "MysteryFolder" })
        #expect(mystery.confidence == .medium)
    }
}
