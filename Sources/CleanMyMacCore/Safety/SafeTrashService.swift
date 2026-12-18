import AppKit
import Foundation

public protocol TrashExecutor: Sendable {
    func moveToTrash(_ url: URL, intent: SafetyIntent) async throws -> URL
}

public struct SystemTrashExecutor: TrashExecutor, Sendable {
    public init() {}

    public func moveToTrash(_ url: URL, intent: SafetyIntent) async throws -> URL {
        do {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
            if let finalURL = resultingURL as URL? {
                return finalURL
            }
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".Trash/\(url.lastPathComponent)")
        } catch {
            // For /Applications bundles that require Finder authentication, fall back to NSWorkspace.recycle
            if intent == .uninstallApp || intent == .replaceUpdatingApp {
                return try await recycleViaWorkspace(url)
            }
            throw error
        }
    }

    private func recycleViaWorkspace(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.recycle([url]) { newURLs, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let trashed = newURLs[url] {
                    continuation.resume(returning: trashed)
                } else {
                    let fallback = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent(".Trash/\(url.lastPathComponent)")
                    continuation.resume(returning: fallback)
                }
            }
        }
    }
}

public struct TrashRequest: Sendable, Hashable {
    public let url: URL
    public let intent: SafetyIntent
    public let knownSizeBytes: UInt64?
    public let sourceFeature: String

    public init(
        url: URL,
        intent: SafetyIntent,
        knownSizeBytes: UInt64? = nil,
        sourceFeature: String
    ) {
        self.url = url
        self.intent = intent
        self.knownSizeBytes = knownSizeBytes
        self.sourceFeature = sourceFeature
    }
}

public struct TrashedItemOutcome: Sendable, Hashable {
    public let originalURL: URL
    public let trashURL: URL
    public let byteSize: UInt64

    public init(originalURL: URL, trashURL: URL, byteSize: UInt64) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.byteSize = byteSize
    }
}

public struct BlockedItemOutcome: Sendable, Hashable {
    public let url: URL
    public let reason: SafetyBlockReason

    public init(url: URL, reason: SafetyBlockReason) {
        self.url = url
        self.reason = reason
    }
}

public struct FailedItemOutcome: Sendable, Hashable {
    public let url: URL
    public let errorMessage: String

    public init(url: URL, errorMessage: String) {
        self.url = url
        self.errorMessage = errorMessage
    }
}

public struct TrashBatchResult: Sendable, Hashable {
    public let trashed: [TrashedItemOutcome]
    public let blocked: [BlockedItemOutcome]
    public let failed: [FailedItemOutcome]

    public init(
        trashed: [TrashedItemOutcome],
        blocked: [BlockedItemOutcome],
        failed: [FailedItemOutcome]
    ) {
        self.trashed = trashed
        self.blocked = blocked
        self.failed = failed
    }

    public var reclaimedBytes: UInt64 {
        trashed.reduce(0) { $0 + $1.byteSize }
    }
}

/// The single deletion funnel across the entire CleanMyMac codebase.
/// Validates every URL with `SafetyGuard` and always moves to Trash (never permanent unlink).
public struct SafeTrashService: Sendable {
    public let safetyGuard: SafetyGuard
    private let executor: any TrashExecutor
    public let sessionLog: TrashSessionLog

    public init(
        safetyGuard: SafetyGuard = SafetyGuard(),
        executor: any TrashExecutor = SystemTrashExecutor(),
        sessionLog: TrashSessionLog = TrashSessionLog()
    ) {
        self.safetyGuard = safetyGuard
        self.executor = executor
        self.sessionLog = sessionLog
    }

    public func trash(_ requests: [TrashRequest]) async -> TrashBatchResult {
        var trashed: [TrashedItemOutcome] = []
        var blocked: [BlockedItemOutcome] = []
        var failed: [FailedItemOutcome] = []

        for request in requests {
            switch safetyGuard.validate(request.url, intent: request.intent) {
            case .blocked(let reason):
                blocked.append(BlockedItemOutcome(url: request.url, reason: reason))
                continue

            case .allowed(let resolvedURL):
                let sizeBytes = request.knownSizeBytes ?? Self.quickSize(of: resolvedURL)
                do {
                    let trashURL = try await executor.moveToTrash(resolvedURL, intent: request.intent)
                    let outcome = TrashedItemOutcome(
                        originalURL: resolvedURL,
                        trashURL: trashURL,
                        byteSize: sizeBytes
                    )
                    trashed.append(outcome)
                    await sessionLog.append(
                        TrashLogEntry(
                            originalPath: resolvedURL.path,
                            trashPath: trashURL.path,
                            byteSize: sizeBytes,
                            sourceFeature: request.sourceFeature
                        )
                    )
                } catch {
                    failed.append(
                        FailedItemOutcome(
                            url: resolvedURL,
                            errorMessage: error.localizedDescription
                        )
                    )
                }
            }
        }

        return TrashBatchResult(trashed: trashed, blocked: blocked, failed: failed)
    }

    private static func quickSize(of url: URL) -> UInt64 {
        guard let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) else {
            return 0
        }
        if let alloc = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize, alloc > 0 {
            return UInt64(alloc)
        }
        return 0
    }
}
