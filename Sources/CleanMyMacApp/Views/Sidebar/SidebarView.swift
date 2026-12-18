import CleanMyMacCore
import SwiftUI

struct SidebarView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showSafetyPopover = false

    var body: some View {
        List(selection: $viewModel.selectedDestination) {
            Section("Limpeza") {
                sidebarLink(.smartScan)
                sidebarLink(.systemJunk)
            }

            Section("Armazenamento") {
                sidebarLink(.spaceLens)
                sidebarLink(.largeOld)
            }

            Section("Aplicativos") {
                sidebarLink(.uninstaller)
                sidebarLink(.updater)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button {
                    showSafetyPopover.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Guarda de Segurança")
                                .font(.caption.weight(.semibold))
                            Text("Lixeira primeiro · 100% local")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showSafetyPopover, arrowEdge: .trailing) {
                    SafetyGuardPopoverView(
                        trashHistory: viewModel.trashHistory,
                        onRevealInFinder: viewModel.revealInFinder,
                        onOpenTrash: viewModel.openTrashInFinder
                    )
                }
            }
            .padding(12)
        }
        .navigationTitle("CleanMyMac")
    }

    private func sidebarLink(_ destination: SidebarDestination) -> some View {
        NavigationLink(value: destination) {
            HStack {
                Label(destination.title, systemImage: destination.symbolName)
                Spacer()
                if let badge = badgeText(for: destination) {
                    Text(badge)
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                }
            }
        }
    }

    private func badgeText(for destination: SidebarDestination) -> String? {
        switch destination {
        case .smartScan:
            guard let summary = viewModel.smartScanSummary, summary.totalReclaimableBytes > 0 else { return nil }
            return DiskFormatting.bytes(summary.totalReclaimableBytes)
        case .systemJunk:
            guard let report = viewModel.junkReport, report.totalBytes > 0 else { return nil }
            return DiskFormatting.bytes(report.totalBytes)
        case .spaceLens:
            guard let res = viewModel.spaceLensResult else { return nil }
            return DiskFormatting.bytes(res.totalAllocatedBytes)
        case .largeOld:
            guard !viewModel.largeOldItems.isEmpty else { return nil }
            return "\(viewModel.largeOldItems.count)"
        case .uninstaller:
            guard !viewModel.installedApps.isEmpty else { return nil }
            return "\(viewModel.installedApps.count)"
        case .updater:
            let count = viewModel.pendingAppUpdates.count
            return count > 0 ? "\(count)" : nil
        }
    }
}
