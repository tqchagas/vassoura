import AppKit
import Foundation
import Security

public struct AppDiscoveryService: Sendable {
    private let searchRoots: [URL]
    private let homeDirectoryURL: URL
    private let safetyGuard: SafetyGuard
    private let diskScanner: FastDiskScanner
    private let footprintMapper: LibraryFootprintMapper
    private let runningBundleIDsProvider: @Sendable () -> Set<String>
    private let sharedGroupsOverride: [String: Set<String>]?

    public init(
        searchRoots: [URL]? = nil,
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        safetyGuard: SafetyGuard = SafetyGuard(),
        diskScanner: FastDiskScanner = FastDiskScanner(),
        runningBundleIDsProvider: @escaping @Sendable () -> Set<String> = SystemJunkScanner.liveRunningBundleIDs,
        sharedGroupsOverride: [String: Set<String>]? = nil
    ) {
        self.homeDirectoryURL = homeDirectoryURL
        self.searchRoots = searchRoots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            homeDirectoryURL.appendingPathComponent("Applications", isDirectory: true)
        ]
        self.safetyGuard = safetyGuard
        self.diskScanner = diskScanner
        self.footprintMapper = LibraryFootprintMapper(
            homeDirectoryURL: homeDirectoryURL,
            safetyGuard: safetyGuard,
            diskScanner: diskScanner
        )
        self.runningBundleIDsProvider = runningBundleIDsProvider
        self.sharedGroupsOverride = sharedGroupsOverride
    }

    public func discoverInstalledApps(includeRelatedFiles: Bool = true) async -> [InstalledApp] {
        let runningIDs = runningBundleIDsProvider()
        let appURLs = collectAppBundleURLs()

        struct RawAppMeta: Sendable {
            let url: URL
            let name: String
            let bundleID: String
            let version: String
            let buildVersion: String
            let source: AppDistributionSource
            let sparkleFeedURL: URL?
            let teamIdentifier: String?
            let applicationGroups: Set<String>
            let lastOpenedDate: Date?
            let isRunning: Bool
        }

        var rawApps: [RawAppMeta] = []
        let fm = FileManager.default
        let selfBundleID = Bundle.main.bundleIdentifier?.lowercased()

        for appURL in appURLs {
            guard safetyGuard.validate(appURL, intent: .uninstallApp).isAllowed else { continue }

            let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
            guard let plistData = try? Data(contentsOf: plistURL),
                  let dict = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  let bundleID = dict["CFBundleIdentifier"] as? String,
                  !bundleID.isEmpty else {
                continue
            }

            if let selfBundleID, bundleID.lowercased() == selfBundleID {
                continue
            }

            let name = (dict["CFBundleDisplayName"] as? String)
                ?? (dict["CFBundleName"] as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            let version = (dict["CFBundleShortVersionString"] as? String) ?? "—"
            let buildVersion = (dict["CFBundleVersion"] as? String) ?? version

            let sparkleURL: URL? = (dict["SUFeedURL"] as? String).flatMap { URL(string: $0) }
            let hasMASReceipt = fm.fileExists(atPath: appURL.appendingPathComponent("Contents/_MASReceipt/receipt").path)

            let source: AppDistributionSource
            if hasMASReceipt {
                source = .appStore
            } else if sparkleURL != nil {
                source = .sparkle
            } else {
                source = .direct
            }

            let signing = Self.readSigningMetadata(for: appURL)
            let groups = sharedGroupsOverride?[bundleID] ?? signing.applicationGroups

            let lastOpened = (try? appURL.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate

            rawApps.append(
                RawAppMeta(
                    url: appURL,
                    name: name,
                    bundleID: bundleID,
                    version: version,
                    buildVersion: buildVersion,
                    source: source,
                    sparkleFeedURL: sparkleURL,
                    teamIdentifier: signing.teamIdentifier,
                    applicationGroups: groups,
                    lastOpenedDate: lastOpened,
                    isRunning: runningIDs.contains(bundleID.lowercased())
                )
            )
        }

        // Build map of group containers declared by all apps so shared groups are never removed
        let allAppGroups = rawApps.map { ($0.bundleID, $0.applicationGroups) }

        let installedApps: [InstalledApp] = await withTaskGroup(of: InstalledApp.self) { group in
            for raw in rawApps {
                group.addTask {
                    let appMeasure = await diskScanner.measureDirectory(url: raw.url)
                    let related: [AppRelatedFile]
                    if includeRelatedFiles {
                        var otherGroups = Set<String>()
                        for (otherID, grp) in allAppGroups where otherID != raw.bundleID {
                            otherGroups.formUnion(grp)
                        }
                        related = await footprintMapper.mapRelatedFiles(
                            bundleIdentifier: raw.bundleID,
                            appName: raw.name,
                            applicationGroups: raw.applicationGroups,
                            otherInstalledAppsGroups: otherGroups
                        )
                    } else {
                        related = []
                    }

                    return InstalledApp(
                        name: raw.name,
                        bundleIdentifier: raw.bundleID,
                        version: raw.version,
                        buildVersion: raw.buildVersion,
                        bundleURL: raw.url,
                        appSizeBytes: appMeasure.allocatedSize,
                        source: raw.source,
                        sparkleFeedURL: raw.sparkleFeedURL,
                        teamIdentifier: raw.teamIdentifier,
                        applicationGroups: raw.applicationGroups,
                        lastOpenedDate: raw.lastOpenedDate,
                        isRunning: raw.isRunning,
                        relatedFiles: related
                    )
                }
            }

            var collected: [InstalledApp] = []
            for await app in group {
                collected.append(app)
            }
            return collected
        }

        return installedApps.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
    }

    private func collectAppBundleURLs() -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []

        for root in searchRoots {
            guard let topLevel = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in topLevel {
                if item.pathExtension.lowercased() == "app" {
                    found.append(item)
                    continue
                }

                // Scan 1 vendor subfolder deep (skipping /Applications/Utilities)
                if item.path == "/Applications/Utilities" { continue }
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                guard isDir else { continue }

                if let nested = try? fm.contentsOfDirectory(
                    at: item,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    for sub in nested where sub.pathExtension.lowercased() == "app" {
                        found.append(sub)
                    }
                }
            }
        }

        return found
    }

    public static func readSigningMetadata(for appURL: URL) -> (teamIdentifier: String?, applicationGroups: Set<String>) {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let code = staticCode else {
            return (nil, [])
        }

        var infoCF: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any] else {
            return (nil, [])
        }

        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        var groups = Set<String>()
        if let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
           let appGroups = entitlements["com.apple.security.application-groups"] as? [String] {
            groups.formUnion(appGroups)
        }

        return (teamID, groups)
    }
}
