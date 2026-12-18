import CleanMyMacCore
import Foundation
import Observation

@MainActor
@Observable
final class MenuBarMonitorViewModel {
    var snapshot: SystemMetricsSnapshot?
    var isPopoverVisible = false {
        didSet {
            restartLoopIfNeeded()
        }
    }
    var showCompactMetricInMenuBar = true

    private let collector = SystemMetricsCollector()
    private var pollingTask: Task<Void, Never>?

    init() {
        startPolling()
    }

    var menuBarLabelText: String {
        guard showCompactMetricInMenuBar, let snap = snapshot else { return "" }
        return String(format: "%.0f%%", snap.cpu.totalPercent)
    }

    func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let detailed = self.isPopoverVisible
                let snap = await self.collector.sample(includeTopProcesses: detailed)
                self.snapshot = snap
                let intervalSeconds: UInt64 = detailed ? 2 : 8
                try? await Task.sleep(for: .seconds(intervalSeconds))
            }
        }
    }

    private func restartLoopIfNeeded() {
        startPolling()
    }
}
