import Foundation

public enum LargeOldCategory: String, Sendable, Hashable, CaseIterable, Identifiable {
    case all
    case videos
    case archives
    case diskImages
    case audio
    case images
    case documents
    case packages
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "Todos"
        case .videos: return "Vídeos"
        case .archives: return "Compactados"
        case .diskImages: return "Imagens de Disco"
        case .audio: return "Áudio"
        case .images: return "Imagens"
        case .documents: return "Documentos"
        case .packages: return "Pacotes"
        case .other: return "Outros"
        }
    }

    public var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .videos: return "film"
        case .archives: return "doc.zipper"
        case .diskImages: return "opticaldiscdrive"
        case .audio: return "waveform"
        case .images: return "photo"
        case .documents: return "doc.richtext"
        case .packages: return "shippingbox"
        case .other: return "doc"
        }
    }

    public static func classify(fileName: String, isPackageBundle: Bool) -> LargeOldCategory {
        if isPackageBundle {
            return .packages
        }
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        switch ext {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm", "wmv", "flv", "ts", "prores":
            return .videos
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst":
            return .archives
        case "dmg", "iso", "img", "pkg", "mpkg", "sparseimage", "sparsebundle", "vmdk", "qcow2":
            return .diskImages
        case "mp3", "wav", "flac", "aac", "m4a", "aiff", "ogg", "alac":
            return .audio
        case "jpg", "jpeg", "png", "heic", "heif", "webp", "tiff", "tif", "psd", "raw", "dng", "cr2", "nef", "gif":
            return .images
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "epub", "csv", "txt":
            return .documents
        default:
            return .other
        }
    }
}

public enum LargeOldAgePreset: String, Sendable, Hashable, CaseIterable, Identifiable {
    case any
    case olderThan30Days
    case olderThan90Days
    case olderThan6Months
    case olderThan1Year

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .any: return "Qualquer idade"
        case .olderThan30Days: return "+30 dias"
        case .olderThan90Days: return "+90 dias"
        case .olderThan6Months: return "+6 meses"
        case .olderThan1Year: return "+1 ano"
        }
    }

    public var minimumAgeSeconds: TimeInterval? {
        switch self {
        case .any: return nil
        case .olderThan30Days: return 30 * 86_400
        case .olderThan90Days: return 90 * 86_400
        case .olderThan6Months: return 180 * 86_400
        case .olderThan1Year: return 365 * 86_400
        }
    }
}

public enum LargeOldSizePreset: UInt64, Sendable, Hashable, CaseIterable, Identifiable {
    case mb50 = 50_000_000
    case mb100 = 100_000_000
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000

    public var id: UInt64 { rawValue }

    public var title: String {
        switch self {
        case .mb50: return "≥ 50 MB"
        case .mb100: return "≥ 100 MB"
        case .mb500: return "≥ 500 MB"
        case .gb1: return "≥ 1 GB"
        }
    }
}

public enum LargeOldSortOrder: String, Sendable, Hashable, CaseIterable, Identifiable {
    case largestFirst
    case oldestFirst
    case nameAscending

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .largestFirst: return "Maior tamanho"
        case .oldestFirst: return "Mais antigos"
        case .nameAscending: return "Nome (A–Z)"
        }
    }
}

public struct LargeOldFilter: Sendable, Hashable {
    public var minSizeBytes: UInt64
    public var category: LargeOldCategory
    public var age: LargeOldAgePreset
    public var sortOrder: LargeOldSortOrder
    public var searchQuery: String

    public init(
        minSizeBytes: UInt64 = LargeOldSizePreset.mb50.rawValue,
        category: LargeOldCategory = .all,
        age: LargeOldAgePreset = .any,
        sortOrder: LargeOldSortOrder = .largestFirst,
        searchQuery: String = ""
    ) {
        self.minSizeBytes = minSizeBytes
        self.category = category
        self.age = age
        self.sortOrder = sortOrder
        self.searchQuery = searchQuery
    }
}

public struct LargeOldFileItem: Sendable, Hashable, Identifiable {
    public var id: Int32 { nodeIndex }
    public let nodeIndex: Int32
    public let name: String
    public let url: URL
    public let sizeBytes: UInt64
    public let lastRelevantDate: Date
    public let category: LargeOldCategory
    public let isPackageBundle: Bool

    public init(
        nodeIndex: Int32,
        name: String,
        url: URL,
        sizeBytes: UInt64,
        lastRelevantDate: Date,
        category: LargeOldCategory,
        isPackageBundle: Bool
    ) {
        self.nodeIndex = nodeIndex
        self.name = name
        self.url = url
        self.sizeBytes = sizeBytes
        self.lastRelevantDate = lastRelevantDate
        self.category = category
        self.isPackageBundle = isPackageBundle
    }
}
