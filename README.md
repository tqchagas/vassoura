# Vassoura

Um limpador de Mac **100% nativo em SwiftUI (macOS 26 Tahoe / Liquid Glass)** com motor APFS de baixo nível em C (`getattrlistbulk`), feito para encontrar o lixo do sistema, visualizar o uso do disco em anéis interativos, desinstalar apps sem deixar restos, atualizar seus aplicativos e monitorar o Mac direto da barra de menus.

- **100% local no seu Mac** — sem conta, sem login, sem servidores próprios e sem telemetria.
- **Lixeira primeiro sempre** — toda remoção passa pela Lixeira do macOS antes de qualquer exclusão definitiva.
- **Guarda de Segurança imutável** — recusa estruturalmente tocar em Pastas do Sistema, Documentos, Chaves (Keychains), Bibliotecas de Fotos (`.photoslibrary`) e iCloud Drive.

---

## Funcionalidades

| # | Módulo | O que faz |
|---|---|---|
| **01** | **Varredura Inteligente** | Analisa lixo do sistema, restos de apps e disco livre atual vs. projetado em paralelo (~2 segundos) numa tela só. |
| **02** | **Lixo do Sistema** | Caches de apps, logs e diagnósticos, `DerivedData` do Xcode (e extras opcionais) e caches de **npm**, **pnpm**, **bun**, **Gradle** e **Cargo** (preservando `~/.cargo/bin` e `gradle.properties`). |
| **03** | **Space Lens** | Mapeia o disco em anéis concêntricos interativos (sunburst acelerado por Metal) usando `getattrlistbulk` em C + arena compacta de memória + deduplicação de hardlinks por inode. |
| **04** | **Grandes e Antigos** | Encontra arquivos enormes e esquecidos com filtros instantâneos por tamanho (`≥ 50 MB` a `≥ 1 GB`), categoria e idade (`+30d`, `+90d`, `+6m`, `+1 ano`) + pré-visualização nativa com **Quick Look**. |
| **05** | **Desinstalador & Restos** | Remove o `.app` junto com tudo que ele espalhou na `~/Library` (sem afetar *Group Containers* compartilhados) e detecta resíduos órfãos deixados por apps já apagados. |
| **06** | **Atualizador de Apps** | Unifica **Sparkle** (incluindo feeds no GitHub, com verificação de `CFBundleIdentifier`, `codesign`, `TeamIdentifier` e rollback automático), **App Store** (`mas` CLI com fallback para a App Store) e **Homebrew Cask**, com botão **Atualizar Tudo**. |
| **07** | **Agente na Barra de Menus** | Monitor nativo via syscalls Mach/sysctl/getifaddrs/IOKit: **CPU** (sparkline + top processos), **Memória** (pressão + uso), **Disco**, **Rede** (↓/↑ ao vivo) e **Bateria** (carga, saúde, ciclos e watts). |
| **08** | **Lixeira & Guarda de Segurança** | Validação canônica com resolução de symlinks contra escapes/path traversal + histórico local do que foi enviado para a Lixeira. |

---

## Instalação rápida

### Requisitos
- **macOS 26.0+** (Tahoe)
- Para compilar do código-fonte: **Xcode / Swift 6.2+**

### Opção 1 — Instalador `.dmg` (GitHub Releases)
1. Baixe o `Vassoura.dmg` na página de [Releases](https://github.com/tqchagas/vassoura/releases/latest).
2. Abra o `.dmg` e arraste **Vassoura.app** para a pasta **Applications**.
3. Como o app é distribuído diretamente fora da Mac App Store (sem assinatura paga da Apple Developer Program), na primeira abertura clique com o botão direito → **Abrir** (ou libere em *Ajustes do Sistema → Privacidade e Segurança*).
4. *(Opcional, recomendado)* Conceda **Acesso Total ao Disco** em *Ajustes do Sistema → Privacidade e Segurança → Acesso Total ao Disco* para enxergar todas as pastas protegidas da `~/Library`.

### Opção 2 — Compilar e gerar `.app` e `.dmg` localmente em 1 comando
```bash
git clone https://github.com/tqchagas/vassoura.git
cd vassoura
./Packaging/build-dmg.sh
open dist/Vassoura.dmg
```

Ou rodar direto em desenvolvimento:
```bash
swift run VassouraApp
```

---

## Arquitetura

```text
Sources/
├── CSystemScanner/     # C11: getattrlistbulk (APFS) e métricas nativas (Mach, sysctl, IOKit, getifaddrs)
├── VassouraCore/     # Domínio puro em Swift 6 (Sendable, zero SwiftUI, 100% testável)
│   ├── Safety/         # SafetyGuard imutável, SafeTrashService, TrashSessionLog, PermissionService
│   ├── Scanning/       # DiskTreeArena, FastDiskScanner, VolumeCapacityService, SmartScanService
│   ├── SystemJunk/     # Catálogo e scanner paralelo de caches e dev tools
│   ├── SpaceLens/      # SunburstLayoutEngine (geometria polar + hit-testing)
│   ├── LargeOld/       # Filtros instantâneos sobre a arena em memória
│   ├── Uninstaller/    # AppDiscovery, LibraryFootprintMapper, AppUninstaller, LeftoverDetector
│   ├── Updater/        # Sparkle (+ GitHub), App Store (mas), Homebrew Cask e Coordinator
│   └── Monitor/        # SystemMetricsCollector nativo
└── VassouraApp/      # Interface SwiftUI macOS 26 Liquid Glass + MenuBarExtra + Settings
```

---

## Privacidade & Segurança

- **Nenhuma telemetria ou conta:** nenhuma chamada de rede acontece fora da ação explícita do usuário no módulo **Atualizador de Apps** (que consulta diretamente os feeds Sparkle / Homebrew / App Store configurados no próprio Mac).
- **Sem daemon root:** o app não instala helpers privilegiados. Quando um `.app` em `/Applications` exige autenticação para mover à Lixeira, utiliza o fluxo nativo do Finder (`NSWorkspace.shared.recycle`).
- **Bloqueio absoluto (sem override na interface):**
  - Pastas do sistema (`/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/private/etc`, `/Library/System*`, `/Library/Apple`)
  - Documentos (`~/Documents`)
  - Chaves (`~/Library/Keychains`, `/Library/Keychains`)
  - Bibliotecas de Fotos (`*.photoslibrary`)
  - iCloud Drive e provedores em nuvem (`~/Library/Mobile Documents`, `~/Library/CloudStorage`)
  - Conteúdo interno de qualquer bundle `.app`

---

## Testes

```bash
swift test
```

A suíte inclui testes unitários e adversariais (incluindo tentativas de escape por symlink e path traversal contra a Guarda de Segurança, deduplicação de hardlinks em APFS, loops de symlink, proteção de Group Containers compartilhados, parsers Sparkle 1/2, Homebrew JSON e `mas`, além de leitura ao vivo dos sensores do kernel).
