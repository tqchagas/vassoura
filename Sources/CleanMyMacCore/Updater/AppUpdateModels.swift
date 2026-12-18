import Foundation

public enum UpdateSource: String, Sendable, Hashable, CaseIterable {
    case homebrew
    case appStore
    case sparkle

    public var label: String {
        switch self {
        case .homebrew: return "Homebrew"
        case .appStore: return "App Store"
        case .sparkle: return "Sparkle"
        }
    }

    public var symbolName: String {
        switch self {
        case .homebrew: return "mug.fill"
        case .appStore: return "bag.fill"
        case .sparkle: return "sparkles"
        }
    }
}

public enum AppUpdateState: Sendable, Hashable {
    case available
    case downloading(progress: Double)
    case verifying
    case installing
    case updated
    case requiresInstaller
    case requiresManualInstall(String)
    case failed(String)

    public var isInProgress: Bool {
        switch self {
        case .downloading, .verifying, .installing: return true
        default: return false
        }
    }

    public var isFinished: Bool {
        switch self {
        case .updated, .requiresInstaller, .requiresManualInstall, .failed: return true
        default: return false
        }
    }

    public var statusLabel: String {
        switch self {
        case .available: return "Disponível"
        case .downloading(let p): return "Baixando \(Int(p * 100))%"
        case .verifying: return "Verificando assinatura…"
        case .installing: return "Instalando…"
        case .updated: return "Atualizado"
        case .requiresInstaller: return "Instalador aberto"
        case .requiresManualInstall(let msg): return msg
        case .failed(let msg): return "Erro: \(msg)"
        }
    }
}

public struct AppUpdateItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let appName: String
    public let bundleIdentifier: String?
    public let bundleURL: URL?
    public let source: UpdateSource
    public let providerIdentifier: String
    public let currentVersion: String
    public let availableVersion: String
    public let downloadURL: URL?
    public let releaseNotes: String?
    public let releaseNotesURL: URL?
    public let expectedTeamIdentifier: String?

    public init(
        id: String,
        appName: String,
        bundleIdentifier: String? = nil,
        bundleURL: URL? = nil,
        source: UpdateSource,
        providerIdentifier: String,
        currentVersion: String,
        availableVersion: String,
        downloadURL: URL? = nil,
        releaseNotes: String? = nil,
        releaseNotesURL: URL? = nil,
        expectedTeamIdentifier: String? = nil
    ) {
        self.id = id
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.bundleURL = bundleURL
        self.source = source
        self.providerIdentifier = providerIdentifier
        self.currentVersion = currentVersion
        self.availableVersion = availableVersion
        self.downloadURL = downloadURL
        self.releaseNotes = releaseNotes
        self.releaseNotesURL = releaseNotesURL
        self.expectedTeamIdentifier = expectedTeamIdentifier
    }
}

public struct UpdaterEnvironmentStatus: Sendable, Hashable {
    public let brewExecutablePath: String?
    public let masExecutablePath: String?
    public let masAppsDetectedCount: Int

    public init(
        brewExecutablePath: String?,
        masExecutablePath: String?,
        masAppsDetectedCount: Int
    ) {
        self.brewExecutablePath = brewExecutablePath
        self.masExecutablePath = masExecutablePath
        self.masAppsDetectedCount = masAppsDetectedCount
    }

    public var hasBrew: Bool { brewExecutablePath != nil }
    public var hasMas: Bool { masExecutablePath != nil }
}

public struct UpdateCheckResult: Sendable, Hashable {
    public let updates: [AppUpdateItem]
    public let environment: UpdaterEnvironmentStatus
    public let warnings: [String]
    public let checkedAt: Date

    public init(
        updates: [AppUpdateItem],
        environment: UpdaterEnvironmentStatus,
        warnings: [String] = [],
        checkedAt: Date = Date()
    ) {
        self.updates = updates
        self.environment = environment
        self.warnings = warnings
        self.checkedAt = checkedAt
    }
}
