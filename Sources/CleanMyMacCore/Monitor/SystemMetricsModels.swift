import Foundation

public enum MemoryPressureLevel: String, Sendable, Hashable {
    case normal
    case warning
    case critical

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevada"
        case .critical: return "Crítica"
        }
    }
}

public struct TopProcessInfo: Sendable, Hashable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let memoryBytes: UInt64

    public init(pid: Int32, name: String, cpuPercent: Double, memoryBytes: UInt64) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

public struct CPUMetrics: Sendable, Hashable {
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let coreCount: Int
    public let topProcesses: [TopProcessInfo]

    public init(
        totalPercent: Double,
        userPercent: Double,
        systemPercent: Double,
        coreCount: Int,
        topProcesses: [TopProcessInfo] = []
    ) {
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.coreCount = coreCount
        self.topProcesses = topProcesses
    }
}

public struct MemoryMetrics: Sendable, Hashable {
    public let totalBytes: UInt64
    public let activeBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let freeBytes: UInt64
    public let pressure: MemoryPressureLevel

    public init(
        totalBytes: UInt64,
        activeBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        freeBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.totalBytes = totalBytes
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.freeBytes = freeBytes
        self.pressure = pressure
    }

    public var usedBytes: UInt64 {
        min(totalBytes, activeBytes + wiredBytes + compressedBytes)
    }

    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }
}

public struct NetworkMetrics: Sendable, Hashable {
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let interfaceName: String
    public let ipv4Address: String

    public init(
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        interfaceName: String,
        ipv4Address: String
    ) {
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.interfaceName = interfaceName
        self.ipv4Address = ipv4Address
    }
}

public struct BatteryMetrics: Sendable, Hashable {
    public let chargePercent: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let timeRemainingMinutes: Int?
    public let cycleCount: Int
    public let healthPercent: Int?
    public let powerWatts: Double

    public init(
        chargePercent: Int,
        isCharging: Bool,
        isPluggedIn: Bool,
        timeRemainingMinutes: Int?,
        cycleCount: Int,
        healthPercent: Int?,
        powerWatts: Double
    ) {
        self.chargePercent = chargePercent
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.timeRemainingMinutes = timeRemainingMinutes
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.powerWatts = powerWatts
    }
}

public struct SystemMetricsSnapshot: Sendable, Hashable {
    public let timestamp: Date
    public let cpu: CPUMetrics
    public let memory: MemoryMetrics
    public let disk: VolumeCapacitySnapshot
    public let network: NetworkMetrics
    public let battery: BatteryMetrics?
    public let cpuHistory: [Double]

    public init(
        timestamp: Date = Date(),
        cpu: CPUMetrics,
        memory: MemoryMetrics,
        disk: VolumeCapacitySnapshot,
        network: NetworkMetrics,
        battery: BatteryMetrics?,
        cpuHistory: [Double]
    ) {
        self.timestamp = timestamp
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.network = network
        self.battery = battery
        self.cpuHistory = cpuHistory
    }
}
