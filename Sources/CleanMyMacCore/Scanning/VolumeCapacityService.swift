import Foundation

public struct VolumeCapacitySnapshot: Sendable, Hashable {
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let importantAvailableBytes: UInt64

    public init(totalBytes: UInt64, freeBytes: UInt64, importantAvailableBytes: UInt64) {
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.importantAvailableBytes = importantAvailableBytes
    }

    public var usedBytes: UInt64 {
        totalBytes >= importantAvailableBytes ? totalBytes - importantAvailableBytes : 0
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }
}

public protocol VolumeCapacityProviding: Sendable {
    func readVolumeCapacity(for url: URL) -> VolumeCapacitySnapshot
}

public struct VolumeCapacityService: VolumeCapacityProviding, Sendable {
    public init() {}

    public func readVolumeCapacity(for url: URL = URL(fileURLWithPath: "/")) -> VolumeCapacitySnapshot {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]

        if let values = try? url.resourceValues(forKeys: keys) {
            let total = UInt64(max(0, values.volumeTotalCapacity ?? 0))
            let free = UInt64(max(0, values.volumeAvailableCapacity ?? 0))
            let important = UInt64(max(0, values.volumeAvailableCapacityForImportantUsage ?? Int64(free)))
            if total > 0 {
                return VolumeCapacitySnapshot(
                    totalBytes: total,
                    freeBytes: free,
                    importantAvailableBytes: important
                )
            }
        }

        var st = statfs()
        if statfs(url.path, &st) == 0 {
            let blockSize = UInt64(st.f_bsize)
            let total = UInt64(st.f_blocks) * blockSize
            let free = UInt64(st.f_bavail) * blockSize
            return VolumeCapacitySnapshot(
                totalBytes: total,
                freeBytes: free,
                importantAvailableBytes: free
            )
        }

        return VolumeCapacitySnapshot(totalBytes: 0, freeBytes: 0, importantAvailableBytes: 0)
    }
}
