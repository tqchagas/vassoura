import AppKit
import CleanMyMacCore
import SwiftUI

enum UninstallerTab: String, CaseIterable, Identifiable, Hashable {
    case installedApps
    case leftovers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .installedApps: return "Apps Instalados"
        case .leftovers: return "Restos de Apps"
        }
    }
}

struct UninstallerView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.uninstallerBanner {
                HStack(spacing: 10) {
                    Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(banner.isError ? .orange : .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(banner.title).font(.subheadline.weight(.semibold))
                        Text(banner.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Abrir Lixeira", action: viewModel.openTrashInFinder)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                .padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
                .padding([.horizontal, .top], 20)
            }

            switch viewModel.uninstallerTab {
            case .installedApps:
                installedAppsContent
            case .leftovers:
                leftoversContent
            }
        }
        .navigationTitle("Desinstalador")
        .searchable(text: $viewModel.uninstallerSearchQuery, prompt: "Buscar apps ou resíduos…")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Modo", selection: $viewModel.uninstallerTab) {
                    ForEach(UninstallerTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Button {
                    Task {
                        if viewModel.uninstallerTab == .installedApps {
                            await viewModel.loadInstalledApps()
                        } else {
                            await viewModel.scanLeftovers()
                        }
                    }
                } label: {
                    Label("Atualizar", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoadingApps || viewModel.isScanningLeftovers)
            }
        }
        .task {
            if viewModel.installedApps.isEmpty && !viewModel.isLoadingApps {
                await viewModel.loadInstalledApps()
            }
            if viewModel.leftoverItems.isEmpty && !viewModel.isScanningLeftovers {
                await viewModel.scanLeftovers()
            }
        }
    }

    // MARK: - Tab 1: Installed Apps

    @ViewBuilder
    private var installedAppsContent: some View {
        if viewModel.isLoadingApps {
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Mapeando aplicativos e arquivos espalhados na Library…")
                    .font(.headline)
                Text("Verificando /Applications, ~/Applications e ~/Library sem tocar em pastas do sistema.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.filteredInstalledApps.isEmpty {
            ContentUnavailableView(
                "Nenhum aplicativo encontrado",
                systemImage: "square.stack.3d.down.right",
                description: Text("Tente limpar o filtro de busca ou clique em Atualizar.")
            )
        } else {
            HStack(spacing: 16) {
                // Left master list of apps
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(viewModel.filteredInstalledApps) { app in
                            appListRow(app)
                        }
                    }
                    .padding(12)
                }
                .frame(minWidth: 300, maxWidth: 370)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))

                // Right detail inspector with Library footprint checkboxes
                if let selectedApp = viewModel.selectedInstalledApp {
                    appDetailPanel(selectedApp)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .glassEffect(.regular, in: .rect(cornerRadius: 20))
                } else {
                    ContentUnavailableView(
                        "Selecione um aplicativo",
                        systemImage: "app.dashed",
                        description: Text("Escolha um app à esquerda para ver o bundle e todos os arquivos relacionados na ~/Library.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                }
            }
            .padding(20)
        }
    }

    private func appListRow(_ app: InstalledApp) -> some View {
        let isSelected = viewModel.selectedInstalledAppID == app.id
        let icon = NSWorkspace.shared.icon(forFile: app.bundleURL.path)

        return HStack(spacing: 10) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if app.isRunning {
                        Circle()
                            .fill(.green)
                            .frame(width: 6, height: 6)
                            .help("App em execução")
                    }
                }
                Text("v\(app.version) · \(app.source.label)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(DiskFormatting.bytes(app.totalSizeBytes))
                    .font(.caption.monospacedDigit().weight(.semibold))
                if !app.relatedFiles.isEmpty {
                    Text("+\(app.relatedFiles.count) na Library")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isSelected ? Color.accentColor.opacity(0.18) : Color.clear,
            in: RoundedRectangle(cornerRadius: 12)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectInstalledApp(app)
        }
    }

    private func appDetailPanel(_ app: InstalledApp) -> some View {
        let icon = NSWorkspace.shared.icon(forFile: app.bundleURL.path)
        let selectedRelated = app.relatedFiles.filter { viewModel.selectedRelatedFileIDs.contains($0.id) }
        let totalToRemove = app.appSizeBytes + selectedRelated.reduce(0) { $0 + $1.sizeBytes }

        return VStack(spacing: 0) {
            // App header
            HStack(spacing: 14) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(app.name)
                            .font(.title2.bold())
                        Text(app.source.label)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                        if app.isRunning {
                            Text("Em execução")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(.orange.opacity(0.15), in: Capsule())
                        }
                    }

                    Text("\(app.bundleIdentifier) · versão \(app.version)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)

                    Text(app.bundleURL.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                Button {
                    viewModel.revealInFinder(app.bundleURL)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.glass)
                .help("Revelar aplicativo no Finder")
            }
            .padding(18)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Main .app bundle entry
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.square.fill")
                            .foregroundStyle(.tint)
                        Image(systemName: "app.fill")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.bundleURL.lastPathComponent)
                                .font(.subheadline.weight(.semibold))
                            Text("Aplicativo principal")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(DiskFormatting.bytes(app.appSizeBytes))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

                    Text("Arquivos espalhados na ~/Library (\(app.relatedFiles.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .padding(.top, 6)

                    if app.relatedFiles.isEmpty {
                        Text("Nenhum arquivo auxiliar encontrado na ~/Library para este aplicativo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(app.relatedFiles) { file in
                            let checked = viewModel.selectedRelatedFileIDs.contains(file.id)
                            HStack(spacing: 10) {
                                Button {
                                    viewModel.toggleRelatedFile(file)
                                } label: {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(file.displayName)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text(file.locationLabel)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    Text(file.url.path)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                Button {
                                    viewModel.revealInFinder(file.url)
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)

                                Text(DiskFormatting.bytes(file.sizeBytes))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .frame(minWidth: 70, alignment: .trailing)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.toggleRelatedFile(file)
                            }
                        }
                    }
                }
                .padding(18)
            }

            Divider()

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total a mover para a Lixeira")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(DiskFormatting.bytes(totalToRemove)) · \(1 + selectedRelated.count) item(ns)")
                        .font(.headline.monospacedDigit())
                }

                Spacer()

                Button {
                    Task { await viewModel.uninstallSelectedApp() }
                } label: {
                    if viewModel.isUninstallingApp {
                        ProgressView().controlSize(.small).padding(.horizontal, 12)
                    } else {
                        Label(
                            app.isRunning ? "Encerrar e Desinstalar" : "Desinstalar para a Lixeira",
                            systemImage: "trash"
                        )
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(viewModel.isUninstallingApp)
            }
            .padding(16)
        }
    }

    // MARK: - Tab 2: App Leftovers (Orphans)

    @ViewBuilder
    private var leftoversContent: some View {
        VStack(spacing: 0) {
            if viewModel.isScanningLeftovers {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Procurando restos de aplicativos já apagados…")
                        .font(.headline)
                    Text("Comparando ~/Library com todos os apps instalados e ignorando componentes Apple/sistema.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredLeftovers.isEmpty {
                ContentUnavailableView(
                    "Nenhum resto de aplicativo encontrado",
                    systemImage: "checkmark.seal",
                    description: Text("Sua pasta ~/Library não tem resíduos órfãos detectados.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(viewModel.filteredLeftovers) { item in
                            leftoverRow(item)
                        }
                    }
                    .padding(20)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !viewModel.leftoverItems.isEmpty {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(viewModel.selectedLeftoverItems.count) resíduo(s) selecionados")
                            .font(.subheadline.weight(.semibold))
                        Text("Apenas itens de alta confiança vêm pré-selecionados. Tudo vai para a Lixeira.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(DiskFormatting.bytes(viewModel.selectedLeftoverBytes))
                        .font(.title3.bold().monospacedDigit())

                    Button {
                        Task { await viewModel.trashSelectedLeftovers() }
                    } label: {
                        if viewModel.isCleaningLeftovers {
                            ProgressView().controlSize(.small).padding(.horizontal, 10)
                        } else {
                            Label("Mover para a Lixeira", systemImage: "trash")
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(viewModel.selectedLeftoverItems.isEmpty || viewModel.isCleaningLeftovers)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }

    private func leftoverRow(_ item: LeftoverItem) -> some View {
        let isSelected = viewModel.selectedLeftoverIDs.contains(item.id)

        return HStack(spacing: 12) {
            Button {
                viewModel.toggleLeftoverItem(item)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            Image(systemName: "puzzlepiece.extension.fill")
                .foregroundStyle(item.confidence == .high ? .purple : .orange)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)

                    Text(item.locationLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())

                    Text(item.confidence.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(item.confidence == .high ? .green : .orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            (item.confidence == .high ? Color.green : Color.orange).opacity(0.14),
                            in: Capsule()
                        )
                }

                Text(item.url.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Button {
                viewModel.revealInFinder(item.url)
            } label: {
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Revelar no Finder")

            Text(DiskFormatting.bytes(item.sizeBytes))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.toggleLeftoverItem(item)
        }
    }
}
