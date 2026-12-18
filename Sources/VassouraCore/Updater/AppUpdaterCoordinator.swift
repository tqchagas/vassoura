import Foundation

public struct AppUpdaterCoordinator: Sendable {
    private let appDiscovery: AppDiscoveryService
    private let homebrewProvider: HomebrewUpdateProvider
    private let appStoreProvider: AppStoreUpdateProvider
    private let sparkleProvider: SparkleUpdateProvider

    public init(
        appDiscovery: AppDiscoveryService = AppDiscoveryService(),
        homebrewProvider: HomebrewUpdateProvider = HomebrewUpdateProvider(),
        appStoreProvider: AppStoreUpdateProvider = AppStoreUpdateProvider(),
        sparkleProvider: SparkleUpdateProvider = SparkleUpdateProvider()
    ) {
        self.appDiscovery = appDiscovery
        self.homebrewProvider = homebrewProvider
        self.appStoreProvider = appStoreProvider
        self.sparkleProvider = sparkleProvider
    }

    public func checkAllUpdates() async -> UpdateCheckResult {
        let installedApps = await appDiscovery.discoverInstalledApps(includeRelatedFiles: false)
        let masAppsCount = installedApps.filter { $0.source == .appStore }.count

        let env = UpdaterEnvironmentStatus(
            brewExecutablePath: HomebrewUpdateProvider.locateBrew(),
            masExecutablePath: AppStoreUpdateProvider.locateMas(),
            masAppsDetectedCount: masAppsCount
        )

        var warnings: [String] = []

        async let brewTask: ([AppUpdateItem], String?) = {
            do {
                return (try await homebrewProvider.checkOutdatedCasks(), nil)
            } catch {
                return ([], "Homebrew: \(error.localizedDescription)")
            }
        }()

        async let masTask: ([AppUpdateItem], String?) = {
            do {
                return (try await appStoreProvider.checkOutdatedApps(), nil)
            } catch {
                return ([], "App Store (mas): \(error.localizedDescription)")
            }
        }()

        async let sparkleTask = sparkleProvider.checkUpdates(for: installedApps)

        let ((brewUpdates, brewWarn), (masUpdates, masWarn), sparkleUpdates) = await (brewTask, masTask, sparkleTask)
        if let brewWarn { warnings.append(brewWarn) }
        if let masWarn { warnings.append(masWarn) }

        let merged = Self.deduplicate(homebrew: brewUpdates, appStore: masUpdates, sparkle: sparkleUpdates)
        return UpdateCheckResult(updates: merged, environment: env, warnings: warnings)
    }

    /// Deduplicates updates with strict precedence: Homebrew > App Store > Sparkle.
    public static func deduplicate(
        homebrew: [AppUpdateItem],
        appStore: [AppUpdateItem],
        sparkle: [AppUpdateItem]
    ) -> [AppUpdateItem] {
        var result: [AppUpdateItem] = []
        var seenBundleIDs: Set<String> = []
        var seenNames: Set<String> = []

        func register(_ item: AppUpdateItem) {
            if let bid = item.bundleIdentifier?.lowercased(), !bid.isEmpty {
                seenBundleIDs.insert(bid)
            }
            seenNames.insert(normalizedKey(item.appName))
        }

        func isDuplicate(_ item: AppUpdateItem) -> Bool {
            if let bid = item.bundleIdentifier?.lowercased(), !bid.isEmpty, seenBundleIDs.contains(bid) {
                return true
            }
            return seenNames.contains(normalizedKey(item.appName))
        }

        for item in homebrew {
            result.append(item)
            register(item)
        }
        for item in appStore where !isDuplicate(item) {
            result.append(item)
            register(item)
        }
        for item in sparkle where !isDuplicate(item) {
            result.append(item)
            register(item)
        }

        return result.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    public func updateSingle(
        _ item: AppUpdateItem,
        onStateChange: @Sendable (AppUpdateState) -> Void
    ) async -> AppUpdateState {
        switch item.source {
        case .homebrew:
            onStateChange(.installing)
            do {
                try await homebrewProvider.upgradeCask(token: item.providerIdentifier)
                return .updated
            } catch {
                return .failed(error.localizedDescription)
            }

        case .appStore:
            onStateChange(.installing)
            do {
                try await appStoreProvider.upgradeApp(appID: item.providerIdentifier)
                return .updated
            } catch {
                return .failed(error.localizedDescription)
            }

        case .sparkle:
            return await sparkleProvider.installUpdate(item, onStateChange: onStateChange)
        }
    }

    public func installMasCLI() async throws {
        try await homebrewProvider.installMasCLI()
    }

    private static func normalizedKey(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
    }
}
