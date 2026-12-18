import Foundation

public enum JunkCategoryKind: String, Sendable, Hashable, CaseIterable, Identifiable {
    case appCaches
    case appLogs
    case xcodeDerivedData
    case xcodeOptional
    case npmCache
    case pnpmCache
    case bunCache
    case gradleCache
    case cargoCache

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appCaches: return "Caches de Apps"
        case .appLogs: return "Logs e Diagnósticos"
        case .xcodeDerivedData: return "Xcode DerivedData"
        case .xcodeOptional: return "Xcode (Opcional)"
        case .npmCache: return "Cache do npm"
        case .pnpmCache: return "Store do pnpm"
        case .bunCache: return "Cache do bun"
        case .gradleCache: return "Caches do Gradle"
        case .cargoCache: return "Caches do Cargo"
        }
    }

    public var subtitle: String {
        switch self {
        case .appCaches: return "Arquivos temporários de aplicativos em ~/Library/Caches"
        case .appLogs: return "Registros de execução e relatórios de falhas antigos"
        case .xcodeDerivedData: return "Builds intermediários e índices regeneráveis do Xcode"
        case .xcodeOptional: return "Caches do Simulator e símbolos antigos de dispositivos iOS"
        case .npmCache: return "Pacotes em cache e logs do npm (~/.npm)"
        case .pnpmCache: return "Pacotes no store do pnpm (baixados novamente se necessários)"
        case .bunCache: return "Cache de instalação do bun (~/.bun/install/cache)"
        case .gradleCache: return "Artefatos compilados do Gradle (preserva gradle.properties)"
        case .cargoCache: return "Cache de crates e clones Git do Cargo (preserva ~/.cargo/bin)"
        }
    }

    public var symbolName: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .appLogs: return "doc.text.magnifyingglass"
        case .xcodeDerivedData: return "hammer.fill"
        case .xcodeOptional: return "wrench.and.screwdriver"
        case .npmCache: return "shippingbox"
        case .pnpmCache: return "shippingbox.fill"
        case .bunCache: return "hare"
        case .gradleCache: return "cube.transparent"
        case .cargoCache: return "gearshape.2.fill"
        }
    }
}

public struct JunkItem: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let name: String
    public let url: URL
    public let sizeBytes: UInt64
    public let itemCount: Int
    public let category: JunkCategoryKind
    public let isDefaultSelected: Bool
    public let isRunningApp: Bool
    public let warningNote: String?

    public init(
        id: UUID = UUID(),
        name: String,
        url: URL,
        sizeBytes: UInt64,
        itemCount: Int,
        category: JunkCategoryKind,
        isDefaultSelected: Bool,
        isRunningApp: Bool = false,
        warningNote: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.category = category
        self.isDefaultSelected = isDefaultSelected
        self.isRunningApp = isRunningApp
        self.warningNote = warningNote
    }
}

public struct JunkCategoryResult: Sendable, Hashable, Identifiable {
    public var id: JunkCategoryKind { kind }
    public let kind: JunkCategoryKind
    public let items: [JunkItem]

    public init(kind: JunkCategoryKind, items: [JunkItem]) {
        self.kind = kind
        self.items = items
    }

    public var totalBytes: UInt64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    public var defaultSelectedBytes: UInt64 {
        items.filter(\.isDefaultSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    public var totalItemCount: Int {
        items.reduce(0) { $0 + $1.itemCount }
    }
}

public struct SystemJunkReport: Sendable, Hashable {
    public let categories: [JunkCategoryResult]
    public let scanDurationSeconds: Double

    public init(categories: [JunkCategoryResult], scanDurationSeconds: Double) {
        self.categories = categories
        self.scanDurationSeconds = scanDurationSeconds
    }

    public var allItems: [JunkItem] {
        categories.flatMap(\.items)
    }

    public var totalBytes: UInt64 {
        categories.reduce(0) { $0 + $1.totalBytes }
    }

    public var defaultSelectedBytes: UInt64 {
        categories.reduce(0) { $0 + $1.defaultSelectedBytes }
    }

    public var defaultSelectedItems: [JunkItem] {
        allItems.filter(\.isDefaultSelected)
    }
}
