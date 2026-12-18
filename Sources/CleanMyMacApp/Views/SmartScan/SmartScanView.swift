import CleanMyMacCore
import SwiftUI

struct SmartScanView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if viewModel.permissionStatus == .denied {
                    PermissionBannerView(
                        onOpenSettings: viewModel.openFullDiskAccessSettings,
                        onRefresh: viewModel.refreshPermissions
                    )
                }

                if let banner = viewModel.smartCleanBanner {
                    cleanFeedbackBanner(banner)
                }

                heroSection

                summaryCardsGrid
            }
            .padding(28)
            .frame(maxWidth: 960)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Varredura Inteligente")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await viewModel.runSmartScan() }
                } label: {
                    Label("Varrer", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isScanningSmart || viewModel.isCleaningSmart)
            }
        }
    }

    // MARK: - Hero Stage

    private var heroSection: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(.tint.opacity(0.12))
                    .frame(width: 112, height: 112)

                if viewModel.isScanningSmart || viewModel.isCleaningSmart {
                    ProgressView()
                        .controlSize(.large)
                } else {
                    Image(systemName: heroSymbol)
                        .font(.system(size: 46, weight: .medium))
                        .foregroundStyle(heroColor)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .glassEffect(.regular, in: .circle)

            VStack(spacing: 6) {
                if viewModel.isScanningSmart {
                    Text("Analisando seu Mac…")
                        .font(.title.bold())
                    Text("Verificando caches do sistema, ferramentas de dev, restos de apps e espaço em disco.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if viewModel.isCleaningSmart {
                    Text("Movendo itens para a Lixeira…")
                        .font(.title.bold())
                    Text("Validando cada arquivo com a Guarda de Segurança antes de reciclar.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if let summary = viewModel.smartScanSummary {
                    if summary.totalReclaimableBytes > 0 {
                        Text(DiskFormatting.bytes(summary.totalReclaimableBytes))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("prontos para limpar com segurança · varredura em \(DiskFormatting.duration(summary.scanDurationSeconds))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Seu Mac está limpo")
                            .font(.title.bold())
                        Text("Nenhum lixo seguro pendente · varredura em \(DiskFormatting.duration(summary.scanDurationSeconds))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Varredura Inteligente")
                        .font(.title.bold())
                    Text("Encontra lixo do sistema, restos de apps e calcula espaço livre em cerca de 2 segundos.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                if let summary = viewModel.smartScanSummary, summary.totalReclaimableBytes > 0 {
                    Button {
                        Task { await viewModel.cleanSmartScan() }
                    } label: {
                        Label("Limpar para a Lixeira (\(DiskFormatting.bytes(summary.totalReclaimableBytes)))", systemImage: "trash")
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(viewModel.isScanningSmart || viewModel.isCleaningSmart)

                    Button("Varrer Novamente") {
                        Task { await viewModel.runSmartScan() }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .disabled(viewModel.isScanningSmart || viewModel.isCleaningSmart)
                } else {
                    Button {
                        Task { await viewModel.runSmartScan() }
                    } label: {
                        Label(
                            viewModel.smartScanSummary == nil ? "Iniciar Varredura" : "Varrer Novamente",
                            systemImage: "sparkles"
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(viewModel.isScanningSmart || viewModel.isCleaningSmart)
                }
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    // MARK: - Three Metric Cards

    private var summaryCardsGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16)
        ]

        return LazyVGrid(columns: columns, spacing: 16) {
            systemJunkCard
            leftoversCard
            diskCapacityCard
        }
    }

    private var systemJunkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "trash.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                Spacer()
                if let summary = viewModel.smartScanSummary {
                    Text("\(summary.junkReport.categories.count) grupos")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Lixo do Sistema")
                .font(.headline)

            if let summary = viewModel.smartScanSummary {
                Text(DiskFormatting.bytes(summary.junkReport.defaultSelectedBytes))
                    .font(.title2.bold())
                    .monospacedDigit()
                Text("Caches, logs, Xcode, npm, pnpm, bun, Gradle e Cargo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Text("—")
                    .font(.title2.bold())
                    .foregroundStyle(.tertiary)
                Text("Execute a varredura para medir caches e logs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button("Revisar Detalhes") {
                viewModel.selectedDestination = .systemJunk
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 185, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var leftoversCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.title2)
                    .foregroundStyle(.purple)
                Spacer()
                if let summary = viewModel.smartScanSummary {
                    Text("\(summary.highConfidenceLeftovers.count) itens")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Restos de Apps")
                .font(.headline)

            if let summary = viewModel.smartScanSummary {
                Text(DiskFormatting.bytes(summary.leftoversBytes))
                    .font(.title2.bold())
                    .monospacedDigit()
                Text(
                    summary.highConfidenceLeftovers.isEmpty
                        ? "Nenhum resíduo órfão de alta confiança encontrado."
                        : "Arquivos deixados por apps já removidos na ~/Library."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            } else {
                Text("—")
                    .font(.title2.bold())
                    .foregroundStyle(.tertiary)
                Text("Detecta restos seguros deixados por apps apagados.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("Sempre via Lixeira")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 185, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var diskCapacityCard: some View {
        let cap = viewModel.volumeCapacity
        let projected = viewModel.smartScanSummary?.projectedFreeBytes ?? cap.importantAvailableBytes

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "internaldrive.fill")
                    .font(.title2)
                    .foregroundStyle(.teal)
                Spacer()
                Text(DiskFormatting.bytes(cap.totalBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text("Disco Livre")
                .font(.headline)

            Text(DiskFormatting.bytes(cap.importantAvailableBytes))
                .font(.title2.bold())
                .monospacedDigit()

            if let summary = viewModel.smartScanSummary, summary.totalReclaimableBytes > 0 {
                Text("Após limpeza: \(DiskFormatting.bytes(projected))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .monospacedDigit()
            } else {
                Text("Usado: \(DiskFormatting.bytes(cap.usedBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 4)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                    Capsule()
                        .fill(cap.usedFraction > 0.85 ? Color.orange : Color.teal)
                        .frame(width: max(6, geo.size.width * cap.usedFraction))
                }
            }
            .frame(height: 8)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 185, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    // MARK: - Helpers

    private func cleanFeedbackBanner(_ banner: CleanBannerMessage) -> some View {
        HStack(spacing: 12) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(banner.isError ? .orange : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.headline)
                Text(banner.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !banner.isError {
                Button("Abrir Lixeira", action: viewModel.openTrashInFinder)
                    .buttonStyle(.glass)
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private var heroSymbol: String {
        guard let summary = viewModel.smartScanSummary else { return "sparkles" }
        return summary.totalReclaimableBytes > 0 ? "sparkles.rectangle.stack.fill" : "checkmark.seal.fill"
    }

    private var heroColor: Color {
        guard let summary = viewModel.smartScanSummary else { return .accentColor }
        return summary.totalReclaimableBytes > 0 ? .blue : .green
    }
}
