# CleanMyMac

Limpador de Mac nativo em **SwiftUI (macOS 26 Tahoe / Liquid Glass)** que encontra o lixo do sistema, mapeia o que ocupa o disco em anéis interativos, desinstala apps sem deixar restos, atualiza seus aplicativos e monitora o Mac pela barra de menus.

- **100% local no seu Mac** — sem conta, sem login e sem telemetria.
- **Lixeira primeiro sempre** — toda limpeza usa a Lixeira do macOS antes de qualquer remoção definitiva.
- **Guarda de Segurança imutável** — recusa tocar em Pastas do Sistema, Documentos, Chaves (Keychains), Fotos (`.photoslibrary`) e iCloud Drive.

---

## O que ele faz

1. **Varredura Inteligente (~2s):** lixo do sistema, restos de apps e disco livre atual vs. projetado numa única tela.
2. **Lixo do Sistema:** caches de apps, logs, `DerivedData` do Xcode e caches do `npm`, `pnpm`, `bun`, `Gradle` e `Cargo` (preservando `~/.cargo/bin` e `gradle.properties`).
3. **Space Lens:** mapeia o disco em anéis concêntricos (sunburst acelerado por Metal) usando `getattrlistbulk` em C para alta performance em milhões de itens.
4. **Grandes e Antigos:** encontra arquivos enormes e esquecidos com filtros instantâneos por tamanho, tipo e idade + pré-visualização nativa com Quick Look.
5. **Desinstalador & Restos de Apps:** remove o `.app` junto com tudo o que ele espalhou na `~/Library` (sem tocar em Group Containers compartilhados) e detecta resíduos órfãos de apps já apagados.
6. **Atualizador de Apps:** unifica **Sparkle** (com verificação de `CFBundleIdentifier`, assinatura de código, `TeamIdentifier` e rollback automático), **App Store** (`mas` CLI ou fallback direto na App Store) e **Homebrew Cask**, com botão **Atualizar Tudo**.
7. **Agente na Barra de Menus:** monitor nativo via syscalls Mach/sysctl/getifaddrs/IOKit mostrando CPU (com sparkline e top processos), Memória (com pressão), Disco, Rede (↓/↑) e Bateria (carga, saúde, ciclos e watts).
8. **Guarda de Segurança & Histórico da Lixeira:** bloqueio canônico com proteção contra symlinks e path traversal + histórico local do que foi movido para a Lixeira.

---

## Instalação mais fácil

### Opção 1: Baixar o `.dmg` (GitHub Releases)
1. Baixe `CleanMyMac.dmg` na página de **Releases**.
2. Abra o `.dmg` e arraste **CleanMyMac.app** para **Applications**.
3. Abra o CleanMyMac e, se quiser visibilidade total da `~/Library`, conceda **Acesso Total ao Disco** em **Ajustes do Sistema → Privacidade e Segurança → Acesso Total ao Disco**.

### Opção 2: Compilar e gerar o `.app` / `.dmg` localmente em 1 comando
Requisitos: macOS 26+ e Xcode / Swift 6.2+.

```bash
git clone <url-do-seu-repo-github>
cd clean-my-mac
./Packaging/build-dmg.sh
open dist/CleanMyMac.dmg
```

Ou rodar direto em modo desenvolvimento:
```bash
swift run CleanMyMacApp
```

---

## Testes

```bash
swift test
```
