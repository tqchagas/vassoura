import CleanMyMacCore
import SwiftUI

struct SystemJunkView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let banner = viewModel.junkCleanBanner {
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

            contentBody
        }
        .safeAreaInset(edge: .bottom) {
            if viewModel.junkReport != nil {
                bottomActionBar
            }
        }
        .navigationTitle("Lixo do Sistema")
        .searchable(text: $viewModel.junkSearchQuery, prompt: "Filtrar caches, Xcode, npm, Cargo…")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if viewModel.junkReport != nil {
                    Button("Seguros", action: viewModel.selectDefaultSafeJunk)
                        .help("Selecionar apenas itens recomendados e de apps fechados")
                    Button("Limpar Seleção", action: viewModel.clearJunkSelection)
                }
                Button {
                    Task { await viewModel.scanSystemJunk() }
                } label: {
                    Label("Varrer", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isScanningJunk || viewModel.isCleaningJunk)
            }
        }
        .task {
            if viewModel.junkReport == nil && !viewModel.isScanningJunk {
                await viewModel.scanSystemJunk()
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if viewModel.isScanningJunk {
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("Mapeando caches de apps, logs, Xcode e ferramentas de dev…")
                    .font(.headline)
                Text("Verificando ~/Library/Caches, Logs, DerivedData, npm, pnpm, bun, Gradle e Cargo.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report = viewModel.junkReport {
            if report.categories.isEmpty {
                ContentUnavailableView(
                    "Nenhum lixo do sistema encontrado",
                    systemImage: "checkmark.circle",
                    description: Text("Seus caches de aplicativos e ferramentas de desenvolvimento estão limpos.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(viewModel.filteredJunkCategories) { category in
                            categoryCard(category)
                        }
                    }
                    .padding(20)
                }
            }
        } else {
            ContentUnavailableView {
                Label("Lixo do Sistema", systemImage: "trash.circle")
            } description: {
                Text("Analise caches de apps, logs, Xcode DerivedData, npm, pnpm, bun, Gradle e Cargo.")
            } actions: {
                Button("Analisar Agora") {
                    Task { await viewModel.scanSystemJunk() }
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    private func categoryCard(_ category: JunkCategoryResult) -> some View {
        let isExpanded = Binding<Bool>(
            get: { viewModel.expandedJunkCategories.contains(category.kind) },
            set: { open in
                if open {
                    viewModel.expandedJunkCategories.insert(category.kind)
                } else {
                    viewModel.expandedJunkCategories.remove(category.kind)
                }
            }
        )

        let selectedCount = category.items.filter { viewModel.selectedJunkIDs.contains($0.id) }.count
        let allSelected = selectedCount == category.items.count && !category.items.isEmpty

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    viewModel.toggleJunkCategory(category)
                } label: {
                    Image(systemName: allSelected ? "checkmark.square.fill" : (selectedCount > 0 ? "minus.square.fill" : "square"))
                        .font(.title3)
                        .foregroundStyle(selectedCount > 0 ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)

                Image(systemName: category.kind.symbolName)
                    .font(.title3)
                    .foregroundStyle(.blue)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.kind.title)
                        .font(.headline)
                    Text(category.kind.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Text("\(category.items.count) item(ns)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(DiskFormatting.bytes(category.totalBytes))
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 80, alignment: .trailing)

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        isExpanded.wrappedValue.toggle()
                    }
                } label: {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(14)

            if isExpanded.wrappedValue {
                Divider()
                    .padding(.horizontal, 14)

                VStack(spacing: 0) {
                    ForEach(category.items) { item in
                        junkItemRow(item)
                        if item.id != category.items.last?.id {
                            Divider()
                                .padding(.leading, 48)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func junkItemRow(_ item: JunkItem) -> some View {
        let isSelected = viewModel.selectedJunkIDs.contains(item.id)

        return HStack(spacing: 12) {
            Button {
                viewModel.toggleJunkItem(item)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)

                    if item.isRunningApp {
                        Text("Em execução")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.orange.opacity(0.15), in: Capsule())
                    }
                }

                if let note = item.warningNote {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(item.url.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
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
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.primary)
                .frame(minWidth: 78, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.toggleJunkItem(item)
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(viewModel.selectedJunkItems.count) item(ns) selecionados")
                    .font(.subheadline.weight(.semibold))
                Text("Todos os itens serão movidos para a Lixeira após validação da Guarda de Segurança.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(DiskFormatting.bytes(viewModel.selectedJunkBytes))
                .font(.title3.bold().monospacedDigit())

            Button {
                Task { await viewModel.cleanSelectedJunk() }
            } label: {
                if viewModel.isCleaningJunk {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.horizontal, 12)
                } else {
                    Label("Mover para a Lixeira", systemImage: "trash")
                        .padding(.horizontal, 6)
                }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(viewModel.selectedJunkItems.isEmpty || viewModel.isCleaningJunk || viewModel.isScanningJunk)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}
