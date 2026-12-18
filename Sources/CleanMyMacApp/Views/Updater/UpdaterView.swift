import AppKit
import CleanMyMacCore
import SwiftUI

struct UpdaterView: View {
    @Bindable var viewModel: AppViewModel
    @State private var expandedNotesIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            if let env = viewModel.updaterEnvironment, !env.hasMas && env.masAppsDetectedCount > 0 {
                masHelperBanner(env: env)
                    .padding([.horizontal, .top], 20)
            }

            if !viewModel.updaterWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(viewModel.updaterWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
                .padding([.horizontal, .top], 20)
            }

            contentArea
        }
        .navigationTitle("Atualizador de Apps")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.isUpdatingAll {
                    Button("Cancelar", role: .destructive) {
                        viewModel.cancelUpdateAll()
                    }
                } else if !viewModel.pendingAppUpdates.isEmpty {
                    Button {
                        viewModel.startUpdateAll()
                    } label: {
                        Label("Atualizar Tudo (\(viewModel.pendingAppUpdates.count))", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.glassProminent)
                }

                Button {
                    Task { await viewModel.checkForAppUpdates() }
                } label: {
                    Label("Verificar", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isCheckingUpdates || viewModel.isUpdatingAll)
            }
        }
        .task {
            if viewModel.lastUpdateCheck == nil && !viewModel.isCheckingUpdates {
                await viewModel.checkForAppUpdates()
            }
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        if viewModel.isCheckingUpdates {
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Verificando atualizações…")
                    .font(.headline)
                Text("Consultando feeds Sparkle (incluindo GitHub), Homebrew Cask e App Store localmente.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.appUpdates.isEmpty {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(.green.opacity(0.12))
                        .frame(width: 96, height: 96)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(.green)
                        .symbolRenderingMode(.hierarchical)
                }
                .glassEffect(.regular, in: .circle)

                Text(viewModel.lastUpdateCheck == nil ? "Atualizador de Apps" : "Todos os seus apps estão atualizados")
                    .font(.title2.bold())

                Text("Suporta Sparkle (com verificação de assinatura e rollback), App Store e Homebrew Cask.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)

                if let env = viewModel.updaterEnvironment {
                    HStack(spacing: 14) {
                        providerPill(title: "Sparkle / GitHub", available: true)
                        providerPill(title: "Homebrew", available: env.hasBrew)
                        providerPill(title: "App Store (mas)", available: env.hasMas)
                    }
                }

                Button {
                    Task { await viewModel.checkForAppUpdates() }
                } label: {
                    Label("Verificar Atualizações", systemImage: "arrow.triangle.2.circlepath")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.appUpdates) { item in
                        updateRow(item)
                    }
                }
                .padding(20)
            }
        }
    }

    private func updateRow(_ item: AppUpdateItem) -> some View {
        let state = viewModel.updateStates[item.id] ?? .available
        let showNotes = expandedNotesIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let bundleURL = item.bundleURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: bundleURL.path))
                        .resizable()
                        .frame(width: 38, height: 38)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(.quaternary)
                            .frame(width: 38, height: 38)
                        Image(systemName: item.source.symbolName)
                            .foregroundStyle(.blue)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(item.appName)
                            .font(.headline)
                        Label(item.source.label, systemImage: item.source.symbolName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(badgeColor(for: item.source))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(badgeColor(for: item.source).opacity(0.14), in: Capsule())
                    }

                    HStack(spacing: 6) {
                        Text(item.currentVersion)
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(item.availableVersion)
                            .fontWeight(.semibold)
                            .foregroundStyle(.blue)
                    }
                    .font(.caption.monospacedDigit())
                }

                Spacer()

                if item.releaseNotes != nil || item.releaseNotesURL != nil {
                    Button {
                        if showNotes {
                            expandedNotesIDs.remove(item.id)
                        } else {
                            expandedNotesIDs.insert(item.id)
                        }
                    } label: {
                        Text(showNotes ? "Ocultar notas" : "Notas")
                            .font(.caption)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                updateActionControl(item: item, state: state)
            }

            if showNotes {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    if let notes = item.releaseNotes {
                        Text(notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(6)
                    }
                    if let url = item.releaseNotesURL {
                        Link("Abrir notas completas no navegador", destination: url)
                            .font(.caption)
                    }
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func updateActionControl(item: AppUpdateItem, state: AppUpdateState) -> some View {
        switch state {
        case .available:
            Button("Atualizar") {
                Task { await viewModel.updateSingleApp(item) }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.small)
            .disabled(viewModel.isUpdatingAll)

        case .downloading, .verifying, .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(state.statusLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

        case .updated:
            Label("Atualizado", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)

        case .requiresInstaller:
            Label("Instalador aberto", systemImage: "shippingbox.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.blue)

        case .requiresManualInstall(let msg):
            Label(msg, systemImage: "folder.badge.person.crop")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)

        case .failed(let msg):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .help(msg)
                Button("Tentar de novo") {
                    Task { await viewModel.updateSingleApp(item) }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
    }

    private func masHelperBanner(env: UpdaterEnvironmentStatus) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bag.badge.plus")
                .font(.title2)
                .foregroundStyle(.blue)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(env.masAppsDetectedCount) app(s) da Mac App Store detectados")
                    .font(.subheadline.weight(.semibold))
                Text("Instale o CLI gratuito `mas` para incluir apps da App Store no botão \"Atualizar Tudo\", ou abra a App Store diretamente.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if env.hasBrew {
                Button {
                    Task { await viewModel.installMasViaHomebrew() }
                } label: {
                    if viewModel.isInstallingMas {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Instalar `mas` via Brew")
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(viewModel.isInstallingMas)
            }

            Button("Abrir App Store") {
                AppStoreUpdateProvider.openAppStoreUpdatesPage()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func providerPill(title: String, available: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(available ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }

    private func badgeColor(for source: UpdateSource) -> Color {
        switch source {
        case .homebrew: return .orange
        case .appStore: return .blue
        case .sparkle: return .purple
        }
    }
}
