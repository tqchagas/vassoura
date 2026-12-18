import AppKit
import Foundation

public struct SystemJunkScanner: Sendable {
    private let homeDirectoryURL: URL
    private let safetyGuard: SafetyGuard
    private let diskScanner: FastDiskScanner
    private let runningBundleIDsProvider: @Sendable () -> Set<String>

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        safetyGuard: SafetyGuard = SafetyGuard(),
        diskScanner: FastDiskScanner = FastDiskScanner(),
        runningBundleIDsProvider: @escaping @Sendable () -> Set<String> = SystemJunkScanner.liveRunningBundleIDs
    ) {
        self.homeDirectoryURL = homeDirectoryURL
        self.safetyGuard = safetyGuard
        self.diskScanner = diskScanner
        self.runningBundleIDsProvider = runningBundleIDsProvider
    }

    public static func liveRunningBundleIDs() -> Set<String> {
        let apps = NSWorkspace.shared.runningApplications
        return Set(apps.compactMap { $0.bundleIdentifier?.lowercased() })
    }

    public func scan() async -> SystemJunkReport {
        let startTime = CFAbsoluteTimeGetCurrent()
        let runningIDs = runningBundleIDsProvider()
        let isXcodeRunning = runningIDs.contains("com.apple.dt.xcode")

        struct Candidate: Sendable {
            let category: JunkCategoryKind
            let name: String
            let url: URL
            let defaultSelected: Bool
            let isRunningApp: Bool
            let warningNote: String?
        }

        let fm = FileManager.default
        var candidates: [Candidate] = []

        for rule in JunkCatalog.rules {
            let targetURL = homeDirectoryURL.appendingPathComponent(rule.relativePath)
            guard fm.fileExists(atPath: targetURL.path) else { continue }

            switch rule.mode {
            case .wholeTarget(let displayName):
                guard safetyGuard.validate(targetURL, intent: .systemJunk).isAllowed else { continue }
                candidates.append(
                    Candidate(
                        category: rule.category,
                        name: displayName,
                        url: targetURL,
                        defaultSelected: rule.defaultSelected,
                        isRunningApp: false,
                        warningNote: rule.warningNote
                    )
                )

            case .enumerateChildren:
                guard let children = try? fm.contentsOfDirectory(
                    at: targetURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for child in children {
                    let name = child.lastPathComponent
                    if rule.category == .appCaches && JunkCatalog.shouldSkipCacheName(name) {
                        continue
                    }
                    if rule.category == .appLogs && name.lowercased() == "cleanmymac" {
                        continue
                    }
                    guard safetyGuard.validate(child, intent: .systemJunk).isAllowed else { continue }

                    var running = false
                    var note = rule.warningNote
                    if rule.category == .appCaches && runningIDs.contains(name.lowercased()) {
                        running = true
                        note = "App em execução — desmarcado por segurança"
                    } else if rule.category == .xcodeDerivedData && isXcodeRunning {
                        running = true
                        note = "Xcode está aberto no momento"
                    }

                    candidates.append(
                        Candidate(
                            category: rule.category,
                            name: name,
                            url: child,
                            defaultSelected: rule.defaultSelected && !running,
                            isRunningApp: running,
                            warningNote: note
                        )
                    )
                }
            }
        }

        // Measure all candidates concurrently via FastDiskScanner
        let measuredItems: [JunkItem] = await withTaskGroup(of: JunkItem?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let measurement = await diskScanner.measureDirectory(url: candidate.url)
                    guard measurement.allocatedSize > 0 else { return nil }
                    return JunkItem(
                        name: candidate.name,
                        url: candidate.url,
                        sizeBytes: measurement.allocatedSize,
                        itemCount: max(1, measurement.itemCount),
                        category: candidate.category,
                        isDefaultSelected: candidate.defaultSelected,
                        isRunningApp: candidate.isRunningApp,
                        warningNote: candidate.warningNote
                    )
                }
            }

            var items: [JunkItem] = []
            for await item in group {
                if let item {
                    items.append(item)
                }
            }
            return items
        }

        var grouped: [JunkCategoryKind: [JunkItem]] = [:]
        for item in measuredItems {
            grouped[item.category, default: []].append(item)
        }

        let categories: [JunkCategoryResult] = JunkCategoryKind.allCases.compactMap { kind in
            guard let items = grouped[kind], !items.isEmpty else { return nil }
            let sorted = items.sorted { $0.sizeBytes > $1.sizeBytes }
            return JunkCategoryResult(kind: kind, items: sorted)
        }

        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        return SystemJunkReport(categories: categories, scanDurationSeconds: elapsed)
    }
}
