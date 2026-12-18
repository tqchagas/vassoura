import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("SafetyGuard adversarial tests")
struct SafetyGuardTests {

    private func makeSandboxHome() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacSafetyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        for sub in [
            "Documents",
            "Desktop",
            "Downloads",
            "Pictures/Photos Library.photoslibrary/database",
            "Movies",
            "Music",
            "Applications/SampleApp.app/Contents/MacOS",
            "Library/Caches/com.example.safe",
            "Library/Keychains",
            "Library/Mobile Documents/com~apple~CloudDocs",
            "Library/CloudStorage/iCloudDrive",
            "Library/Developer/Xcode/DerivedData/MyApp-abc"
        ] {
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent(sub, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        return base
    }

    @Test func blocksSystemAndSIPPaths() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let systemPaths = [
            "/",
            "/System",
            "/System/Library/CoreServices",
            "/System/Applications/Safari.app",
            "/usr",
            "/usr/bin/env",
            "/bin/sh",
            "/sbin/mount",
            "/private/var/db/test",
            "/private/etc/hosts",
            "/etc/hosts",
            "/Library/Apple/System",
            "/Library/SystemExtensions/ext",
            "/Library/SystemProfiler/data",
            "/Library/Keychains/System.keychain",
            "/Applications/Utilities/Terminal.app"
        ]

        for path in systemPaths {
            let verdict = guardService.validate(URL(fileURLWithPath: path), intent: .uninstallApp)
            guard case .blocked = verdict else {
                Issue.record("Expected system path to be blocked: \(path), got \(verdict)")
                continue
            }
        }
    }

    @Test func blocksProtectedExactRootFolders() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Library"),
            URL(fileURLWithPath: "/Users"),
            URL(fileURLWithPath: "/Volumes"),
            home,
            home.appendingPathComponent("Applications"),
            home.appendingPathComponent("Library"),
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Pictures"),
            home.appendingPathComponent("Movies"),
            home.appendingPathComponent("Music")
        ]

        for root in roots {
            let verdict = guardService.validate(root, intent: .spaceLens)
            guard case .blocked = verdict else {
                Issue.record("Expected exact root folder to be blocked: \(root.path), got \(verdict)")
                continue
            }
        }
    }

    @Test func blocksDocumentsKeychainsPhotosAndCloudDriveSubtrees() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let cases: [(URL, SafetyBlockReason)] = [
            (home.appendingPathComponent("Documents"), .protectedDocuments),
            (home.appendingPathComponent("Documents/taxes-2026.pdf"), .protectedDocuments),
            (home.appendingPathComponent("Library/Keychains"), .protectedKeychains),
            (home.appendingPathComponent("Library/Keychains/login.keychain-db"), .protectedKeychains),
            (home.appendingPathComponent("Pictures/Photos Library.photoslibrary"), .protectedPhotosLibrary),
            (home.appendingPathComponent("Pictures/Photos Library.photoslibrary/database/Photos.sqlite"), .protectedPhotosLibrary),
            (home.appendingPathComponent("Downloads/Backup.photoslibrary/img.heic"), .protectedPhotosLibrary),
            (home.appendingPathComponent("Library/Mobile Documents"), .protectedCloudDrive),
            (home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/doc.pages"), .protectedCloudDrive),
            (home.appendingPathComponent("Library/CloudStorage/iCloudDrive/note.txt"), .protectedCloudDrive)
        ]

        for (url, expectedReason) in cases {
            let verdict = guardService.validate(url, intent: .largeOrOldFile)
            #expect(verdict == .blocked(expectedReason), "Path \(url.path) expected \(expectedReason), got \(verdict)")
        }
    }

    @Test func blocksSymlinkEscapeAndPathTraversalAttacks() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let docFile = home.appendingPathComponent("Documents/secret.txt")
        try Data("secret".utf8).write(to: docFile)

        // Symlink inside Library/Caches pointing to ~/Documents/secret.txt
        let evilDocLink = home.appendingPathComponent("Library/Caches/evil_doc_link")
        try FileManager.default.createSymbolicLink(at: evilDocLink, withDestinationURL: docFile)
        #expect(guardService.validate(evilDocLink, intent: .systemJunk) == .blocked(.protectedDocuments))

        // Symlink inside Library/Caches pointing to /System/Library
        let evilSysLink = home.appendingPathComponent("Library/Caches/evil_sys_link")
        try FileManager.default.createSymbolicLink(at: evilSysLink, withDestinationURL: URL(fileURLWithPath: "/System/Library"))
        #expect(guardService.validate(evilSysLink, intent: .systemJunk) == .blocked(.protectedSystem))

        // Path traversal escaping Library/Caches into Documents
        let traversal = URL(fileURLWithPath: home.path + "/Library/Caches/../../Documents/secret.txt")
        #expect(guardService.validate(traversal, intent: .systemJunk) == .blocked(.protectedDocuments))
    }

    @Test func enforcesApplicationAndBundleIntentRules() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let sysAppTarget = URL(fileURLWithPath: "/Applications/Foo.app")
        let vendorAppTarget = URL(fileURLWithPath: "/Applications/Vendor/Bar.app")
        let userAppTarget = home.appendingPathComponent("Applications/SampleApp.app")

        // General cleanup cannot delete apps in /Applications or ~/Applications
        #expect(guardService.validate(sysAppTarget, intent: .spaceLens) == .blocked(.applicationRequiresUninstallIntent))
        #expect(guardService.validate(userAppTarget, intent: .largeOrOldFile) == .blocked(.applicationRequiresUninstallIntent))

        // Explicit uninstall/update intent allows .app bundles (1-2 levels deep)
        if case .allowed = guardService.validate(sysAppTarget, intent: .uninstallApp) {} else {
            Issue.record("Expected /Applications/Foo.app with .uninstallApp to be allowed")
        }
        if case .allowed = guardService.validate(vendorAppTarget, intent: .uninstallApp) {} else {
            Issue.record("Expected /Applications/Vendor/Bar.app with .uninstallApp to be allowed")
        }
        if case .allowed = guardService.validate(userAppTarget, intent: .replaceUpdatingApp) {} else {
            Issue.record("Expected ~/Applications/SampleApp.app with .replaceUpdatingApp to be allowed")
        }

        // Non-.app files directly inside /Applications are blocked
        #expect(guardService.validate(URL(fileURLWithPath: "/Applications/Readme.txt"), intent: .uninstallApp) == .blocked(.applicationRequiresUninstallIntent))

        // Internal files inside ANY .app bundle are ALWAYS blocked
        let innerSysApp = URL(fileURLWithPath: "/Applications/Foo.app/Contents/MacOS/Foo")
        let innerUserApp = home.appendingPathComponent("Applications/SampleApp.app/Contents/MacOS/SampleApp")
        let innerDownloadApp = home.appendingPathComponent("Downloads/Some.app/Contents/Info.plist")

        #expect(guardService.validate(innerSysApp, intent: .uninstallApp) == .blocked(.insideApplicationBundle))
        #expect(guardService.validate(innerUserApp, intent: .spaceLens) == .blocked(.insideApplicationBundle))
        #expect(guardService.validate(innerDownloadApp, intent: .largeOrOldFile) == .blocked(.insideApplicationBundle))
    }

    @Test func protectsCleanMyMacSelfBundleAndExecutable() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let selfApp = URL(fileURLWithPath: "/Applications/CleanMyMac.app")
        let guardBundled = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: selfApp)
        #expect(guardBundled.validate(selfApp, intent: .uninstallApp) == .blocked(.protectedSelf))

        let selfExec = home.appendingPathComponent("Downloads/CleanMyMacApp")
        let guardUnbundled = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: selfExec)
        #expect(guardUnbundled.validate(selfExec, intent: .largeOrOldFile) == .blocked(.protectedSelf))
    }

    @Test func allowsLegitimateCleanupTargets() throws {
        let home = try makeSandboxHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let guardService = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)

        let allowedCases: [(URL, SafetyIntent)] = [
            (home.appendingPathComponent("Library/Caches/com.example.safe"), .systemJunk),
            (home.appendingPathComponent("Library/Caches/com.vendor.app/cache.bin"), .systemJunk),
            (home.appendingPathComponent("Library/Developer/Xcode/DerivedData/MyApp-abc"), .systemJunk),
            (home.appendingPathComponent("Downloads/big-video.mov"), .largeOrOldFile),
            (home.appendingPathComponent("Desktop/old-installer.dmg"), .largeOrOldFile)
        ]

        for (url, intent) in allowedCases {
            let verdict = guardService.validate(url, intent: intent)
            guard case .allowed = verdict else {
                Issue.record("Expected \(url.path) with \(intent) to be allowed, got \(verdict)")
                continue
            }
        }
    }
}
