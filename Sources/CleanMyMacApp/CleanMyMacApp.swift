import CleanMyMacCore
import SwiftUI

@main
struct CleanMyMacApp: App {
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("CleanMyMac") {
            MainContentView(viewModel: viewModel)
                .frame(minWidth: 920, minHeight: 620)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1080, height: 700)

        Settings {
            SettingsView(viewModel: viewModel)
        }
    }
}

private struct MainContentView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        NavigationSplitView {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 280)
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
            }
        }
    }
}
