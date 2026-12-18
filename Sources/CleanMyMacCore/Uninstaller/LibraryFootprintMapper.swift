import Foundation

public struct LibraryFootprintMapper: Sendable {
    struct LibraryLocation: Sendable {
        let relativePath: String
        let label: String
        let allowNameMatch: Bool
        let allowPrefixMatch: Bool
        let isGroupContainer: Bool
    }

    static let locations: [LibraryLocation] = [
        LibraryLocation(relativePath: "Library/Application Support", label: "Application Support", allowNameMatch: true, allowPrefixMatch: false, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Caches", label: "Caches", allowNameMatch: true, allowPrefixMatch: true, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Preferences", label: "Preferences", allowNameMatch: false, allowPrefixMatch: true, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Saved Application State", label: "Saved State", allowNameMatch: false, allowPrefixMatch: true, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Logs", label: "Logs", allowNameMatch: true, allowPrefixMatch: false, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Containers", label: "Containers", allowNameMatch: false, allowPrefixMatch: false, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Group Containers", label: "Group Containers", allowNameMatch: false, allowPrefixMatch: false, isGroupContainer: true),
        LibraryLocation(relativePath: "Library/HTTPStorages", label: "HTTPStorages", allowNameMatch: false, allowPrefixMatch: true, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/WebKit", label: "WebKit", allowNameMatch: false, allowPrefixMatch: false, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/Application Scripts", label: "Application Scripts", allowNameMatch: false, allowPrefixMatch: false, isGroupContainer: false),
        LibraryLocation(relativePath: "Library/LaunchAgents", label: "LaunchAgents", allowNameMatch: false, allowPrefixMatch: true, isGroupContainer: false)
    ]

    private static let genericNameBlocklist: Set<String> = [
        "data", "core", "helper", "sync", "agent", "cache", "caches", "logs", "preferences",
        "apple", "system", "default", "common", "shared", "app", "apps", "tools", "notes", "mail", "music", "photos"
    ]

    private let homeDirectoryURL: URL
    private let safetyGuard: SafetyGuard
    private let diskScanner: FastDiskScanner

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        safetyGuard: SafetyGuard = SafetyGuard(),
        diskScanner: FastDiskScanner = FastDiskScanner()
    ) {
        self.homeDirectoryURL = homeDirectoryURL
        self.safetyGuard = safetyGuard
        self.diskScanner = diskScanner
    }

    public func mapRelatedFiles(
        bundleIdentifier: String,
        appName: String,
        applicationGroups: Set<String>,
        otherInstalledAppsGroups: Set<String>
    ) async -> [AppRelatedFile] {
        let lowerBundleID = bundleIdentifier.lowercased()
        guard !lowerBundleID.isEmpty, !lowerBundleID.hasPrefix("com.apple.") else {
            return []
        }

        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerName = trimmedName.lowercased()
        let canMatchByName = trimmedName.count >= 4 && !Self.genericNameBlocklist.contains(lowerName)

        // Exclusive groups: declared by this app AND NOT shared with any other installed app
        let exclusiveGroups = Set(
            applicationGroups
                .subtracting(otherInstalledAppsGroups)
                .map { $0.lowercased() }
        )

        let fm = FileManager.default
        var candidatePairs: [(url: URL, label: String)] = []

        for loc in Self.locations {
            let dirURL = homeDirectoryURL.appendingPathComponent(loc.relativePath, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                let entryName = entry.lastPathComponent
                let lowerEntry = entryName.lowercased()

                if lowerEntry.hasPrefix("com.apple.") {
                    continue
                }

                let matched: Bool
                if loc.isGroupContainer {
                    matched = exclusiveGroups.contains(lowerEntry)
                } else {
                    matched = matchesStandardEntry(
                        lowerEntry: lowerEntry,
                        lowerBundleID: lowerBundleID,
                        lowerName: lowerName,
                        canMatchByName: canMatchByName && loc.allowNameMatch,
                        allowPrefixMatch: loc.allowPrefixMatch
                    )
                }

                guard matched else { continue }
                guard safetyGuard.validate(entry, intent: .leftover).isAllowed else { continue }
                candidatePairs.append((entry, loc.label))
            }
        }

        // Measure matched items concurrently
        let results: [AppRelatedFile] = await withTaskGroup(of: AppRelatedFile.self) { group in
            for pair in candidatePairs {
                group.addTask {
                    let measurement = await diskScanner.measureDirectory(url: pair.url)
                    return AppRelatedFile(
                        url: pair.url,
                        locationLabel: pair.label,
                        sizeBytes: measurement.allocatedSize
                    )
                }
            }
            var items: [AppRelatedFile] = []
            for await item in group {
                items.append(item)
            }
            return items
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func matchesStandardEntry(
        lowerEntry: String,
        lowerBundleID: String,
        lowerName: String,
        canMatchByName: Bool,
        allowPrefixMatch: Bool
    ) -> Bool {
        // Exact bundle ID or standard suffixes (.plist, .savedState)
        if lowerEntry == lowerBundleID
            || lowerEntry == "\(lowerBundleID).plist"
            || lowerEntry == "\(lowerBundleID).savedstate" {
            return true
        }

        // Prefix match `<bundleID>.*` for helper caches, LaunchAgents, preference variants
        if allowPrefixMatch && lowerEntry.hasPrefix(lowerBundleID + ".") {
            return true
        }

        // Exact app name match (only when specific enough and allowed for this location)
        if canMatchByName && lowerEntry == lowerName {
            return true
        }

        return false
    }
}
