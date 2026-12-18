import CleanMyMacCore
import SwiftUI

struct SafetyGuardPopoverView: View {
    let trashHistory: [TrashLogEntry]
    let onRevealInFinder: (URL) -> Void
    let onOpenTrash: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Guarda de Segurança Ativa")
                        .font(.headline)
                    Text("Toda limpeza vai para a Lixeira antes. Pastas críticas nunca são tocadas.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Bloqueio imutável")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                ForEach(SafetyGuard.immutableProtectedZones) { zone in
                    HStack(spacing: 10) {
                        Image(systemName: zone.symbolName)
                            .foregroundStyle(.green)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(zone.title)
                                .font(.subheadline.weight(.medium))
                            Text(zone.pathDisplay)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Enviados à Lixeira recentemente")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Spacer()
                    Button("Abrir Lixeira", action: onOpenTrash)
                        .buttonStyle(.link)
                        .font(.caption)
                }

                if trashHistory.isEmpty {
                    Text("Nenhum item movido para a Lixeira ainda.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(trashHistory.prefix(8)) { entry in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.displayName)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text("\(entry.sourceFeature) · \(DiskFormatting.relativeDate(entry.timestamp))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(DiskFormatting.bytes(entry.byteSize))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button {
                                        onRevealInFinder(URL(fileURLWithPath: entry.trashPath))
                                    } label: {
                                        Image(systemName: "magnifyingglass")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Revelar na Lixeira")
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
        .padding(16)
        .frame(width: 360)
    }
}
