import Foundation
import Testing
@testable import CleanMyMacCore

@Suite("Native SystemMetricsCollector tests")
struct SystemMetricsTests {

    @Test func collectsValidNonNaNMetricsFromMacOSKernel() async throws {
        let collector = SystemMetricsCollector()
        let first = await collector.sample(includeTopProcesses: true)
        try await Task.sleep(for: .milliseconds(150))
        let second = await collector.sample(includeTopProcesses: true)

        #expect(second.cpu.coreCount >= 1)
        #expect(!second.cpu.totalPercent.isNaN)
        #expect(second.cpu.totalPercent >= 0 && second.cpu.totalPercent <= 100)
        #expect(second.cpuHistory.count == 2)

        #expect(second.memory.totalBytes > 0)
        #expect(second.memory.usedBytes > 0)
        #expect(second.memory.usedFraction > 0 && second.memory.usedFraction <= 1.0)

        #expect(second.disk.totalBytes > 0)
        #expect(!second.network.downloadBytesPerSec.isNaN)
        #expect(!second.network.uploadBytesPerSec.isNaN)

        if let battery = second.battery {
            #expect(battery.chargePercent >= 0 && battery.chargePercent <= 100)
        }
        _ = first
    }
}
