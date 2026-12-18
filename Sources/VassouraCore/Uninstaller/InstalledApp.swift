import Foundation

public enum AppDistributionSource: String, Sendable, Hashable, CaseIterable {
    case appStore
    case homebrew
    case sparkle
    case direct

    public var label: String {
        switch self {
        case .appStore: return "App Store"
        case .homebrew: return "Homebrew"
        case .sparkle: return "Sparkle"
        case .direct: return "Direto"
        }
    }
}

public struct AppRelatedFile: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let url: URL
    public let locationLabel: String
    public let sizeBytes: UInt64

    public init(
        id: UUID = UUID(),
        url: URL,
        locationLabel: String,
        sizeBytes: UInt64
    ) {
        self.id = id
        self.url = url
        self.locationLabel = locationLabel
        self.sizeBytes = sizeBytes
    }

    public var displayName: String {
        url.lastPathComponent
    }
}

public struct InstalledApp: Sendable, Hashable, Identifiable {
    public var id: String { bundleURL.path }
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let buildVersion: String
    public let bundleURL: URL
    public let appSizeBytes: UInt64
    public let source: AppDistributionSource
    public let sparkleFeedURL: URL?
    public let teamIdentifier: String?
    public let applicationGroups: Set<String>
    public let lastOpenedDate: Date?
    public let isRunning: Bool
    public let relatedFiles: [AppRelatedFile]

    public init(
        name: String,
        bundleIdentifier: String,
        version: String,
        buildVersion: String,
        bundleURL: URL,
        appSizeBytes: UInt64,
        source: AppDistributionSource,
        sparkleFeedURL: URL? = nil,
        teamIdentifier: String? = nil,
        applicationGroups: Set<String> = [],
        lastOpenedDate: Date? = nil,
        isRunning: Bool = false,
        relatedFiles: [AppRelatedFile] = []
    ) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.buildVersion = buildVersion
        self.bundleURL = bundleURL
        self.appSizeBytes = appSizeBytes
        self.source = source
        self.sparkleFeedURL = sparkleFeedURL
        self.teamIdentifier = teamIdentifier
        self.applicationGroups = applicationGroups
        self.lastOpenedDate = lastOpenedDate
        self.isRunning = isRunning
        self.relatedFiles = relatedFiles
    }

    public var relatedFilesSizeBytes: UInt64 {
        relatedFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalSizeBytes: UInt64 {
        appSizeBytes + relatedFilesSizeBytes
    }
}
