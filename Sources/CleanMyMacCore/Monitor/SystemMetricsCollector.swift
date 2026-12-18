import CSystemScanner
import Foundation

/// Lightweight native macOS telemetry collector using direct Mach/sysctl/getifaddrs/IOKit calls.
/// Zero subprocess spawning; maintains a 30-sample CPU sparkline history buffer.
public actor SystemMetricsCollector {
    private let volumeService: VolumeCapacityService
    private let maxHistoryCount: Int

    private var lastCPUTicks: cmm_cpu_ticks_t?
    private var lastNetworkStats: (rx: UInt64, tx: UInt64, time: CFAbsoluteTime)?
    private var lastProcessTimes: [Int32: UInt64] = [:]
    private var lastProcessSampleTime: CFAbsoluteTime = 0
    private var cpuHistory: [Double] = []

    public init(
        volumeService: VolumeCapacityService = VolumeCapacityService(),
        maxHistoryCount: Int = 30
    ) {
        self.volumeService = volumeService
        self.maxHistoryCount = max(5, maxHistoryCount)
    }

    public func sample(includeTopProcesses: Bool = true) -> SystemMetricsSnapshot {
        let now = CFAbsoluteTimeGetCurrent()

        let cpu = sampleCPU(now: now, includeTopProcesses: includeTopProcesses)
        let memory = sampleMemory()
        let disk = volumeService.readVolumeCapacity(for: URL(fileURLWithPath: "/"))
        let network = sampleNetwork(now: now)
        let battery = sampleBattery()

        cpuHistory.append(cpu.totalPercent)
        if cpuHistory.count > maxHistoryCount {
            cpuHistory.removeFirst(cpuHistory.count - maxHistoryCount)
        }

        return SystemMetricsSnapshot(
            timestamp: Date(),
            cpu: cpu,
            memory: memory,
            disk: disk,
            network: network,
            battery: battery,
            cpuHistory: cpuHistory
        )
    }

    private func sampleCPU(now: CFAbsoluteTime, includeTopProcesses: Bool) -> CPUMetrics {
        var current = cmm_cpu_ticks_t()
        let ok = cmm_read_cpu_ticks(&current) == 0

        var userPct = 0.0
        var sysPct = 0.0
        var totalPct = 0.0

        if ok, let prev = lastCPUTicks {
            let dUser = current.user_ticks >= prev.user_ticks ? current.user_ticks - prev.user_ticks : 0
            let dSys = current.system_ticks >= prev.system_ticks ? current.system_ticks - prev.system_ticks : 0
            let dIdle = current.idle_ticks >= prev.idle_ticks ? current.idle_ticks - prev.idle_ticks : 0
            let dNice = current.nice_ticks >= prev.nice_ticks ? current.nice_ticks - prev.nice_ticks : 0
            let total = Double(dUser + dSys + dIdle + dNice)
            if total > 0 {
                userPct = min(100, (Double(dUser + dNice) / total) * 100.0)
                sysPct = min(100, (Double(dSys) / total) * 100.0)
                totalPct = min(100, userPct + sysPct)
            }
        }
        if ok {
            lastCPUTicks = current
        }

        let topProcs = includeTopProcesses ? sampleTopProcesses(now: now) : []

        return CPUMetrics(
            totalPercent: totalPct,
            userPercent: userPct,
            systemPercent: sysPct,
            coreCount: max(1, Int(current.core_count)),
            topProcesses: topProcs
        )
    }

    private func sampleTopProcesses(now: CFAbsoluteTime) -> [TopProcessInfo] {
        let maxProcs = 512
        var buffer = [cmm_process_sample_t](repeating: cmm_process_sample_t(), count: maxProcs)
        let count = Int(cmm_read_process_samples(&buffer, Int32(maxProcs)))
        guard count > 0 else { return [] }

        let dt = now - lastProcessSampleTime
        var nextTimes: [Int32: UInt64] = [:]
        nextTimes.reserveCapacity(count)

        var candidates: [TopProcessInfo] = []
        for i in 0..<count {
            var sample = buffer[i]
            let pid = sample.pid
            nextTimes[pid] = sample.total_cpu_time_ns

            let name = withUnsafeBytes(of: &sample.name) { raw -> String in
                let ptr = raw.bindMemory(to: CChar.self).baseAddress!
                return String(cString: ptr)
            }

            var pct = 0.0
            if dt > 0.1, let prevNs = lastProcessTimes[pid], sample.total_cpu_time_ns >= prevNs {
                let deltaNs = Double(sample.total_cpu_time_ns - prevNs)
                pct = (deltaNs / (dt * 1_000_000_000.0)) * 100.0
            }

            candidates.append(
                TopProcessInfo(
                    pid: pid,
                    name: name,
                    cpuPercent: pct,
                    memoryBytes: sample.resident_bytes
                )
            )
        }

        lastProcessTimes = nextTimes
        lastProcessSampleTime = now

        // First sample has 0 CPU deltas, so fall back to sorting by resident memory until second sample
        if dt <= 0.1 || candidates.allSatisfy({ $0.cpuPercent == 0 }) {
            return Array(candidates.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(3))
        }
        return Array(candidates.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(3))
    }

    private func sampleMemory() -> MemoryMetrics {
        var raw = cmm_memory_stats_t()
        _ = cmm_read_memory_stats(&raw)

        let pressure: MemoryPressureLevel
        switch raw.pressure_level {
        case 4: pressure = .critical
        case 2: pressure = .warning
        default: pressure = .normal
        }

        return MemoryMetrics(
            totalBytes: raw.total_bytes,
            activeBytes: raw.active_bytes,
            wiredBytes: raw.wired_bytes,
            compressedBytes: raw.compressed_bytes,
            freeBytes: raw.free_bytes,
            pressure: pressure
        )
    }

    private func sampleNetwork(now: CFAbsoluteTime) -> NetworkMetrics {
        var raw = cmm_network_stats_t()
        _ = cmm_read_network_stats(&raw)

        let iface = withUnsafeBytes(of: &raw.primary_interface) { ptr in
            String(cString: ptr.bindMemory(to: CChar.self).baseAddress!)
        }
        let ipv4 = withUnsafeBytes(of: &raw.ipv4_address) { ptr in
            String(cString: ptr.bindMemory(to: CChar.self).baseAddress!)
        }

        var downRate = 0.0
        var upRate = 0.0
        if let prev = lastNetworkStats {
            let dt = now - prev.time
            if dt > 0.05 {
                let dRx = raw.rx_bytes >= prev.rx ? raw.rx_bytes - prev.rx : 0
                let dTx = raw.tx_bytes >= prev.tx ? raw.tx_bytes - prev.tx : 0
                downRate = Double(dRx) / dt
                upRate = Double(dTx) / dt
            }
        }
        lastNetworkStats = (raw.rx_bytes, raw.tx_bytes, now)

        return NetworkMetrics(
            downloadBytesPerSec: downRate,
            uploadBytesPerSec: upRate,
            interfaceName: iface.isEmpty ? "en0" : iface,
            ipv4Address: ipv4
        )
    }

    private func sampleBattery() -> BatteryMetrics? {
        var raw = cmm_battery_stats_t()
        _ = cmm_read_battery_stats(&raw)
        guard raw.has_battery != 0 else { return nil }

        return BatteryMetrics(
            chargePercent: min(max(Int(raw.charge_percent), 0), 100),
            isCharging: raw.is_charging != 0,
            isPluggedIn: raw.is_plugged_in != 0,
            timeRemainingMinutes: raw.time_remaining_minutes >= 0 ? Int(raw.time_remaining_minutes) : nil,
            cycleCount: Int(raw.cycle_count),
            healthPercent: raw.health_percent >= 0 ? Int(raw.health_percent) : nil,
            powerWatts: raw.power_watts
        )
    }
}
