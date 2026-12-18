import CleanMyMacCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @Bindable var monitor: MenuBarMonitorViewModel
    @State private var launchAtLogin = (SMAppService.mainApp.status == .enabled)
    @State private var loginStatusError: String?

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("Geral", systemImage: "gearshape")
                }

            permissionsTab
                .tabItem {
                    Label("Permissões", systemImage: "lock.open.display")
                }

            safetyTab
                .tabItem {
                    Label("Guarda de Segurança", systemImage: "checkmark.shield.fill")
                }
        }
        .frame(width: 540, height: 400)
    }

    private var generalTab: some View {
        Form {
            Section("Agente na Barra de Menus") {
                Toggle("Exibir percentual de CPU ao lado do ícone na barra de menus", isOn: $monitor.showCompactMetricInMenuBar)

                Toggle("Iniciar CleanMyMac no login do macOS", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            loginStatusError = nil
                        } catch {
                            loginStatusError = "Disponível quando aberto como bundle CleanMyMac.app (\(error.localizedDescription))."
                            launchAtLogin = (SMAppService.mainApp.status == .enabled)
                        }
                    }

                if let loginStatusError {
                    Text(loginStatusError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Privacidade e Execução Local") {
                LabeledContent("Conta ou Login", value: "Nenhum (100% local)")
                LabeledContent("Telemetria e Analytics", value: "Desativados permanentemente")
                LabeledContent("Modo de Exclusão", value: "Sempre Lixeira primeiro")
                LabeledContent("Versão", value: CleanMyMacCoreVersion.current)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var permissionsTab: some View {
        Form {
            Section("Acesso Total ao Disco (Full Disk Access)") {
                HStack {
                    Image(systemName: viewModel.permissionStatus == .granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(viewModel.permissionStatus == .granted ? .green : .orange)
                    Text(viewModel.permissionStatus == .granted ? "Concedido" : "Não concedido")
                        .fontWeight(.medium)
                    Spacer()
                    Button("Verificar Novamente", action: viewModel.refreshPermissions)
                    Button("Abrir Ajustes do Sistema", action: viewModel.openFullDiskAccessSettings)
                        .buttonStyle(.borderedProminent)
                }

                Text("Sem Acesso Total ao Disco, o CleanMyMac ainda limpa caches de desenvolvedor e a maioria dos caches de apps, mas o macOS restringe a leitura de pastas protegidas da Library.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var safetyTab: some View {
        Form {
            Section("Pastas Protegidas (Bloqueio Imutável)") {
                ForEach(SafetyGuard.immutableProtectedZones) { zone in
                    HStack {
                        Image(systemName: zone.symbolName)
                            .foregroundStyle(.green)
                            .frame(width: 20)
                        VStack(alignment: .leading) {
                            Text(zone.title).fontWeight(.medium)
                            Text(zone.pathDisplay)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}
