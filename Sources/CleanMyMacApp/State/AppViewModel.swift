import AppKit
import CleanMyMacCore
import Foundation
import Observation

enum SidebarDestination: String, CaseIterable, Identifiable, Hashable {
    case smartScan
    case systemJunk

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartScan: return "Varredura Inteligente"
        case .systemJunk: return "Lixo do Sistema"
        }
    }

    var symbolName: String {
        switch self {
        case .smartScan: return "sparkles"
        case .systemJunk: return "trash.circle"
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

    // Services
    let safetyGuard: SafetyGuard
    let trashService: SafeTrashService
    let permissionService: PermissionService
    private let junkScanner: SystemJunkScanner
    private let smartScanService: SmartScanService
    private let volumeService: VolumeCapacityService

    init() {
        let guardService = SafetyGuard()
        let log = TrashSessionLog()
        let trash = SafeTrashService(safetyGuard: guardService, sessionLog: log)
        let junk = SystemJunkScanner(safetyGuard: guardService)
        let volume = VolumeCapacityService()
        let smart = SmartScanService(
            junkScanner: junk,
            leftoverDetector: NoOpLeftoverDetector(),
            volumeCapacityProvider: volume,
            trashService: trash
        )

        self.safetyGuard = guardService
        self.trashService = trash
        self.permissionService = PermissionService()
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

        // Share the fresh junk report directly with the System Junk view
        junkReport = summary.junkReport
        selectedJunkIDs = Set(summary.junkReport.defaultSelectedItems.map(\.id))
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
}
