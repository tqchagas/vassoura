import CleanMyMacCore
import SwiftUI

struct SpaceLensView: View {
    @Bindable var viewModel: AppViewModel
    @State private var hoveredArc: SunburstArc?

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.permissionStatus == .denied {
                PermissionBannerView(
                    onOpenSettings: viewModel.openFullDiskAccessSettings,
                    onRefresh: viewModel.refreshPermissions
                )
                .padding([.horizontal, .top], 20)
            }

            if let banner = viewModel.spaceLensBanner {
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

            contentArea
        }
        .navigationTitle("Space Lens")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("Escopo", selection: $viewModel.spaceLensScope) {
                    ForEach(SpaceLensScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
                .disabled(viewModel.isScanningSpaceLens)

                if viewModel.isScanningSpaceLens {
                    Button("Cancelar", role: .destructive) {
                        viewModel.cancelSpaceLensScan()
                    }
                } else {
                    Button {
                        viewModel.startSpaceLensScan()
                    } label: {
                        Label("Mapear Disco", systemImage: "circle.hexagongrid")
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        if viewModel.isScanningSpaceLens {
            scanningStateView
        } else if let result = viewModel.spaceLensResult, let layout = viewModel.spaceLensLayout {
            VStack(spacing: 14) {
                breadcrumbHeader(result: result)

                HStack(spacing: 18) {
                    // Left: Concentric Rings Sunburst
                    VStack(spacing: 12) {
                        SunburstCanvasView(
                            layout: layout,
                            engine: viewModel.sunburstEngine,
                            canGoUp: viewModel.spaceLensFocusedNodeIndex > 0,
                            hoveredArc: $hoveredArc,
                            onSelectArc: { arc in
                                if !arc.isAggregatedOther && arc.isDirectory {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        viewModel.focusSpaceLensNode(arc.nodeIndex)
                                    }
                                    hoveredArc = nil
                                }
                            },
                            onGoUp: {
                                withAnimation(.snappy(duration: 0.22)) {
                                    viewModel.goUpSpaceLens()
                                }
                                hoveredArc = nil
                            }
                        )
                        .padding(12)

                        HStack(spacing: 16) {
                            Label("\(result.totalItems.formatted()) itens", systemImage: "doc.on.doc")
                            Label(DiskFormatting.duration(result.durationSeconds), systemImage: "stopwatch")
                            if result.inaccessibleCount > 0 {
                                Label("\(result.inaccessibleCount) sem permissão", systemImage: "lock")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))

                    // Right: Synchronized Children Inspector
                    childrenInspector(arena: result.arena, focusedSize: layout.focusedSizeBytes)
                        .frame(width: 360)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
            }
            .padding(20)
        } else {
            emptyStateView
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(.teal.opacity(0.12))
                    .frame(width: 110, height: 110)
                Image(systemName: "circle.hexagongrid.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(.teal)
                    .symbolRenderingMode(.hierarchical)
            }
            .glassEffect(.regular, in: .circle)

            VStack(spacing: 6) {
                Text("Space Lens")
                    .font(.title.bold())
                Text("Mapeia seu disco em anéis interativos usando varredura APFS ultrarrápida para descobrir exatamente o que ocupa espaço.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            Button {
                viewModel.startSpaceLensScan()
            } label: {
                Label("Iniciar Mapeamento (\(viewModel.spaceLensScope.title))", systemImage: "play.fill")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var scanningStateView: some View {
        VStack(spacing: 18) {
            ProgressView()
                .controlSize(.large)

            Text("Mapeando \(viewModel.spaceLensScope.title)…")
                .font(.title2.bold())

            if let progress = viewModel.spaceLensProgress {
                HStack(spacing: 24) {
                    VStack(spacing: 2) {
                        Text(progress.itemsScanned.formatted())
                            .font(.title3.bold().monospacedDigit())
                        Text("itens varridos")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 2) {
                        Text(DiskFormatting.bytes(progress.bytesScanned))
                            .font(.title3.bold().monospacedDigit())
                        Text("tamanho acumulado")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))

                Text(progress.currentPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 520)
            }

            Button("Cancelar Varredura", role: .destructive) {
                viewModel.cancelSpaceLensScan()
            }
            .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func breadcrumbHeader(result: DiskScanResult) -> some View {
        let trail = viewModel.sunburstEngine.breadcrumbs(
            for: viewModel.spaceLensFocusedNodeIndex,
            in: result.arena
        )
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(trail.enumerated()), id: \.element) { offset, nodeIdx in
                    if offset > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            viewModel.focusSpaceLensNode(nodeIdx)
                        }
                    } label: {
                        Text(result.arena.name(for: nodeIdx))
                            .font(.subheadline.weight(nodeIdx == viewModel.spaceLensFocusedNodeIndex ? .semibold : .regular))
                            .foregroundStyle(nodeIdx == viewModel.spaceLensFocusedNodeIndex ? .primary : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                nodeIdx == viewModel.spaceLensFocusedNodeIndex
                                    ? AnyShapeStyle(.quaternary)
                                    : AnyShapeStyle(.clear),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    private func childrenInspector(arena: DiskTreeArena, focusedSize: UInt64) -> some View {
        let children = arena.children(of: viewModel.spaceLensFocusedNodeIndex)
            .filter { arena.nodes[Int($0)].allocatedSize > 0 }
            .sorted { arena.nodes[Int($0)].allocatedSize > arena.nodes[Int($1)].allocatedSize }

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Maiores itens aqui")
                    .font(.headline)
                Spacer()
                Text("\(children.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(14)

            Divider()

            if children.isEmpty {
                ContentUnavailableView(
                    "Pasta vazia",
                    systemImage: "folder",
                    description: Text("Nenhum arquivo alocado neste diretório.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(children.prefix(150), id: \.self) { childIdx in
                            inspectorRow(childIdx: childIdx, arena: arena, parentSize: max(1, focusedSize))
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func inspectorRow(childIdx: Int32, arena: DiskTreeArena, parentSize: UInt64) -> some View {
        let node = arena.nodes[Int(childIdx)]
        let name = arena.name(for: childIdx)
        let url = arena.url(for: childIdx)
        let ratio = min(1.0, Double(node.allocatedSize) / Double(parentSize))
        let isHovered = hoveredArc?.nodeIndex == childIdx
        let canTrash = !node.isProtected && viewModel.safetyGuard.validate(url, intent: .spaceLens).isAllowed

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: node.isDirectory ? (node.isPackageBundle ? "shippingbox.fill" : "folder.fill") : "doc.fill")
                    .foregroundStyle(node.isProtected ? .green : (node.isDirectory ? .blue : .secondary))
                    .frame(width: 16)

                Text(name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if node.isProtected {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .help("Protegido pela Guarda de Segurança")
                }

                Spacer(minLength: 4)

                Text(DiskFormatting.bytes(node.allocatedSize))
                    .font(.caption.monospacedDigit().weight(.semibold))

                Button {
                    viewModel.revealInFinder(url)
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Revelar no Finder")

                Button {
                    Task { await viewModel.trashSpaceLensNode(childIdx) }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(canTrash ? .red : .secondary.opacity(0.35))
                }
                .buttonStyle(.plain)
                .disabled(!canTrash)
                .help(canTrash ? "Mover para a Lixeira" : "Bloqueado pela Guarda de Segurança")
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(node.isProtected ? Color.green.opacity(0.6) : Color.accentColor.opacity(0.75))
                        .frame(width: max(3, geo.size.width * ratio))
                }
            }
            .frame(height: 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isHovered ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture {
            if node.isDirectory && !node.isPackageBundle {
                withAnimation(.snappy(duration: 0.2)) {
                    viewModel.focusSpaceLensNode(childIdx)
                }
            }
        }
    }
}
