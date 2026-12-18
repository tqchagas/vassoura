import Foundation

/// Detects orphaned Library folders and preference plists left behind by already-deleted apps,
/// with strict allowlists to prevent false positives against Apple and system/dev runtimes.
public struct LeftoverDetectorService: LeftoverDetecting, Sendable {
    private static let scanLocations: [(relativePath: String, label: String)] = [
        ("Library/Application Support", "Application Support"),
        ("Library/Caches", "Caches"),
        ("Library/Preferences", "Preferences"),
        ("Library/Saved Application State", "Saved State"),
        ("Library/Containers", "Containers"),
        ("Library/HTTPStorages", "HTTPStorages"),
        ("Library/Logs", "Logs")
    ]

    private static let allowlistExactLower: Set<String> = [
        "addressbook", "animoji", "app store", "appstore", "assistant", "audio",
        "bluetooth", "caches", "calendars", "callhistorydb", "callhistorytransactions",
        "cleanmymac", "clouddocs", "cloudkit", "contacts", "coredata", "corefollowup",
        "crashreporter", "didi", "dock", "docker", "fileprovider", "finder", "fonts",
        "geoservices", "google", "homebrew", "icloud", "java", "jetbrains", "keychains",
        "knowledge", "launchservices", "logs", "mail", "messages", "metadata",
        "mobilesync", "mozilla", "node", "npm", "orbstack", "pnpm", "preferences",
        "python", "quick look", "safari", "spotlight", "ssh", "syncedpreferences",
        "system", "temp", "tmp", "xcode", "apple", "globalpreferences", ".globalpreferences"
    ]

    private static let allowlistPrefixesLower: [String] = [
        "com.apple.",
        "apple",
        "group.com.apple.",
        "com.cleanmymac.",
        "pbs",
        "loginwindow",
        "systempreferences",
        "universalaccess",
        "windowserver",
        "mobileme",
        "contextstored"
    ]

    private static let reverseDNSTLDs: Set<String> = [
        "com", "org", "io", "net", "app", "dev", "co", "me", "tv", "ai", "ch", "de", "uk", "fr", "jp", "br", "so", "gg", "sh"
    ]

    private let homeDirectoryURL: URL
    private let installedAppRoots: [URL]
    private let safetyGuard: SafetyGuard
    private let diskScanner: FastDiskScanner
    private let runningBundleIDsProvider: @Sendable () -> Set<String>

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        installedAppRoots: [URL]? = nil,
        safetyGuard: SafetyGuard = SafetyGuard(),
        diskScanner: FastDiskScanner = FastDiskScanner(),
        runningBundleIDsProvider: @escaping @Sendable () -> Set<String> = SystemJunkScanner.liveRunningBundleIDs
    ) {
        self.homeDirectoryURL = homeDirectoryURL
        self.installedAppRoots = installedAppRoots ?? [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            homeDirectoryURL.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
        ]
        self.safetyGuard = safetyGuard
        self.diskScanner = diskScanner
        self.runningBundleIDsProvider = runningBundleIDsProvider
    }

    public func scanLeftovers() async -> [LeftoverItem] {
        let index = buildInstalledAppIndex()
        let fm = FileManager.default

        struct Candidate: Sendable {
            let name: String
            let url: URL
            let confidence: LeftoverConfidence
            let locationLabel: String
        }

        var candidates: [Candidate] = []

        for location in Self.scanLocations {
            let dirURL = homeDirectoryURL.appendingPathComponent(location.relativePath, isDirectory: true)
            guard let entries = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                let rawName = entry.lastPathComponent
                let stem = stripKnownSuffixes(rawName)
                let lowerStem = stem.lowercased()

                if shouldIgnore(lowerStem: lowerStem, rawLower: rawName.lowercased()) {
                    continue
                }

                if matchesInstalledApp(lowerStem: lowerStem, index: index) {
                    continue
                }

                guard safetyGuard.validate(entry, intent: .leftover).isAllowed else {
                    continue
                }

                let isReverseDNS = looksLikeReverseDNS(lowerStem)
                // Only flag Preferences/Containers/HTTPStorages/SavedState when reverse-DNS to avoid system plist noise
                if !isReverseDNS && (location.label == "Preferences" || location.label == "Containers" || location.label == "HTTPStorages" || location.label == "Saved State") {
                    continue
                }

                let confidence: LeftoverConfidence = isReverseDNS ? .high : .medium
                candidates.append(
                    Candidate(
                        name: rawName,
                        url: entry,
                        confidence: confidence,
                        locationLabel: location.label
                    )
                )
            }
        }

        let measured: [LeftoverItem] = await withTaskGroup(of: LeftoverItem?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let m = await diskScanner.measureDirectory(url: candidate.url)
                    guard m.allocatedSize > 0 else { return nil }
                    return LeftoverItem(
                        name: candidate.name,
                        url: candidate.url,
                        sizeBytes: m.allocatedSize,
                        confidence: candidate.confidence,
                        locationLabel: candidate.locationLabel
                    )
                }
            }

            var items: [LeftoverItem] = []
            for await item in group {
                if let item { items.append(item) }
            }
            return items
        }

        return measured.sorted {
            if $0.confidence != $1.confidence {
                return $0.confidence == .high
            }
            return $0.sizeBytes > $1.sizeBytes
        }
    }

    // MARK: - Installed Index & Matching

    private struct InstalledIndex {
        var bundleIDs: Set<String> = []
        var appNames: Set<String> = []
        var vendorTokens: Set<String> = []
    }

    private func buildInstalledAppIndex() -> InstalledIndex {
        var index = InstalledIndex()
        index.bundleIDs.formUnion(runningBundleIDsProvider())

        let fm = FileManager.default
        for root in installedAppRoots {
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items {
                if item.pathExtension.lowercased() == "app" {
                    registerApp(at: item, into: &index)
                } else {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    if isDir, let nested = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                        for sub in nested where sub.pathExtension.lowercased() == "app" {
                            registerApp(at: sub, into: &index)
                        }
                    }
                }
            }
        }
        return index
    }

    private func registerApp(at appURL: URL, into index: inout InstalledIndex) {
        let baseName = appURL.deletingPathExtension().lastPathComponent.lowercased()
        index.appNames.insert(baseName)
        index.appNames.insert(baseName.replacingOccurrences(of: " ", with: ""))

        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return
        }

        if let bid = (dict["CFBundleIdentifier"] as? String)?.lowercased(), !bid.isEmpty {
            index.bundleIDs.insert(bid)
            let parts = bid.split(separator: ".")
            if parts.count >= 3 {
                // Keep app-specific tail token if distinctive
                let tail = String(parts.last!)
                if tail.count >= 4 {
                    index.vendorTokens.insert("\(parts[0]).\(parts[1]).\(tail)")
                }
            }
        }

        for key in ["CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"] {
            if let value = (dict[key] as? String)?.lowercased(), !value.isEmpty {
                index.appNames.insert(value)
                index.appNames.insert(value.replacingOccurrences(of: " ", with: ""))
            }
        }
    }

    private func matchesInstalledApp(lowerStem: String, index: InstalledIndex) -> Bool {
        if index.bundleIDs.contains(lowerStem) { return true }
        if index.appNames.contains(lowerStem) { return true }
        if index.appNames.contains(lowerStem.replacingOccurrences(of: " ", with: "")) { return true }

        // Check if entry is a helper/sub-bundle of an installed bundle ID (e.g. com.vendor.app.helper)
        for bid in index.bundleIDs {
            if lowerStem.hasPrefix(bid + ".") || bid.hasPrefix(lowerStem + ".") {
                return true
            }
        }
        return false
    }

    private func shouldIgnore(lowerStem: String, rawLower: String) -> Bool {
        if lowerStem.count < 3 { return true }
        if Self.allowlistExactLower.contains(lowerStem) || Self.allowlistExactLower.contains(rawLower) {
            return true
        }
        for prefix in Self.allowlistPrefixesLower {
            if lowerStem.hasPrefix(prefix) || rawLower.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    private func stripKnownSuffixes(_ name: String) -> String {
        let lower = name.lowercased()
        for suffix in [".savedstate", ".plist", ".binarycookies", ".crash", ".log"] {
            if lower.hasSuffix(suffix) {
                return String(name.dropLast(suffix.count))
            }
        }
        return name
    }

    private func looksLikeReverseDNS(_ lowerStem: String) -> Bool {
        let parts = lowerStem.split(separator: ".")
        guard parts.count >= 3 else { return false }
        guard let first = parts.first, Self.reverseDNSTLDs.contains(String(first)) else {
            return false
        }
        return parts.allSatisfy { !$0.isEmpty }
    }
}
