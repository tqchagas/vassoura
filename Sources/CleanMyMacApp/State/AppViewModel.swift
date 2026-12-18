import AppKit
import CleanMyMacCore
import Foundation
import Observation

enum SidebarDestination: String, CaseIterable, Identifiable, Hashable {
    case smartScan
    case systemJunk
    case spaceLens
    case largeOld
    case uninstaller
    case updater

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartScan: return "Varredura Inteligente"
        case .systemJunk: return "Lixo do Sistema"
        case .spaceLens: return "Space Lens"
        case .largeOld: return "Grandes e Antigos"
        case .uninstaller: return "Desinstalador"
        case .updater: return "Atualizador"
        }
    }

    var symbolName: String {
        switch self {
        case .smartScan: return "sparkles"
        case .systemJunk: return "trash.circle"
        case .spaceLens: return "circle.hexagongrid"
        case .largeOld: return "doc.badge.clock"
        case .uninstaller: return "square.stack.3d.down.right"
        case .updater: return "arrow.triangle.2.circlepath.circle"
        }
    }
}

enum SpaceLensScope: String, CaseIterable, Identifiable, Hashable {
    case home
    case macintoshHD

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Pasta Pessoal (~)"
        case .macintoshHD: return "Macintosh HD (/)"
        }
    }

    var rootURL: URL {
        switch self {
        case .home: return FileManager.default.homeDirectoryForCurrentUser
        case .macintoshHD: return URL(fileURLWithPath: "/")
        }
    }
}

struct CleanBannerMessage: Equatable {
    let title: String
    let subtitle: String
    let isError: Bool
}

@MainActor
@Observable
final class AppViewModel {
    var selectedDestination: SidebarDestination = .smartScan

    // Permissions & Trash Log
    var permissionStatus: PermissionStatus = .denied
    var trashHistory: [TrashLogEntry] = []
    var volumeCapacity: VolumeCapacitySnapshot

    // Smart Scan state
    var smartScanSummary: SmartScanSummary?
    var isScanningSmart = false
    var isCleaningSmart = false
    var smartCleanBanner: CleanBannerMessage?

    // System Junk state
    var junkReport: SystemJunkReport?
    var isScanningJunk = false
    var isCleaningJunk = false
    var selectedJunkIDs: Set<UUID> = []
    var expandedJunkCategories: Set<JunkCategoryKind> = Set(JunkCategoryKind.allCases)
    var junkSearchQuery = ""
    var junkCleanBanner: CleanBannerMessage?

    // Space Lens state
    var spaceLensScope: SpaceLensScope = .home
    var spaceLensResult: DiskScanResult?
    var spaceLensFocusedNodeIndex: Int32 = 0
    var spaceLensLayout: SunburstLayout?
    var isScanningSpaceLens = false
    var spaceLensProgress: ScanProgress?
    var spaceLensBanner: CleanBannerMessage?
    private var spaceLensTask: Task<Void, Never>?

    // Large & Old Files state
    private var largeOldArena: DiskTreeArena?
    var largeOldFilter = LargeOldFilter()
    var largeOldItems: [LargeOldFileItem] = []
    var selectedLargeOldIDs: Set<Int32> = []
    var isScanningLargeOld = false
    var isCleaningLargeOld = false
    var largeOldProgress: ScanProgress?
    var largeOldBanner: CleanBannerMessage?
    private var largeOldTask: Task<Void, Never>?

    // Uninstaller & Leftovers state
    var uninstallerTab: UninstallerTab = .installedApps
    var uninstallerSearchQuery = ""
    var installedApps: [InstalledApp] = []
    var selectedInstalledAppID: String?
    var selectedRelatedFileIDs: Set<UUID> = []
    var isLoadingApps = false
    var isUninstallingApp = false
    var leftoverItems: [LeftoverItem] = []
    var selectedLeftoverIDs: Set<UUID> = []
    var isScanningLeftovers = false
    var isCleaningLeftovers = false
    var uninstallerBanner: CleanBannerMessage?

    // Unified App Updater state
    var appUpdates: [AppUpdateItem] = []
    var updateStates: [String: AppUpdateState] = [:]
    var updaterEnvironment: UpdaterEnvironmentStatus?
    var updaterWarnings: [String] = []
    var lastUpdateCheck: Date?
    var isCheckingUpdates = false
    var isUpdatingAll = false
    var isInstallingMas = false
    private var updateAllTask: Task<Void, Never>?

    // Services
    let safetyGuard: SafetyGuard
    let trashService: SafeTrashService
    let permissionService: PermissionService
    let sunburstEngine = SunburstLayoutEngine()
    private let diskScanner = FastDiskScanner()
    private let largeOldService: LargeOldFileService
    private let appDiscoveryService: AppDiscoveryService
    private let appUninstallerService: AppUninstallerService
    private let leftoverDetectorService: LeftoverDetectorService
    private let updaterCoordinator: AppUpdaterCoordinator
    private let junkScanner: SystemJunkScanner
    private let smartScanService: SmartScanService
    private let volumeService: VolumeCapacityService

    init() {
        let guardService = SafetyGuard()
        let log = TrashSessionLog()
        let trash = SafeTrashService(safetyGuard: guardService, sessionLog: log)
        let junk = SystemJunkScanner(safetyGuard: guardService)
        let leftovers = LeftoverDetectorService(safetyGuard: guardService)
        let discovery = AppDiscoveryService(safetyGuard: guardService)
        let uninstaller = AppUninstallerService(trashService: trash)
        let sparkle = SparkleUpdateProvider(trashService: trash, uninstallerService: uninstaller)
        let volume = VolumeCapacityService()
        let smart = SmartScanService(
            junkScanner: junk,
            leftoverDetector: leftovers,
            volumeCapacityProvider: volume,
            trashService: trash
        )

        self.safetyGuard = guardService
        self.trashService = trash
        self.permissionService = PermissionService()
        self.largeOldService = LargeOldFileService(safetyGuard: guardService)
        self.appDiscoveryService = discovery
        self.appUninstallerService = uninstaller
        self.leftoverDetectorService = leftovers
        self.updaterCoordinator = AppUpdaterCoordinator(
            appDiscovery: discovery,
            sparkleProvider: sparkle
        )
        self.junkScanner = junk
        self.smartScanService = smart
        self.volumeService = volume
        self.volumeCapacity = volume.readVolumeCapacity()
        self.permissionStatus = permissionService.checkFullDiskAccess()

        Task {
            await reloadTrashHistory()
        }
    }

    // MARK: - Computed Helpers

    var selectedJunkItems: [JunkItem] {
        guard let report = junkReport else { return [] }
        return report.allItems.filter { selectedJunkIDs.contains($0.id) }
    }

    var selectedJunkBytes: UInt64 {
        selectedJunkItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var filteredJunkCategories: [JunkCategoryResult] {
        guard let report = junkReport else { return [] }
        let query = junkSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return report.categories }
        return report.categories.compactMap { category in
            if category.kind.title.lowercased().contains(query) {
                return category
            }
            let matching = category.items.filter {
                $0.name.lowercased().contains(query) || $0.url.path.lowercased().contains(query)
            }
            return matching.isEmpty ? nil : JunkCategoryResult(kind: category.kind, items: matching)
        }
    }

    // MARK: - Actions

    func refreshPermissions() {
        permissionStatus = permissionService.checkFullDiskAccess()
    }

    func openFullDiskAccessSettings() {
        permissionService.openFullDiskAccessSettings()
    }

    func reloadTrashHistory() async {
        trashHistory = await trashService.sessionLog.recentEntries(limit: 50)
    }

    func runSmartScan() async {
        guard !isScanningSmart else { return }
        isScanningSmart = true
        smartCleanBanner = nil
        defer { isScanningSmart = false }

        let summary = await smartScanService.runSmartScan()
        smartScanSummary = summary
        volumeCapacity = summary.volumeCapacity

        // Share the fresh junk & leftover reports directly with dedicated views
        junkReport = summary.junkReport
        selectedJunkIDs = Set(summary.junkReport.defaultSelectedItems.map(\.id))
        leftoverItems = summary.allLeftovers
        selectedLeftoverIDs = Set(summary.highConfidenceLeftovers.map(\.id))
    }

    func cleanSmartScan() async {
        guard let summary = smartScanSummary, !isCleaningSmart else { return }
        isCleaningSmart = true
        defer { isCleaningSmart = false }

        let result = await smartScanService.clean(summary: summary)
        await reloadTrashHistory()

        if result.trashed.isEmpty && !result.failed.isEmpty {
            smartCleanBanner = CleanBannerMessage(
                title: "Não foi possível mover alguns itens",
                subtitle: result.failed.first?.errorMessage ?? "Verifique as permissões em Ajustes do Sistema.",
                isError: true
            )
        } else {
            let blockedNote = result.blocked.isEmpty ? "" : " · \(result.blocked.count) protegido(s) pela Guarda"
            smartCleanBanner = CleanBannerMessage(
                title: "\(DiskFormatting.bytes(result.reclaimedBytes)) movidos para a Lixeira",
                subtitle: "\(result.trashed.count) item(ns) enviados com segurança para a Lixeira\(blockedNote).",
                isError: false
            )
        }

        // Refresh scan summary cleanly
        let refreshed = await smartScanService.runSmartScan()
        smartScanSummary = refreshed
        volumeCapacity = refreshed.volumeCapacity
        junkReport = refreshed.junkReport
        selectedJunkIDs = Set(refreshed.junkReport.defaultSelectedItems.map(\.id))
    }

    func scanSystemJunk() async {
        guard !isScanningJunk else { return }
        isScanningJunk = true
        junkCleanBanner = nil
        defer { isScanningJunk = false }

        let report = await junkScanner.scan()
        junkReport = report
        selectedJunkIDs = Set(report.defaultSelectedItems.map(\.id))
        volumeCapacity = volumeService.readVolumeCapacity()
    }

    func cleanSelectedJunk() async {
        let items = selectedJunkItems
        guard !items.isEmpty, !isCleaningJunk else { return }
        isCleaningJunk = true
        defer { isCleaningJunk = false }

        let requests = items.map { item in
            TrashRequest(
                url: item.url,
                intent: .systemJunk,
                knownSizeBytes: item.sizeBytes,
                sourceFeature: "Lixo do Sistema — \(item.category.title)"
            )
        }

        let result = await trashService.trash(requests)
        await reloadTrashHistory()

        if result.trashed.isEmpty && !result.failed.isEmpty {
            junkCleanBanner = CleanBannerMessage(
                title: "Falha ao mover para a Lixeira",
                subtitle: result.failed.first?.errorMessage ?? "Verifique permissões de acesso.",
                isError: true
            )
        } else {
            junkCleanBanner = CleanBannerMessage(
                title: "\(DiskFormatting.bytes(result.reclaimedBytes)) movidos para a Lixeira",
                subtitle: "\(result.trashed.count) item(ns) removidos com segurança.",
                isError: false
            )
        }

        // Re-scan System Junk to reflect remaining items
        let updated = await junkScanner.scan()
        junkReport = updated
        selectedJunkIDs = Set(updated.defaultSelectedItems.map(\.id))
        volumeCapacity = volumeService.readVolumeCapacity()
    }

    func toggleJunkItem(_ item: JunkItem) {
        if selectedJunkIDs.contains(item.id) {
            selectedJunkIDs.remove(item.id)
        } else {
            selectedJunkIDs.insert(item.id)
        }
    }

    func toggleJunkCategory(_ category: JunkCategoryResult) {
        let ids = Set(category.items.map(\.id))
        let allSelected = ids.isSubset(of: selectedJunkIDs)
        if allSelected {
            selectedJunkIDs.subtract(ids)
        } else {
            selectedJunkIDs.formUnion(ids)
        }
    }

    func selectDefaultSafeJunk() {
        guard let report = junkReport else { return }
        selectedJunkIDs = Set(report.defaultSelectedItems.map(\.id))
    }

    func clearJunkSelection() {
        selectedJunkIDs.removeAll()
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openTrashInFinder() {
        let trashURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        NSWorkspace.shared.open(trashURL)
    }

    // MARK: - Space Lens Actions

    func startSpaceLensScan() {
        spaceLensTask?.cancel()
        isScanningSpaceLens = true
        spaceLensProgress = nil
        spaceLensBanner = nil

        let scope = spaceLensScope
        let scanner = diskScanner
        let guardSvc = safetyGuard

        spaceLensTask = Task {
            do {
                let result = try await scanner.scanTree(
                    rootURL: scope.rootURL,
                    safetyGuard: guardSvc,
                    onProgress: { [weak self] progress in
                        Task { @MainActor in
                            self?.spaceLensProgress = progress
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.spaceLensResult = result
                self.spaceLensFocusedNodeIndex = 0
                self.spaceLensLayout = self.sunburstEngine.buildLayout(arena: result.arena, focusedNodeIndex: 0)
                if scope == .home {
                    self.largeOldArena = result.arena
                    self.recomputeLargeOldItems()
                }
            } catch is CancellationError {
                // Cancelled cleanly by user
            } catch {
                self.spaceLensBanner = CleanBannerMessage(
                    title: "Erro ao mapear disco",
                    subtitle: error.localizedDescription,
                    isError: true
                )
            }
            self.isScanningSpaceLens = false
        }
    }

    func cancelSpaceLensScan() {
        spaceLensTask?.cancel()
        spaceLensTask = nil
        isScanningSpaceLens = false
    }

    func focusSpaceLensNode(_ nodeIndex: Int32) {
        guard let result = spaceLensResult else { return }
        spaceLensFocusedNodeIndex = nodeIndex
        spaceLensLayout = sunburstEngine.buildLayout(arena: result.arena, focusedNodeIndex: nodeIndex)
    }

    func goUpSpaceLens() {
        guard let result = spaceLensResult, spaceLensFocusedNodeIndex > 0 else { return }
        let parent = result.arena.nodes[Int(spaceLensFocusedNodeIndex)].parentIndex
        focusSpaceLensNode(max(0, parent))
    }

    func trashSpaceLensNode(_ nodeIndex: Int32) async {
        guard var result = spaceLensResult else { return }
        let idx = Int(nodeIndex)
        guard idx > 0 && idx < result.arena.nodes.count else { return }

        let url = result.arena.url(for: nodeIndex)
        let size = result.arena.nodes[idx].allocatedSize
        let outcome = await trashService.trash([
            TrashRequest(url: url, intent: .spaceLens, knownSizeBytes: size, sourceFeature: "Space Lens")
        ])
        await reloadTrashHistory()

        if let blocked = outcome.blocked.first {
            spaceLensBanner = CleanBannerMessage(
                title: "Bloqueado pela Guarda de Segurança",
                subtitle: blocked.reason.description,
                isError: true
            )
            return
        }
        if let failed = outcome.failed.first {
            spaceLensBanner = CleanBannerMessage(
                title: "Não foi possível mover para a Lixeira",
                subtitle: failed.errorMessage,
                isError: true
            )
            return
        }

        result.arena.markRemoved(nodeIndex: nodeIndex)
        spaceLensResult = result
        spaceLensLayout = sunburstEngine.buildLayout(arena: result.arena, focusedNodeIndex: spaceLensFocusedNodeIndex)
        if spaceLensScope == .home {
            largeOldArena = result.arena
            recomputeLargeOldItems()
        }
        volumeCapacity = volumeService.readVolumeCapacity()
        spaceLensBanner = CleanBannerMessage(
            title: "\(DiskFormatting.bytes(outcome.reclaimedBytes)) movidos para a Lixeira",
            subtitle: "\(url.lastPathComponent) enviado para a Lixeira com segurança.",
            isError: false
        )
    }

    // MARK: - Large & Old Actions

    var hasLargeOldSourceArena: Bool {
        largeOldArena != nil
    }

    var selectedLargeOldItems: [LargeOldFileItem] {
        largeOldItems.filter { selectedLargeOldIDs.contains($0.id) }
    }

    var selectedLargeOldBytes: UInt64 {
        selectedLargeOldItems.reduce(0) { $0 + $1.sizeBytes }
    }

    func syncLargeOldFromSpaceLensIfAvailable() {
        if largeOldArena == nil, let res = spaceLensResult, spaceLensScope == .home {
            largeOldArena = res.arena
            recomputeLargeOldItems()
        }
    }

    func scanLargeOldFiles() {
        largeOldTask?.cancel()
        isScanningLargeOld = true
        largeOldProgress = nil
        largeOldBanner = nil

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let scanner = diskScanner
        let guardSvc = safetyGuard

        largeOldTask = Task {
            do {
                let result = try await scanner.scanTree(
                    rootURL: homeURL,
                    safetyGuard: guardSvc,
                    onProgress: { [weak self] progress in
                        Task { @MainActor in
                            self?.largeOldProgress = progress
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.largeOldArena = result.arena
                if self.spaceLensResult == nil && self.spaceLensScope == .home {
                    self.spaceLensResult = result
                    self.spaceLensFocusedNodeIndex = 0
                    self.spaceLensLayout = self.sunburstEngine.buildLayout(arena: result.arena, focusedNodeIndex: 0)
                }
                self.recomputeLargeOldItems()
            } catch is CancellationError {
                // Cancelled cleanly
            } catch {
                self.largeOldBanner = CleanBannerMessage(
                    title: "Erro na varredura",
                    subtitle: error.localizedDescription,
                    isError: true
                )
            }
            self.isScanningLargeOld = false
        }
    }

    func cancelLargeOldScan() {
        largeOldTask?.cancel()
        largeOldTask = nil
        isScanningLargeOld = false
    }

    func recomputeLargeOldItems() {
        guard let arena = largeOldArena else {
            largeOldItems = []
            return
        }
        largeOldItems = largeOldService.extractItems(from: arena, filter: largeOldFilter)
        let validIDs = Set(largeOldItems.map(\.id))
        selectedLargeOldIDs = selectedLargeOldIDs.intersection(validIDs)
    }

    func toggleLargeOldItem(_ item: LargeOldFileItem) {
        if selectedLargeOldIDs.contains(item.id) {
            selectedLargeOldIDs.remove(item.id)
        } else {
            selectedLargeOldIDs.insert(item.id)
        }
    }

    func trashSelectedLargeOld() async {
        let items = selectedLargeOldItems
        guard !items.isEmpty, !isCleaningLargeOld else { return }
        isCleaningLargeOld = true
        defer { isCleaningLargeOld = false }

        let requests = items.map { item in
            TrashRequest(
                url: item.url,
                intent: .largeOrOldFile,
                knownSizeBytes: item.sizeBytes,
                sourceFeature: "Grandes e Antigos"
            )
        }

        let result = await trashService.trash(requests)
        await reloadTrashHistory()

        let trashedPaths = Set(result.trashed.map { $0.originalURL.path })
        if var arena = largeOldArena {
            for item in items where trashedPaths.contains(item.url.standardizedFileURL.resolvingSymlinksInPath().path) || trashedPaths.contains(item.url.path) {
                arena.markRemoved(nodeIndex: item.nodeIndex)
            }
            largeOldArena = arena
            if var sl = spaceLensResult, spaceLensScope == .home {
                sl.arena = arena
                spaceLensResult = sl
                spaceLensLayout = sunburstEngine.buildLayout(arena: arena, focusedNodeIndex: spaceLensFocusedNodeIndex)
            }
        }

        selectedLargeOldIDs.removeAll()
        recomputeLargeOldItems()
        volumeCapacity = volumeService.readVolumeCapacity()

        if result.trashed.isEmpty && !result.failed.isEmpty {
            largeOldBanner = CleanBannerMessage(
                title: "Falha ao mover para a Lixeira",
                subtitle: result.failed.first?.errorMessage ?? "Verifique as permissões.",
                isError: true
            )
        } else {
            largeOldBanner = CleanBannerMessage(
                title: "\(DiskFormatting.bytes(result.reclaimedBytes)) movidos para a Lixeira",
                subtitle: "\(result.trashed.count) arquivo(s) enviados com segurança para a Lixeira.",
                isError: false
            )
        }
    }

    // MARK: - Uninstaller & Leftovers Actions

    var selectedInstalledApp: InstalledApp? {
        guard let id = selectedInstalledAppID else { return nil }
        return installedApps.first { $0.id == id }
    }

    var filteredInstalledApps: [InstalledApp] {
        let q = uninstallerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return installedApps }
        return installedApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleIdentifier.lowercased().contains(q)
        }
    }

    var filteredLeftovers: [LeftoverItem] {
        let q = uninstallerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return leftoverItems }
        return leftoverItems.filter {
            $0.name.lowercased().contains(q) || $0.locationLabel.lowercased().contains(q)
        }
    }

    var selectedLeftoverItems: [LeftoverItem] {
        leftoverItems.filter { selectedLeftoverIDs.contains($0.id) }
    }

    var selectedLeftoverBytes: UInt64 {
        selectedLeftoverItems.reduce(0) { $0 + $1.sizeBytes }
    }

    func loadInstalledApps() async {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }

        let apps = await appDiscoveryService.discoverInstalledApps(includeRelatedFiles: true)
        installedApps = apps
        if let first = apps.first, selectedInstalledAppID == nil || !apps.contains(where: { $0.id == selectedInstalledAppID }) {
            selectInstalledApp(first)
        }
    }

    func selectInstalledApp(_ app: InstalledApp) {
        selectedInstalledAppID = app.id
        selectedRelatedFileIDs = Set(app.relatedFiles.map(\.id))
    }

    func toggleRelatedFile(_ file: AppRelatedFile) {
        if selectedRelatedFileIDs.contains(file.id) {
            selectedRelatedFileIDs.remove(file.id)
        } else {
            selectedRelatedFileIDs.insert(file.id)
        }
    }

    func uninstallSelectedApp() async {
        guard let app = selectedInstalledApp, !isUninstallingApp else { return }
        isUninstallingApp = true
        uninstallerBanner = nil
        defer { isUninstallingApp = false }

        if app.isRunning {
            let terminated = await appUninstallerService.terminateIfRunning(bundleIdentifier: app.bundleIdentifier)
            if !terminated {
                uninstallerBanner = CleanBannerMessage(
                    title: "\(app.name) ainda está aberto",
                    subtitle: "Encerre o aplicativo manualmente antes de desinstalá-lo.",
                    isError: true
                )
                return
            }
        }

        let related = app.relatedFiles.filter { selectedRelatedFileIDs.contains($0.id) }
        let result = await appUninstallerService.uninstall(app: app, selectedRelatedFiles: related)
        await reloadTrashHistory()

        if result.trashed.isEmpty && (!result.failed.isEmpty || !result.blocked.isEmpty) {
            let reason = result.blocked.first?.reason.description ?? result.failed.first?.errorMessage ?? "Erro desconhecido"
            uninstallerBanner = CleanBannerMessage(
                title: "Não foi possível desinstalar \(app.name)",
                subtitle: reason,
                isError: true
            )
            return
        }

        uninstallerBanner = CleanBannerMessage(
            title: "\(app.name) desinstalado (\(DiskFormatting.bytes(result.reclaimedBytes)))",
            subtitle: "\(result.trashed.count) item(ns) — app e restos da Library — movidos para a Lixeira.",
            isError: false
        )

        volumeCapacity = volumeService.readVolumeCapacity()
        await loadInstalledApps()
    }

    func scanLeftovers() async {
        guard !isScanningLeftovers else { return }
        isScanningLeftovers = true
        defer { isScanningLeftovers = false }

        let found = await leftoverDetectorService.scanLeftovers()
        leftoverItems = found
        selectedLeftoverIDs = Set(found.filter { $0.confidence == .high }.map(\.id))
    }

    func toggleLeftoverItem(_ item: LeftoverItem) {
        if selectedLeftoverIDs.contains(item.id) {
            selectedLeftoverIDs.remove(item.id)
        } else {
            selectedLeftoverIDs.insert(item.id)
        }
    }

    func trashSelectedLeftovers() async {
        let items = selectedLeftoverItems
        guard !items.isEmpty, !isCleaningLeftovers else { return }
        isCleaningLeftovers = true
        uninstallerBanner = nil
        defer { isCleaningLeftovers = false }

        let requests = items.map { item in
            TrashRequest(
                url: item.url,
                intent: .leftover,
                knownSizeBytes: item.sizeBytes,
                sourceFeature: "Restos de Apps — \(item.locationLabel)"
            )
        }

        let result = await trashService.trash(requests)
        await reloadTrashHistory()

        uninstallerBanner = CleanBannerMessage(
            title: "\(DiskFormatting.bytes(result.reclaimedBytes)) de restos movidos para a Lixeira",
            subtitle: "\(result.trashed.count) item(ns) órfãos removidos com segurança.",
            isError: result.trashed.isEmpty && !result.failed.isEmpty
        )
        volumeCapacity = volumeService.readVolumeCapacity()
        await scanLeftovers()
    }

    // MARK: - Unified App Updater Actions

    var pendingAppUpdates: [AppUpdateItem] {
        appUpdates.filter { item in
            let state = updateStates[item.id] ?? .available
            if case .updated = state { return false }
            return true
        }
    }

    func checkForAppUpdates() async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        let result = await updaterCoordinator.checkAllUpdates()
        appUpdates = result.updates
        updaterEnvironment = result.environment
        updaterWarnings = result.warnings
        lastUpdateCheck = result.checkedAt

        var states: [String: AppUpdateState] = [:]
        for item in result.updates {
            states[item.id] = .available
        }
        updateStates = states
    }

    func updateSingleApp(_ item: AppUpdateItem) async {
        let finalState = await updaterCoordinator.updateSingle(item) { [weak self] state in
            Task { @MainActor in
                self?.updateStates[item.id] = state
            }
        }
        updateStates[item.id] = finalState
        await reloadTrashHistory()
    }

    func startUpdateAll() {
        updateAllTask?.cancel()
        let itemsToUpdate = pendingAppUpdates
        guard !itemsToUpdate.isEmpty else { return }
        isUpdatingAll = true

        updateAllTask = Task {
            for item in itemsToUpdate {
                if Task.isCancelled { break }
                await updateSingleApp(item)
            }
            self.isUpdatingAll = false
        }
    }

    func cancelUpdateAll() {
        updateAllTask?.cancel()
        updateAllTask = nil
        isUpdatingAll = false
    }

    func installMasViaHomebrew() async {
        guard !isInstallingMas else { return }
        isInstallingMas = true
        defer { isInstallingMas = false }
        do {
            try await updaterCoordinator.installMasCLI()
            await checkForAppUpdates()
        } catch {
            updaterWarnings.append("Erro ao instalar `mas`: \(error.localizedDescription)")
        }
    }
}
