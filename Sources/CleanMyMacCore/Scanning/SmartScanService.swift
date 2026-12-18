import Foundation

public enum LeftoverConfidence: String, Sendable, Hashable, CaseIterable {
    case high
    case medium

    public var label: String {
        switch self {
        case .high: return "Alta confiança"
        case .medium: return "Média confiança"
        }
    }
}

public struct LeftoverItem: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let name: String
    public let url: URL
    public let sizeBytes: UInt64
    public let confidence: LeftoverConfidence
    public let locationLabel: String

    public init(
        id: UUID = UUID(),
        name: String,
        url: URL,
        sizeBytes: UInt64,
        confidence: LeftoverConfidence,
        locationLabel: String
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.sizeBytes = sizeBytes
        self.confidence = confidence
        self.locationLabel = locationLabel
    }
}

public protocol LeftoverDetecting: Sendable {
    func scanLeftovers() async -> [LeftoverItem]
}

/// Default Phase 1–2 provider before Phase 3 wires `LeftoverDetectorService`.
public struct NoOpLeftoverDetector: LeftoverDetecting, Sendable {
    public init() {}
    public func scanLeftovers() async -> [LeftoverItem] { [] }
}

public struct SmartScanSummary: Sendable, Hashable {
    public let junkReport: SystemJunkReport
    public let allLeftovers: [LeftoverItem]
    public let volumeCapacity: VolumeCapacitySnapshot
    public let scanDurationSeconds: Double

    public init(
        junkReport: SystemJunkReport,
        allLeftovers: [LeftoverItem],
        volumeCapacity: VolumeCapacitySnapshot,
        scanDurationSeconds: Double
    ) {
        self.junkReport = junkReport
        self.allLeftovers = allLeftovers
        self.volumeCapacity = volumeCapacity
        self.scanDurationSeconds = scanDurationSeconds
    }

    public var highConfidenceLeftovers: [LeftoverItem] {
        allLeftovers.filter { $0.confidence == .high }
    }

    public var leftoversBytes: UInt64 {
        highConfidenceLeftovers.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalReclaimableBytes: UInt64 {
        junkReport.defaultSelectedBytes + leftoversBytes
    }

    public var projectedFreeBytes: UInt64 {
        volumeCapacity.importantAvailableBytes + totalReclaimableBytes
    }

    public var totalReclaimableItemCount: Int {
        junkReport.defaultSelectedItems.count + highConfidenceLeftovers.count
    }
}

public struct SmartScanService: Sendable {
    private let junkScanner: SystemJunkScanner
    private let leftoverDetector: any LeftoverDetecting
    private let volumeCapacityProvider: any VolumeCapacityProviding
    private let trashService: SafeTrashService

    public init(
        junkScanner: SystemJunkScanner = SystemJunkScanner(),
        leftoverDetector: any LeftoverDetecting = NoOpLeftoverDetector(),
        volumeCapacityProvider: any VolumeCapacityProviding = VolumeCapacityService(),
        trashService: SafeTrashService = SafeTrashService()
    ) {
        self.junkScanner = junkScanner
        self.leftoverDetector = leftoverDetector
        self.volumeCapacityProvider = volumeCapacityProvider
        self.trashService = trashService
    }

    /// Runs System Junk, App Leftovers, and Disk Capacity concurrently (target ~2s).
    public func runSmartScan() async -> SmartScanSummary {
        let start = CFAbsoluteTimeGetCurrent()

        async let junkTask = junkScanner.scan()
        async let leftoversTask = leftoverDetector.scanLeftovers()
        let capacity = volumeCapacityProvider.readVolumeCapacity(for: URL(fileURLWithPath: "/"))

        let (junkReport, leftovers) = await (junkTask, leftoversTask)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        return SmartScanSummary(
            junkReport: junkReport,
            allLeftovers: leftovers,
            volumeCapacity: capacity,
            scanDurationSeconds: elapsed
        )
    }

    /// Moves all default-selected System Junk items and high-confidence App Leftovers to Trash.
    public func clean(summary: SmartScanSummary) async -> TrashBatchResult {
        var requests: [TrashRequest] = summary.junkReport.defaultSelectedItems.map { item in
            TrashRequest(
                url: item.url,
                intent: .systemJunk,
                knownSizeBytes: item.sizeBytes,
                sourceFeature: "Varredura Inteligente — \(item.category.title)"
            )
        }

        requests.append(contentsOf: summary.highConfidenceLeftovers.map { leftover in
            TrashRequest(
                url: leftover.url,
                intent: .leftover,
                knownSizeBytes: leftover.sizeBytes,
                sourceFeature: "Varredura Inteligente — Restos de Apps"
            )
        })

        return await trashService.trash(requests)
    }
}
