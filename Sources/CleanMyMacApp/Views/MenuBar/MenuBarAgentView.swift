import AppKit
import CleanMyMacCore
import SwiftUI

struct MenuBarAgentView: View {
    @Bindable var monitor: MenuBarMonitorViewModel
    let onOpenMainWindow: () -> Void
    let onStartSmartScan: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .foregroundStyle(.blue)
                    Text("CleanMyMac")
                        .font(.headline)
                }
                Spacer()
                Button("Abrir App", action: onOpenMainWindow)
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            if let snap = monitor.snapshot {
                cpuCard(snap)
                memoryCard(snap.memory)
                diskCard(snap.disk)
                networkCard(snap.network)
                if let battery = snap.battery {
                    batteryCard(battery)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Lendo sensores do Mac…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 24)
            }

            Divider()

            HStack {
                Button {
                    onStartSmartScan()
                } label: {
                    Label("Varredura Rápida", systemImage: "sparkles")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)

                Spacer()

                Button("Sair") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 340)
        .onAppear {
            monitor.isPopoverVisible = true
        }
        .onDisappear {
            monitor.isPopoverVisible = false
        }
    }

    // MARK: - Metric Cards

    private func cpuCard(_ snap: SystemMetricsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("CPU", systemImage: "cpu")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%.1f%%", snap.cpu.totalPercent))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(snap.cpu.totalPercent > 80 ? .orange : .primary)
            }

            // Sparkline of last 30 samples
            SparklineView(values: snap.cpuHistory, color: snap.cpu.totalPercent > 80 ? .orange : .blue)
                .frame(height: 28)

            HStack {
                Text(String(format: "Usuário %.0f%% · Sistema %.0f%%", snap.cpu.userPercent, snap.cpu.systemPercent))
                Spacer()
                Text("\(snap.cpu.coreCount) núcleos")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)

            if !snap.cpu.topProcesses.isEmpty {
                Divider()
                VStack(spacing: 3) {
                    ForEach(snap.cpu.topProcesses) { proc in
                        HStack {
                            Text(proc.name)
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func memoryCard(_ mem: MemoryMetrics) -> some View {
        let pressureColor: Color = switch mem.pressure {
        case .normal: .green
        case .warning: .orange
        case .critical: .red
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Memória", systemImage: "memorychip")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Pressão: \(mem.pressure.label)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(pressureColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(pressureColor.opacity(0.14), in: Capsule())
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(pressureColor)
                        .frame(width: max(6, geo.size.width * mem.usedFraction))
                }
            }
            .frame(height: 6)

            HStack {
                Text("\(DiskFormatting.bytes(mem.usedBytes)) / \(DiskFormatting.bytes(mem.totalBytes))")
                Spacer()
                Text("Comprimida: \(DiskFormatting.bytes(mem.compressedBytes))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func diskCard(_ disk: VolumeCapacitySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Disco", systemImage: "internaldrive")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(DiskFormatting.bytes(disk.importantAvailableBytes)) livres")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(disk.usedFraction > 0.88 ? .orange : .teal)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(disk.usedFraction > 0.88 ? Color.orange : Color.teal)
                        .frame(width: max(6, geo.size.width * disk.usedFraction))
                }
            }
            .frame(height: 6)

            HStack {
                Text("Usado: \(DiskFormatting.bytes(disk.usedBytes))")
                Spacer()
                Text("Total: \(DiskFormatting.bytes(disk.totalBytes))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func networkCard(_ net: NetworkMetrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Rede", systemImage: "network")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(net.ipv4Address.isEmpty ? net.interfaceName : "\(net.interfaceName) · \(net.ipv4Address)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                    Text(formatRate(net.downloadBytesPerSec))
                        .font(.caption.monospacedDigit().weight(.medium))
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(.purple)
                    Text(formatRate(net.uploadBytesPerSec))
                        .font(.caption.monospacedDigit().weight(.medium))
                }
            }
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func batteryCard(_ bat: BatteryMetrics) -> some View {
        let iconName = bat.isCharging ? "battery.100.bolt" : (bat.chargePercent > 20 ? "battery.75" : "battery.25")
        let tint: Color = bat.isCharging ? .green : (bat.chargePercent <= 20 ? .red : .green)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Bateria", systemImage: iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary, tint)
                Spacer()
                Text("\(bat.chargePercent)%")
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(tint)
            }

            HStack {
                if let health = bat.healthPercent {
                    Text("Saúde \(health)%")
                }
                Text("· \(bat.cycleCount) ciclos")
                Spacer()
                if abs(bat.powerWatts) >= 0.1 {
                    Text(String(format: "%.1f W", abs(bat.powerWatts)))
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    private func formatRate(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped < 1024 {
            return String(format: "%.0f B/s", clamped)
        } else if clamped < 1_048_576 {
            return String(format: "%.1f KB/s", clamped / 1024)
        } else {
            return String(format: "%.2f MB/s", clamped / 1_048_576)
        }
    }
}

private struct SparklineView: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let stepX = size.width / CGFloat(max(1, values.count - 1))

            var linePath = Path()
            var fillPath = Path()

            for (idx, val) in values.enumerated() {
                let x = CGFloat(idx) * stepX
                let clamped = min(max(val / 100.0, 0), 1)
                let y = size.height - (CGFloat(clamped) * (size.height - 4)) - 2
                if idx == 0 {
                    linePath.move(to: CGPoint(x: x, y: y))
                    fillPath.move(to: CGPoint(x: x, y: size.height))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                } else {
                    linePath.addLine(to: CGPoint(x: x, y: y))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                }
            }

            fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
            fillPath.closeSubpath()

            context.fill(fillPath, with: .color(color.opacity(0.18)))
            context.stroke(linePath, with: .color(color), lineWidth: 1.5)
        }
    }
}
