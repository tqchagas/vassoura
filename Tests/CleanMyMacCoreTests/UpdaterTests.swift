import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("Unified App Updater parser and comparator tests")
struct UpdaterTests {

    @Test func versionComparatorHandlesSemverBuildsAndPrereleases() {
        #expect(VersionComparator.isNewer("1.10.0", than: "1.2.0"))
        #expect(VersionComparator.isNewer("2.0.0", than: "2.0.0-beta.3"))
        #expect(VersionComparator.isNewer("450", than: "449"))
        #expect(!VersionComparator.isNewer("1.2.0", than: "1.2.0"))
        #expect(!VersionComparator.isNewer("1.1.9", than: "1.2.0"))
        #expect(VersionComparator.isNewer("v3.1.2", than: "3.1.1"))
    }

    @Test func sparkleParserSupportsSparkle1AttributesAndSparkle2ChildElements() throws {
        // Sparkle 2 style (child elements + GitHub release URL)
        let sparkle2XML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <title>IndieTool Updates</title>
            <item>
              <title>Version 2.1.0</title>
              <sparkle:version>210</sparkle:version>
              <sparkle:shortVersionString>2.1.0</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
              <description><![CDATA[<p>Fixed crashes and improved speed.</p>]]></description>
              <enclosure url="https://github.com/acme/indietool/releases/download/v2.1.0/IndieTool.dmg" length="12345678" type="application/octet-stream" />
            </item>
            <item>
              <title>Version 3.0.0-future</title>
              <sparkle:version>300</sparkle:version>
              <sparkle:shortVersionString>3.0.0</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
              <enclosure url="https://github.com/acme/indietool/releases/download/v3.0.0/IndieTool.dmg" length="12345678" type="application/octet-stream" />
            </item>
          </channel>
        </rss>
        """

        let items2 = SparkleAppcastParser.parse(data: Data(sparkle2XML.utf8))
        #expect(items2.count == 2)
        let best2 = try #require(SparkleAppcastParser.latestCompatible(from: items2, currentOSVersion: "26.2"))
        #expect(best2.shortVersion == "2.1.0")
        #expect(best2.buildVersion == "210")
        #expect(best2.downloadURL.absoluteString.contains("github.com"))
        #expect(best2.releaseNotes?.contains("Fixed crashes") == true)

        // Sparkle 1 style (attributes on <enclosure>)
        let sparkle1XML = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
          <channel>
            <item>
              <title>1.5.2</title>
              <enclosure url="https://example.com/App-1.5.2.zip" sparkle:version="152" sparkle:shortVersionString="1.5.2" sparkle:os="macos" length="4096000" />
            </item>
          </channel>
        </rss>
        """

        let items1 = SparkleAppcastParser.parse(data: Data(sparkle1XML.utf8))
        let best1 = try #require(SparkleAppcastParser.latestCompatible(from: items1, currentOSVersion: "26.2"))
        #expect(best1.shortVersion == "1.5.2")
        #expect(best1.buildVersion == "152")
        #expect(best1.downloadURL.lastPathComponent == "App-1.5.2.zip")
    }

    @Test func homebrewOutdatedJSONParserExtractsOutdatedCasks() throws {
        let json = """
        {
          "formulae": [],
          "casks": [
            {
              "name": "raycast",
              "installed_versions": ["1.82.0"],
              "current_version": "1.84.2"
            },
            {
              "name": "visual-studio-code",
              "installed_versions": ["1.94.0"],
              "current_version": "1.95.1"
            }
          ]
        }
        """

        let updates = try HomebrewUpdateProvider.parseOutdatedJSON(Data(json.utf8))
        #expect(updates.count == 2)
        #expect(updates[0].source == .homebrew)
        #expect(updates[0].providerIdentifier == "raycast")
        #expect(updates[0].currentVersion == "1.82.0")
        #expect(updates[0].availableVersion == "1.84.2")
    }

    @Test func masOutdatedOutputParserExtractsAppStoreUpdates() {
        let output = """
        497799835 Xcode (16.1 -> 16.2)
        1451685025 WireGuard (1.0.15 -> 1.0.16)
        """

        let updates = AppStoreUpdateProvider.parseMasOutdated(output)
        #expect(updates.count == 2)
        #expect(updates[0].source == .appStore)
        #expect(updates[0].providerIdentifier == "497799835")
        #expect(updates[0].appName == "Xcode")
        #expect(updates[0].currentVersion == "16.1")
        #expect(updates[0].availableVersion == "16.2")
        #expect(updates[1].appName == "WireGuard")
    }

    @Test func coordinatorDeduplicatesWithHomebrewPrecedenceOverSparkle() {
        let brewItem = AppUpdateItem(
            id: "brew:raycast",
            appName: "Raycast",
            bundleIdentifier: "com.raycast.macos",
            bundleURL: URL(fileURLWithPath: "/Applications/Raycast.app"),
            source: .homebrew,
            providerIdentifier: "raycast",
            currentVersion: "1.82.0",
            availableVersion: "1.84.2"
        )
        let sparkleItem = AppUpdateItem(
            id: "sparkle:com.raycast.macos",
            appName: "Raycast",
            bundleIdentifier: "com.raycast.macos",
            bundleURL: URL(fileURLWithPath: "/Applications/Raycast.app"),
            source: .sparkle,
            providerIdentifier: "https://example.com/appcast.xml",
            currentVersion: "1.82.0",
            availableVersion: "1.84.2"
        )
        let masItem = AppUpdateItem(
            id: "mas:497799835",
            appName: "Xcode",
            bundleIdentifier: nil,
            bundleURL: nil,
            source: .appStore,
            providerIdentifier: "497799835",
            currentVersion: "16.1",
            availableVersion: "16.2"
        )

        let merged = AppUpdaterCoordinator.deduplicate(homebrew: [brewItem], appStore: [masItem], sparkle: [sparkleItem])
        #expect(merged.count == 2)
        #expect(merged.contains { $0.appName == "Raycast" && $0.source == .homebrew })
        #expect(!merged.contains { $0.appName == "Raycast" && $0.source == .sparkle })
        #expect(merged.contains { $0.appName == "Xcode" && $0.source == .appStore })
    }
}
