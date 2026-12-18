import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("SystemJunkCatalog and SystemJunkScanner tests")
struct SystemJunkCatalogTests {

    private func writeFile(_ url: URL, size: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x33, count: size).write(to: url)
    }

    @Test func discoversAllRequestedJunkCategoriesAndProtectsSafeFiles() async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacJunkTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        // App caches (cleanable, Apple-skipped, running-app flagged)
        try writeFile(home.appendingPathComponent("Library/Caches/com.example.App/data.cache"), size: 16_384)
        try writeFile(home.appendingPathComponent("Library/Caches/com.apple.CloudKit/meta.db"), size: 16_384)
        try writeFile(home.appendingPathComponent("Library/Caches/com.running.Editor/tmp.bin"), size: 16_384)

        // Logs
        try writeFile(home.appendingPathComponent("Library/Logs/ExampleApp/app.log"), size: 8_192)

        // Xcode DerivedData + optional DeviceSupport
        try writeFile(home.appendingPathComponent("Library/Developer/Xcode/DerivedData/Demo-123/build.o"), size: 32_768)
        try writeFile(home.appendingPathComponent("Library/Developer/Xcode/iOS DeviceSupport/18.0/symbols"), size: 16_384)

        // Dev caches: npm, pnpm, bun, Gradle, Cargo
        try writeFile(home.appendingPathComponent(".npm/_cacache/index-v5/entry"), size: 16_384)
        try writeFile(home.appendingPathComponent("Library/pnpm/store/v3/files/pkg"), size: 16_384)
        try writeFile(home.appendingPathComponent(".bun/install/cache/lodash/pkg"), size: 16_384)
        try writeFile(home.appendingPathComponent(".gradle/caches/modules-2/lib.jar"), size: 16_384)
        try writeFile(home.appendingPathComponent(".gradle/gradle.properties"), size: 512)
        try writeFile(home.appendingPathComponent(".cargo/registry/cache/index/crate.crate"), size: 16_384)
        try writeFile(home.appendingPathComponent(".cargo/git/db/repo/pack"), size: 8_192)
        try writeFile(home.appendingPathComponent(".cargo/bin/rustc"), size: 65_536)

        let safetyGuard = SafetyGuard(homeDirectoryURL: home, protectedSelfURL: nil)
        let scanner = SystemJunkScanner(
            homeDirectoryURL: home,
            safetyGuard: safetyGuard,
            runningBundleIDsProvider: { ["com.running.editor"] }
        )

        let report = await scanner.scan()

        // Verify all expected categories are present
        let foundKinds = Set(report.categories.map(\.kind))
        #expect(foundKinds.contains(.appCaches))
        #expect(foundKinds.contains(.appLogs))
        #expect(foundKinds.contains(.xcodeDerivedData))
        #expect(foundKinds.contains(.xcodeOptional))
        #expect(foundKinds.contains(.npmCache))
        #expect(foundKinds.contains(.pnpmCache))
        #expect(foundKinds.contains(.bunCache))
        #expect(foundKinds.contains(.gradleCache))
        #expect(foundKinds.contains(.cargoCache))

        // App caches: com.apple.CloudKit skipped; com.running.Editor flagged & unselected; com.example.App selected
        let appCaches = try #require(report.categories.first { $0.kind == .appCaches })
        let cacheNames = Set(appCaches.items.map(\.name))
        #expect(cacheNames.contains("com.example.App"))
        #expect(cacheNames.contains("com.running.Editor"))
        #expect(!cacheNames.contains("com.apple.CloudKit"))

        let runningItem = try #require(appCaches.items.first { $0.name == "com.running.Editor" })
        #expect(runningItem.isRunningApp == true)
        #expect(runningItem.isDefaultSelected == false)

        let normalItem = try #require(appCaches.items.first { $0.name == "com.example.App" })
        #expect(normalItem.isRunningApp == false)
        #expect(normalItem.isDefaultSelected == true)

        // Xcode optional is opt-in (default unselected)
        let xcodeOptional = try #require(report.categories.first { $0.kind == .xcodeOptional })
        #expect(xcodeOptional.items.allSatisfy { !$0.isDefaultSelected })

        // Cargo preserves ~/.cargo/bin and Gradle preserves ~/.gradle/gradle.properties
        let allPaths = report.allItems.map(\.url.path)
        #expect(!allPaths.contains { $0.contains(".cargo/bin") })
        #expect(!allPaths.contains { $0.contains("gradle.properties") })

        // Every returned item passes SafetyGuard
        for item in report.allItems {
            #expect(safetyGuard.validate(item.url, intent: .systemJunk).isAllowed)
        }
    }
}
