import AppKit
import CleanMyMacCore
import SwiftUI

struct LargeOldView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.largeOldBanner {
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

            if viewModel.hasLargeOldSourceArena {
                filterHeaderBar
                    .padding([.horizontal, .top], 16)
            }

            contentArea
        }
        .safeAreaInset(edge: .bottom) {
            if viewModel.hasLargeOldSourceArena {
                bottomBar
            }
        }
        .navigationTitle("Grandes e Antigos")
        .searchable(text: $viewModel.largeOldFilter.searchQuery, prompt: "Buscar arquivos grandes ou antigos…")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.hasLargeOldSourceArena {
                    Button("Limpar Seleção") {
                        viewModel.selectedLargeOldIDs.removeAll()
                    }
                    .disabled(viewModel.selectedLargeOldIDs.isEmpty)
                }

                if viewModel.isScanningLargeOld {
                    Button("Cancelar", role: .destructive) {
                        viewModel.cancelLargeOldScan()
                    }
                } else {
                    Button {
                        viewModel.scanLargeOldFiles()
                    } label: {
                        Label("Varrer Pasta Pessoal", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .onChange(of: viewModel.largeOldFilter) { _, _ in
            viewModel.recomputeLargeOldItems()
        }
        .onAppear {
            viewModel.syncLargeOldFromSpaceLensIfAvailable()
        }
    }

    private var filterHeaderBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Tamanho", selection: Binding(
                    get: { LargeOldSizePreset(rawValue: viewModel.largeOldFilter.minSizeBytes) ?? .mb50 },
                    set: { viewModel.largeOldFilter.minSizeBytes = $0.rawValue }
                )) {
                    ForEach(LargeOldSizePreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Picker("Idade", selection: $viewModel.largeOldFilter.age) {
                    ForEach(LargeOldAgePreset.allCases) { age in
                        Text(age.title).tag(age)
                    }
                }
                .frame(width: 150)

                Picker("Ordenar", selection: $viewModel.largeOldFilter.sortOrder) {
                    ForEach(LargeOldSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .frame(width: 150)

                Spacer()

                Text("\(viewModel.largeOldItems.count) arquivos")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LargeOldCategory.allCases) { cat in
                        let active = viewModel.largeOldFilter.category == cat
                        Button {
                            viewModel.largeOldFilter.category = cat
                        } label: {
                            Label(cat.title, systemImage: cat.symbolName)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    active ? AnyShapeStyle(Color.accentColor.opacity(0.22)) : AnyShapeStyle(.quaternary.opacity(0.6)),
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? Color.accentColor : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private var contentArea: some View {
        if viewModel.isScanningLargeOld {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("Procurando arquivos grandes e esquecidos…")
                    .font(.headline)
                if let progress = viewModel.largeOldProgress {
                    Text("\(progress.itemsScanned.formatted()) itens analisados · \(DiskFormatting.bytes(progress.bytesScanned))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !viewModel.hasLargeOldSourceArena {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(.orange.opacity(0.12))
                        .frame(width: 106, height: 106)
                    Image(systemName: "doc.badge.clock.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.orange)
                        .symbolRenderingMode(.hierarchical)
                }
                .glassEffect(.regular, in: .circle)

                Text("Grandes e Antigos")
                    .font(.title.bold())
                Text("Encontre vídeos enormes, DMGs antigos, backups compactados e pacotes esquecidos com filtros instantâneos por tipo e idade.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)

                Button {
                    viewModel.scanLargeOldFiles()
                } label: {
                    Label("Procurar na Pasta Pessoal", systemImage: "magnifyingglass")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)
        } else if viewModel.largeOldItems.isEmpty {
            ContentUnavailableView(
                "Nenhum arquivo corresponde aos filtros",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("Tente reduzir o tamanho mínimo ou mudar a categoria/idade selecionada.")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(viewModel.largeOldItems) { item in
                        largeOldRow(item)
                    }
                }
                .padding(16)
            }
        }
    }

    private func largeOldRow(_ item: LargeOldFileItem) -> some View {
        let isSelected = viewModel.selectedLargeOldIDs.contains(item.id)
        let nsIcon = NSWorkspace.shared.icon(forFile: item.url.path)

        return HStack(spacing: 12) {
            Button {
                viewModel.toggleLargeOldItem(item)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            Image(nsImage: nsIcon)
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.category.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }

                Text(item.url.deletingLastPathComponent().path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            Text(DiskFormatting.relativeDate(item.lastRelevantDate))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 85, alignment: .trailing)

            Button {
                QuickLookPreviewController.shared.preview(item.url)
            } label: {
                Image(systemName: "eye")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Pré-visualizar (Quick Look)")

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
                .frame(minWidth: 82, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.toggleLargeOldItem(item)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(viewModel.selectedLargeOldItems.count) selecionado(s)")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                    Text("Documentos, Fotos, Chaves e iCloud Drive excluídos pela Guarda de Segurança.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(DiskFormatting.bytes(viewModel.selectedLargeOldBytes))
                .font(.title3.bold().monospacedDigit())

            Button {
                Task { await viewModel.trashSelectedLargeOld() }
            } label: {
                if viewModel.isCleaningLargeOld {
                    ProgressView().controlSize(.small).padding(.horizontal, 10)
                } else {
                    Label("Mover para a Lixeira", systemImage: "trash")
                }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(viewModel.selectedLargeOldItems.isEmpty || viewModel.isCleaningLargeOld)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}
