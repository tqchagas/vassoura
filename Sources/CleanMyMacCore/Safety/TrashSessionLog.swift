import Foundation

public struct TrashLogEntry: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let originalPath: String
    public let trashPath: String
    public let byteSize: UInt64
    public let timestamp: Date
    public let sourceFeature: String

    public init(
        id: UUID = UUID(),
        originalPath: String,
        trashPath: String,
        byteSize: UInt64,
        timestamp: Date = Date(),
        sourceFeature: String
    ) {
        self.id = id
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.byteSize = byteSize
        self.timestamp = timestamp
        self.sourceFeature = sourceFeature
    }

    public var displayName: String {
        URL(fileURLWithPath: originalPath).lastPathComponent
    }
}

public actor TrashSessionLog {
    private let storageURL: URL
    private let maxEntries: Int
    private var entries: [TrashLogEntry] = []
    private var hasLoaded = false

    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("CleanMyMac", isDirectory: true)
            .appendingPathComponent("trash-history.json")
    }

    public init(storageURL: URL = TrashSessionLog.defaultStorageURL, maxEntries: Int = 500) {
        self.storageURL = storageURL
        self.maxEntries = max(1, maxEntries)
    }

    public func recentEntries(limit: Int? = nil) -> [TrashLogEntry] {
        loadIfNeeded()
        if let limit, limit < entries.count {
            return Array(entries.prefix(limit))
        }
        return entries
    }

    public func append(_ entry: TrashLogEntry) {
        loadIfNeeded()
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
        persist()
    }

    public func clear() {
        entries.removeAll()
        hasLoaded = true
        persist()
    }

    private func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([TrashLogEntry].self, from: data) {
            entries = Array(decoded.prefix(maxEntries))
        }
    }

    private func persist() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
