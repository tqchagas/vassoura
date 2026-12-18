import AppKit
import CleanMyMacCore
import SwiftUI

@main
struct CleanMyMacApp: App {
    @State private var viewModel = AppViewModel()
    @State private var monitor = MenuBarMonitorViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("CleanMyMac", id: "main") {
            MainContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 640)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1120, height: 720)

        MenuBarExtra {
            MenuBarAgentView(
                monitor: monitor,
                onOpenMainWindow: {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                },
                onStartSmartScan: {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                    viewModel.selectedDestination = .smartScan
                    Task { await viewModel.runSmartScan() }
                }
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles.rectangle.stack")
                if !monitor.menuBarLabelText.isEmpty {
                    Text(monitor.menuBarLabelText)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(viewModel: viewModel, monitor: monitor)
        }
    }
}

private struct MainContentView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 225, ideal: 250, max: 280)
        } detail: {
            switch viewModel.selectedDestination {
            case .smartScan:
                SmartScanView(viewModel: viewModel)
            case .systemJunk:
                SystemJunkView(viewModel: viewModel)
            case .spaceLens:
                SpaceLensView(viewModel: viewModel)
            case .largeOld:
                LargeOldView(viewModel: viewModel)
            case .uninstaller:
                UninstallerView(viewModel: viewModel)
            case .updater:
                UpdaterView(viewModel: viewModel)
            }
        }
    }
}
