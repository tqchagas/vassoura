import CleanMyMacCore
import SwiftUI

struct PermissionBannerView: View {
    let onOpenSettings: () -> Void
    let onRefresh: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.raised.shield.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .symbolRenderingMode(.hierarchical)

            VStack(alignment: .leading, spacing: 2) {
                Text("Acesso Total ao Disco recomendado")
                    .font(.headline)
                Text("Conceda acesso nas Configurações do Sistema para enxergar todos os caches de apps e pastas protegidas da Library.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button("Verificar", action: onRefresh)
                .buttonStyle(.glass)

            Button("Abrir Ajustes", action: onOpenSettings)
                .buttonStyle(.glassProminent)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}
