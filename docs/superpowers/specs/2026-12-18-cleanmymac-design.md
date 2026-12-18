# CleanMyMac — Design Specification

**Date:** 2026-12-18  
**Target Platform:** macOS 26+ (Tahoe), Apple Silicon & Universal (Swift 6.2+, SwiftUI)  
**Distribution:** Direct distribution (non-sandboxed, GitHub Releases `.app` / `.dmg`)  
**Default UI Language:** Portuguese (Brazil) via standard SwiftPM `pt-BR.lproj/Localizable.strings` (ready for localization without requiring Xcode catalog compilation)  
**Privacy & Safety Model:** 100% local execution, zero user accounts, zero telemetry, Trash-first deletion with an immutable Safety Guard.

---

## 1. Product Overview & Non-Negotiable Invariants

CleanMyMac is a native macOS 26 SwiftUI utility that finds system and developer junk, visualizes disk usage in interactive concentric rings, removes large/forgotten files, uninstalls apps cleanly with their Library footprint, detects orphaned leftovers from already-deleted apps, updates apps from Sparkle, App Store, and Homebrew, and provides a lightweight menu bar system monitor.

### Core Invariants
1. **Zero Accounts & Zero Telemetry:** No analytics SDKs, no crash reporters sending data externally, no backend servers, no login gates. The only network activity occurs on explicit user action inside the App Updater module (fetching Sparkle appcasts, GitHub release assets, Homebrew metadata, or App Store lookup/updates).
2. **Trash-First Only:** Every deletion across all 8 modules MUST route through `SafeTrashService` using `FileManager.default.trashItem(at:resultingItemURL:)` or `NSWorkspace.shared.recycle(_:completionHandler:)`. No module in the codebase may call `FileManager.removeItem` on user or system files (only internal temporary download/staging directories created inside `NSTemporaryDirectory()` for the Updater may be cleaned up internally).
3. **Immutable Safety Guard:** `SafetyGuard` is the mandatory gatekeeper invoked inside `SafeTrashService` before any trash operation. It resolves symlinks canonically and unconditionally refuses:
   - System/OS roots and SIP-protected locations (`/`, `/System`, `/usr`, `/bin`, `/sbin`, `/private/var/db`, `/private/etc`, `/Library/System*`, `/Library/Apple`, `/System/Applications`, `/Users`, `$HOME` itself, `/Applications` and `~/Applications` root directories — individual `.app` bundles inside `/Applications` or `~/Applications`, up to 2 levels deep for vendor subfolders, are allowed only with `.uninstallApp` or `.replaceUpdatingApp` intent).
   - Internal files inside any `.app` bundle (e.g., `Foo.app/Contents/...`) under general cleanup intents.
   - User Documents: `~/Documents` and anything inside it.
   - Keychains: `~/Library/Keychains` and `/Library/Keychains` and anything inside them.
   - Photos Libraries: `~/Pictures/Photos Library.photoslibrary` and any bundle/path containing a `.photoslibrary` component.
   - iCloud Drive & Cloud Storage: `~/Library/Mobile Documents` and `~/Library/CloudStorage` and anything inside them.
   - CleanMyMac itself (`Bundle.main.bundleURL`).
4. **Performance Targets:**
   - **Smart Scan (01):** ~2 seconds for system junk + app leftovers + disk capacity summary.
   - **Space Lens (03):** ~12 seconds for ~2.3M items using low-level `getattrlistbulk` APFS scanning and a compact flat node arena.

---

## 2. Architecture & Module Boundaries

The project is structured as a modular Swift Package (`Package.swift`) with a C low-level scanner/metrics bridge, a pure Swift domain core (`CleanMyMacCore`), and a thin SwiftUI macOS 26 application target (`CleanMyMacApp`), plus packaging scripts for building a distributable `.app` bundle and `.dmg`.

```text
clean-my-mac/
├── Package.swift
├── Sources/
│   ├── CSystemScanner/            # C bridge: getattrlistbulk, mach/sysctl/IOKit/getifaddrs
│   │   ├── include/
│   │   │   ├── apfs_scanner.h
│   │   │   └── system_metrics.h
│   │   ├── apfs_scanner.c
│   │   └── system_metrics.c
│   ├── CleanMyMacCore/            # Pure Swift 6 domain logic (no SwiftUI imports)
│   │   ├── Safety/
│   │   │   ├── SafetyGuard.swift
│   │   │   ├── SafeTrashService.swift
│   │   │   ├── TrashSessionLog.swift
│   │   │   └── PermissionService.swift
│   │   ├── Scanning/
│   │   │   ├── DiskTreeArena.swift
│   │   │   ├── FastDiskScanner.swift
│   │   │   ├── VolumeCapacityService.swift
│   │   │   └── SmartScanService.swift
│   │   ├── SystemJunk/
│   │   │   ├── JunkCategory.swift
│   │   │   ├── JunkCatalog.swift
│   │   │   └── SystemJunkScanner.swift
│   │   ├── LargeOld/
│   │   │   ├── LargeOldFilter.swift
│   │   │   └── LargeOldFileService.swift
│   │   ├── Uninstaller/
│   │   │   ├── InstalledApp.swift
│   │   │   ├── AppDiscoveryService.swift
│   │   │   ├── LibraryFootprintMapper.swift
│   │   │   ├── AppUninstallerService.swift
│   │   │   └── LeftoverDetectorService.swift
│   │   ├── Updater/
│   │   │   ├── AppUpdateModels.swift
│   │   │   ├── VersionComparator.swift
│   │   │   ├── HomebrewUpdateProvider.swift
│   │   │   ├── SparkleAppcastParser.swift
│   │   │   ├── SparkleUpdateProvider.swift
│   │   │   ├── AppStoreUpdateProvider.swift
│   │   │   └── AppUpdaterCoordinator.swift
│   │   ├── Monitor/
│   │   │   ├── SystemMetricsModels.swift
│   │   │   └── SystemMetricsCollector.swift
│   │   └── SpaceLens/
│   │       └── SunburstLayoutEngine.swift
│   └── CleanMyMacApp/             # SwiftUI macOS 26 UI + MenuBarExtra + App lifecycle
│       ├── CleanMyMacApp.swift
│       ├── State/
│       ├── Views/
│       │   ├── Sidebar/
│       │   ├── SmartScan/
│       │   ├── SystemJunk/
│       │   ├── SpaceLens/
│       │   ├── LargeOld/
│       │   ├── Uninstaller/
│       │   ├── Updater/
│       │   ├── MenuBar/
│       │   └── Settings/
│       └── Resources/
│           └── pt-BR.lproj/
│               └── Localizable.strings  # Standard SwiftPM localization (works with both `swift run` and `.app` bundle)
├── Tests/
│   └── CleanMyMacCoreTests/
├── Packaging/
│   ├── Info.plist
│   ├── CleanMyMac.entitlements
│   └── build-dmg.sh
└── docs/
    └── superpowers/
        └── specs/
```

### Dependency Rules
- `CSystemScanner` has zero Swift dependencies; links only macOS system frameworks (`IOKit`, `CoreFoundation`).
- `CleanMyMacCore` depends on `CSystemScanner` and Foundation/AppKit (`NSWorkspace`, `NSRunningApplication`, `Security` for code-signing checks). It never imports `SwiftUI`. All services expose `Sendable` data models and `async` APIs compatible with Swift 6 strict concurrency.
- `CleanMyMacApp` depends on `CleanMyMacCore` and `SwiftUI` / `QuickLookUI` / `ServiceManagement`. ViewModels use `@Observable` on `@MainActor` and delegate all disk, scanning, process, and network work to `CleanMyMacCore`.

---

## 3. Detailed Subsystem Designs

### 3.1 Safety Guard, Safe Trash & Permissions (Feature 08)

#### `SafetyGuard`
A pure, deterministic `Sendable` struct initialized with the user's home URL (injectable in tests) and optional current app bundle URL.
- **Validation Pipeline (`validate(url:intent:) -> SafetyVerdict`):**
  1. Reject empty paths or non-file URLs.
  2. Standardize and resolve symlinks (`url.standardizedFileURL.resolvingSymlinksInPath()`). Also validate the *unresolved* standardized path so neither a symlink nor its target can violate a protected zone.
  3. Normalize `/private/var` / `/var` and `/private/tmp` / `/tmp` consistently.
  4. Check **Protected Exact Roots**: `/`, `/System`, `/Applications`, `~/Applications`, `/Library`, `/Users`, `/Volumes`, `$HOME`, `~/Library`, `~/Pictures`, `~/Desktop`, `~/Downloads`, `~/Movies`, `~/Music` cannot themselves be trashed (note: individual files/subfolders inside `~/Downloads`, `~/Movies`, `~/Music`, `~/Desktop` ARE individually allowed in Large & Old or Space Lens; only the top-level standard folders themselves are protected from accidental whole-folder deletion).
  5. Check **Protected Subtrees** (both the folder itself AND every descendant are unconditionally blocked):
     - `/System`
     - `/usr`, `/bin`, `/sbin`
     - `/private/var/db`, `/private/etc`
     - `/Library/Apple`, `/Library/Keychains`, and any `/Library/System*` subtree (including `/Library/SystemExtensions`)
     - `~/Documents`
     - `~/Library/Keychains`
     - `~/Library/Mobile Documents` (iCloud Drive)
     - `~/Library/CloudStorage` (cloud storage providers)
     - Any path containing a `.photoslibrary` path component (including `~/Pictures/Photos Library.photoslibrary`)
     - CleanMyMac's own `.app` bundle path when running bundled, or `Bundle.main.executableURL` when running unbundled (`swift run`) so development builds under `.build/debug` are not over-broadly blocked.
  6. Check **Application & Bundle Intent Rules**:
     - Paths inside `/Applications` or `~/Applications` (1–2 levels deep, supporting vendor subfolders such as `/Applications/Vendor/Foo.app`, but never `/Applications/Utilities` system tools or `/System/Applications/*`) are permitted **only** when the target itself is a `.app` bundle AND intent is `.uninstallApp` or `.replaceUpdatingApp`.
     - Any path *inside* an `.app` bundle (i.e., an ancestor path component ends with `.app`, such as `Foo.app/Contents/MacOS/Foo`) is unconditionally blocked under all intents to prevent corrupting installed apps from Space Lens or Large & Old Files.
- **Verdict Type:** `.allowed(resolvedURL: URL)` or `.blocked(reason: SafetyBlockReason)` with localized user-facing explanations (e.g., "Protegido pela Guarda de Segurança: Documentos").

#### `SafeTrashService`
- Accepts a batch of `(URL, SafetyIntent)` requests.
- Validates every URL via `SafetyGuard` before executing any move. Any blocked item is immediately skipped and returned in `TrashBatchResult.blocked` (fail-closed).
- For user-owned paths, executes `FileManager.default.trashItem(at:resultingItemURL:)`.
- For paths requiring Finder elevation (e.g., `/Applications/SomeApp.app` owned by `root` or another admin user), falls back to `NSWorkspace.shared.recycle([url])` so macOS presents its native authentication sheet rather than requiring a privileged daemon.
- Appends every successful move (`originalURL`, `trashURL`, `byteSize`, `timestamp`, `sourceFeature`) to `TrashSessionLog` (in-memory + local JSON history in `~/Library/Application Support/CleanMyMac/trash-history.json`, capped at last 500 entries) so users can inspect what was trashed and open the item in Trash.

#### `PermissionService`
- Checks Full Disk Access (FDA) non-destructively by probing read access on a protected user directory (e.g., `~/Library/Safari` or `~/Library/Mail` or `~/Library/Application Support/com.apple.TCC`).
- Exposes `.granted`, `.denied`, or `.unknown` state.
- Provides `openFullDiskAccessSettings()` opening `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`.
- Never blocks app launch: without FDA, System Junk (most caches/dev caches), Uninstaller, Updater, and Menu Bar Agent still work, while Space Lens and protected Library folders display a clear non-intrusive banner explaining that granting FDA unlocks full disk visibility.

---

### 3.2 High-Performance Disk Engine (`CSystemScanner` + `FastDiskScanner`)

#### C Layer (`apfs_scanner.c`)
- Uses `open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` and `getattrlistbulk(fd, &attrList, buf, bufSize, FSOPT_PACK_INVAL_ATTRS)` with a 128 KB stack/heap buffer per worker thread.
- Requests minimal required attributes in a single kernel call:
  - `ATTR_CMN_RETURNED_ATTRS`
  - `ATTR_CMN_NAME`
  - `ATTR_CMN_OBJTYPE` (`VREG`, `VDIR`, `VLNK`)
  - `ATTR_CMN_FILEID` (inode for hardlink deduplication)
  - `ATTR_CMN_MODTIME`, `ATTR_CMN_ACCTIME`
  - `ATTR_FILE_ALLOCSIZE` (true allocated bytes on disk, avoiding sparse-file inflation), `ATTR_FILE_TOTALSIZE` (fallback if alloc size unavailable), and `ATTR_FILE_LINKCOUNT` (to detect hardlinks with link count > 1)
- Never follows symlinks (`O_NOFOLLOW`), skips synthetic/virtual paths (`/dev`, `/System/Volumes/Data` loop avoidance when scanning `/`, `.Spotlight-V100`, `.fseventsd`), and checks `st_dev` on root to stay strictly on the target volume.

#### Compact Arena (`DiskTreeArena`)
- Stores the scanned tree in flat contiguous arrays to minimize allocations and ARC traffic:
  - `nodes: [DiskNode]` where each `DiskNode` is a compact value struct (~48 bytes): `parentIndex: Int32`, `firstChild: Int32`, `nextSibling: Int32`, `nameOffset: UInt32`, `nameLength: UInt16`, `flags: DiskNodeFlags` (directory, package/bundle, protected, symlink), `allocatedSize: UInt64`, `itemCount: UInt32`, `modifiedTimestamp: Int64`, `accessedTimestamp: Int64`.
  - `nameBuffer: ContiguousArray<UInt8>` (packed UTF-8 filenames).
- Hardlink deduplication: tracks seen `fileID` values for files with link count > 1 (or via a compact lock-sharded `Set<UInt64>` for regular files when needed; note that checking `ATTR_FILE_LINKCOUNT > 1` avoids inserting 99.9% of single-link files into the set, keeping memory tiny and speed maximal!).
- Parallel traversal: a bounded concurrent worker pool (matching active performance core count, capped around 8–12 workers to prevent fd exhaustion) pops directories from a work queue, populates per-worker chunk buffers, and merges into `DiskTreeArena`, followed by a single bottom-up pass aggregating `allocatedSize` and `itemCount` for all directories.
- Progress streaming: emits throttled `ScanProgress` snapshots (every 100ms: `itemsScanned`, `bytesScanned`, `currentPath`) via `AsyncStream` and supports cooperative `Task.isCancelled` termination within <50ms.

---

### 3.3 Smart Scan (Feature 01)

`SmartScanService` runs 3 concurrent tasks in a `TaskGroup` targeting **~2 seconds total wall time**:
1. **System Junk Scan:** Runs `SystemJunkScanner` directly on the known catalog paths using `FastDiskScanner` directory-size mode (no full-disk walk).
2. **App Leftovers Scan:** Runs an injected `LeftoverDetecting` provider (no-op empty provider in Phases 1–2, wired to `LeftoverDetectorService` in Phase 3) against top-level entries of user `~/Library` support directories, returning high-confidence orphaned leftovers.
3. **Volume Capacity Snapshot:** Queries `URLResourceKey.volumeTotalCapacityKey` and `volumeAvailableCapacityForImportantUsageKey` (plus `statfs`) for `/`.

Result (`SmartScanSummary`):
- `junkSizeBytes`, `junkItemCount`, `junkCategories`
- `leftoversSizeBytes`, `leftoverCount`, `leftovers`
- `diskTotalBytes`, `diskFreeBytes`, `projectedFreeBytes`
- `scanDurationSeconds`

Single-screen UI displays the three cards + overall reclaimable total, a primary **Limpar Agora** action (trashing all selected safe junk + high-confidence leftovers via `SafeTrashService`), and drill-down links to System Junk or Leftovers.

---

### 3.4 System Junk (Feature 02)

`JunkCatalog` defines typed, testable rules grouped into categories:

| Category | Paths | Default Selected | Special Safety Handling |
|---|---|---|---|
| **Caches de Apps** | `~/Library/Caches/*` | Yes (non-running, non-Apple) | Skip `com.apple.*`, `CloudKit`, `GeoServices`, `FamilyCircle`, and CleanMyMac itself. Flag items belonging to currently running apps (unselected by default with "Em execução" badge). |
| **Logs de Apps e Sistema** | `~/Library/Logs/*` | Yes | Exclude active `.log` locked by CleanMyMac; preserve folder roots. |
| **Xcode DerivedData** | `~/Library/Developer/Xcode/DerivedData/*` | Yes | Flag if Xcode is running. |
| **Xcode Extra (Opcional)** | `~/Library/Developer/CoreSimulator/Caches/*`, `~/Library/Developer/Xcode/iOS DeviceSupport/*` | No (opt-in) | Explicitly marked as optional; user must opt in. |
| **Cache npm** | `~/.npm/_cacache`, `~/.npm/_logs` | Yes | Safe to rebuild automatically. |
| **Cache pnpm** | `~/Library/pnpm/store`, `~/.local/share/pnpm/store` | Yes | Note shown: pnpm re-downloads packages on next install. |
| **Cache bun** | `~/.bun/install/cache` | Yes | Safe to rebuild. |
| **Cache Gradle** | `~/.gradle/caches` | Yes | Preserve `~/.gradle/gradle.properties` and `wrapper` config. |
| **Cache Cargo** | `~/.cargo/registry/cache`, `~/.cargo/registry/src`, `~/.cargo/git/db` | Yes | Strictly preserve `~/.cargo/bin` and `~/.cargo/config.toml`. |

Every item passes through `SafetyGuard` before being offered as cleanable.

---

### 3.5 Space Lens — Concentric Ring Map (Feature 03)

- **Scan Scope:** Defaults to User Home (`$HOME`) or Macintosh HD (`/`, mapping `/System/Volumes/Data` cleanly without double-counting APFS firmlinks) selectable in the toolbar.
- **Layout Engine (`SunburstLayoutEngine`):**
  - Pure Swift math engine taking a focused `nodeIndex` in `DiskTreeArena`, `maxDepth` (default 4 rings), and minimum angular threshold (`minSweepRadians`, e.g., `0.015 rad` ≈ 0.85°).
  - Produces a flat list of `SunburstArc` structs (`nodeIndex`, `depth`, `startAngle`, `endAngle`, `innerRadius`, `outerRadius`, `colorToken`, `isAggregatedOther`, `isProtected`).
  - Children smaller than the angular threshold are merged into a single "Outros (N itens)" arc per parent so the canvas always draws <300 arcs at 60–120 fps.
  - Supports O(N_visible) exact polar hit-testing `(dx, dy) -> (radius, angle) -> SunburstArc?`.
- **Rendering & Interaction:**
  - Drawn via SwiftUI `Canvas` with `.drawingGroup()` (Metal-backed) and smooth transition when drilling into a directory.
  - Center circle displays focused folder name, total size, item count, and acts as "Go Up" button.
  - Breadcrumb bar above the chart + synchronized right-hand inspector list showing sorted children with size bars, Safety Guard lock badge when protected, **Revelar no Finder**, and **Mover para Lixeira** (which updates the arena's sizes in-place immediately without requiring a full rescan).

---

### 3.6 Large & Old Files (Feature 04)

- **Data Source:** Reuses the latest `DiskTreeArena` if already scanned for `$HOME`, or runs a targeted `FastDiskScanner` pass over `$HOME`. SafetyGuard-protected subtrees (`~/Documents`, `~/Library/Keychains`, `~/Library/Mobile Documents`, `~/Library/CloudStorage`, `.photoslibrary`) are excluded from cleanable results, with a subtle footer badge noting that protected folders are shielded by the Safety Guard. macOS package bundles (`.app`, `.xcarchive`, `.pkg`) inside `$HOME` are reported as atomic entries rather than exposing internal binaries.
- **Instant In-Memory Filtering (`LargeOldFilter`):**
  - **Minimum Size:** 50 MB (default), 100 MB, 500 MB, 1 GB.
  - **File Category** (mapped via `UTType` / extension): Todos, Vídeos, Compactados (`.zip`, `.tar`, `.gz`, `.7z`, `.rar`), Imagens de Disco (`.dmg`, `.iso`, `.pkg`), Áudio, Imagens, Documentos/PDFs, Outros.
  - **Age Threshold** (using `max(accessedTimestamp, modifiedTimestamp)` or modified date when access time is unavailable on APFS noatime): Qualquer idade, > 30 dias, > 90 dias, > 6 meses, > 1 ano.
  - **Sort:** Maior tamanho, Mais antigo, Nome.
- **Preview & Cleanup:** Supports macOS Quick Look (`QLPreviewPanel` via Spacebar or eye button), Reveal in Finder, multi-select checkboxes, and batch move to Trash via `SafeTrashService`.

---

### 3.7 App Uninstaller & App Leftovers (Feature 05)

#### App Discovery & Library Mapping
- `AppDiscoveryService` enumerates `/Applications` and `~/Applications` (1–2 levels deep for vendor subfolders like `/Applications/Utilities` excluded if system, or vendor folders containing `.app` bundles), reading each app's `Info.plist`: `CFBundleIdentifier`, `CFBundleDisplayName`/`CFBundleName`, `CFBundleShortVersionString`, `CFBundleVersion`, `SUFeedURL`, `_MASReceipt` existence, and code-signing `TeamIdentifier` (via `SecStaticCodeCopySigningInformation`).
- `LibraryFootprintMapper` scans user Library locations for files matching the app:
  - Locations: `Application Support`, `Caches`, `Preferences`, `Saved Application State`, `Logs`, `Containers`, `Group Containers`, `HTTPStorages`, `WebKit`, `Application Scripts`, `LaunchAgents`, `Caches/SentryCrash`.
  - Matching rules (strict to prevent collateral damage):
    1. Exact match on `bundleIdentifier` (case-insensitive) or `<bundleIdentifier>.plist` / `<bundleIdentifier>.savedState`.
    2. Prefix match `<bundleIdentifier>.*` in `Preferences`, `Caches`, `LaunchAgents`.
    3. Exact match on `bundleName` / `displayName` in `Application Support`, `Caches`, `Logs` **only** when the name is sufficiently specific (length ≥ 4 and not a generic term like `Data`, `Core`, `Helper`, `Sync`, `Agent`).
    4. `Group Containers`: matched only if the group container identifier contains the app's `TeamIdentifier` + app identifier AND is **not** declared in `com.apple.security.application-groups` of any other installed app.
- Before trashing, `AppUninstallerService` checks `NSRunningApplication.runningApplications(withBundleIdentifier:)`, prompts/terminates cleanly if running, then passes the `.app` + selected Library items through `SafeTrashService`.

#### Leftover Detector (`LeftoverDetectorService`)
- Builds a normalized set of all installed bundle IDs and app names across `/Applications`, `~/Applications`, `/System/Applications`, `/System/Library/CoreServices`, and currently running applications.
- Scans top-level entries in `~/Library/{Application Support, Caches, Preferences, Saved Application State, Containers, HTTPStorages, Logs}`.
- Applies a strict **False-Positive Allowlist** (never flagged as leftovers):
  - All `com.apple.*` and `Apple*` items
  - Core developer/system directories (`Homebrew`, `Google`, `Mozilla`, `Adobe` shared licensing unless specific app, `Java`, `Python`, `Node`, `Docker`, `OrbStack`, `CrashReporter`, `MobileSync`, `CloudDocs`, `FileProvider`, `Knowledge`, `Metadata`, `SyncedPreferences`, `LaunchServices`, `CleanMyMac`).
- Assigns confidence:
  - **High:** Reverse-DNS bundle ID (`com.vendor.app`, `org.vendor.app`, `io.vendor.app`, `net.*`, `app.*`) whose owner app is not installed.
  - **Medium:** Non-reverse-DNS folder name with no matching installed app (shown in UI, unchecked by default in Smart Scan).

---

### 3.8 Unified App Updater (Feature 06)

`AppUpdaterCoordinator` merges results from 3 providers, deduplicating by app bundle path / bundle ID with precedence **Homebrew Cask > App Store > Sparkle**:

1. **`HomebrewUpdateProvider`:**
   - Locates `brew` (`/opt/homebrew/bin/brew`, `/usr/local/bin/brew`). If absent, reports `.unavailable` gracefully.
   - Checks updates via `brew outdated --cask --greedy --json=v2` (parses `casks[]` with `name`, `installed_versions`, `current_version`). Maps tokens back to installed `.app` bundles via `brew info --cask --json=v2` artifacts when needed.
   - Updates via `brew upgrade --cask <token>` streaming stdout/stderr progress.
2. **`SparkleUpdateProvider` (incl. GitHub-hosted appcasts/releases):**
   - Inspects every discovered `.app` for `SUFeedURL` in `Info.plist`.
   - Fetches XML appcast via `URLSession` (explicitly user-triggered; standard `User-Agent`, zero tracking).
   - `SparkleAppcastParser` (pure `XMLParser` implementation, 100% unit-testable) extracts `<item>` entries supporting both Sparkle 1 `<enclosure>` attributes (`sparkle:version`, `sparkle:shortVersionString`, `sparkle:os="macos"`, `url`, `length`) and Sparkle 2 `<item>` child elements (`<sparkle:version>`, `<sparkle:shortVersionString>`, `<sparkle:minimumSystemVersion>`), plus `<description>` / `<sparkle:releaseNotesLink>`.
   - Compares against current app's `CFBundleVersion` / `CFBundleShortVersionString` using `VersionComparator` (handles numeric, semver, and Sparkle build version semantics).
   - **Safe 1-Click Install Pipeline:**
     1. Downloads enclosure to a private temp folder (`NSTemporaryDirectory()/CleanMyMacUpdater/<uuid>`), reporting progress.
     2. Inspects archive type:
        - `.zip` / `.tar.gz` / `.tar.xz`: extracts with `/usr/bin/ditto -xk` (or `tar`).
        - `.dmg`: attaches silently with `hdiutil attach -nobrowse -readonly -plist` (auto-detaching in `defer`), locates the `.app` inside.
        - `.pkg`: falls back safely to opening the `.pkg` with `NSWorkspace.shared.open(pkgURL)` and marks status `.requiresInstaller`.
     3. **Identity, Code-Signature & Team ID Verification:** Verifies that the downloaded `.app`'s `CFBundleIdentifier` matches the currently installed `.app` (preventing wrong-app replacement if an archive contains multiple or helper bundles). Runs `SecStaticCodeCheckValidity` / `codesign --verify --deep --strict` on the downloaded `.app` and verifies its `TeamIdentifier` matches the currently installed `.app` (when the installed app is signed). If any verification fails, aborts install and reports an integrity error.
     4. **Preflight & Atomic-Like Replacement with Rollback:** Before trashing the old `.app`, checks that the destination parent directory is writable (`FileManager.default.isWritableFile(atPath:)`). If not writable without admin elevation (e.g., standard non-admin user updating an app in `/Applications`), aborts automatic swap before touching the installed app, reveals the verified `.app`/`.dmg` in Finder (or opens it), and marks status `.requiresManualInstall`. When writable, terminates the running target app cleanly if active, moves the old `.app` to Trash via `SafeTrashService(intent: .replaceUpdatingApp)` capturing `trashURL`, and copies the verified new `.app` into place (`ditto`). If the copy fails unexpectedly, automatically attempts rollback (`FileManager.default.moveItem(at: trashURL, to: originalURL)`) before reporting the error, and always cleans up temp staging.
3. **`AppStoreUpdateProvider`:**
   - Identifies MAS apps via `_MASReceipt/receipt`.
   - Locates `mas` CLI (`/opt/homebrew/bin/mas`, `/usr/local/bin/mas`).
   - If `mas` is installed: checks via `mas outdated` and updates via `mas upgrade <appID>`.
   - If `mas` is not installed: surfaces a helpful status card with **Instalar `mas` via Homebrew** (if `brew` is available) or **Abrir Atualizações na App Store** (`macappstore://showUpdatesPage`).
4. **"Atualizar Tudo" Execution Engine:**
   - Downloads Sparkle assets with bounded concurrency (up to 3 concurrent downloads).
   - Executes actual installations (`brew upgrade`, `mas upgrade`, `.app` swaps) sequentially to avoid Homebrew lock collisions and UI race conditions.
   - Supports per-item cancellation and global cancel, producing a clear per-app status (`Disponível`, `Baixando 45%`, `Verificando assinatura`, `Instalando`, `Atualizado`, `Requer instalador`, `Erro`).

---

### 3.9 Menu Bar Agent & System Metrics (Feature 07)

#### Native Metrics Collector (`CSystemScanner/system_metrics.c` + `SystemMetricsCollector`)
Zero subprocess spawning — direct Darwin/IOKit syscalls:
- **CPU:** `host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, ...)` computing delta user/system/nice/idle percentages between samples; top 3 CPU processes via `proc_listpids` + `proc_pidinfo(PROC_PIDTASKINFO)`.
- **Memory:** `host_statistics64(HOST_VM_INFO64)` + `sysctl("hw.memsize")` computing active, wired, compressed, cached/purgeable, app memory, free, and memory pressure level (`normal` / `warning` / `critical` via `sysctl("kern.memorystatus_vm_pressure_level")`).
- **Disk:** `statfs("/")` + `volumeAvailableCapacityForImportantUsageKey` for free/used/total bytes.
- **Network:** `getifaddrs()` summing `ifi_ibytes` and `ifi_obytes` across active non-loopback `IFF_UP` interfaces (`en*`, `utun*` excluded from double count) to compute real-time bytes/sec down & up, plus active interface name and IPv4 address.
- **Battery:** `IOPSCopyPowerSourcesInfo()` + `IOServiceMatching("AppleSmartBattery")` reading charge percentage, charging state, time remaining, cycle count, max capacity health %, and wattage (`Amperage * Voltage`). Returns `nil` cleanly on desktop Macs without a battery.

#### Polling & Lifecycle
- Adaptive cadence: **2s** while the `MenuBarExtra` popover is open; **10s** (lightweight summary only — CPU/RAM/Battery) when closed, or paused if menu bar label metrics are turned off.
- Keeps a 30-sample ring buffer (~60s) for CPU and Network sparklines.
- Settings toggle for **Iniciar no login** (`SMAppService.mainApp`) and **Manter agente na barra de menus ao fechar janela** (`NSApplication.shared.setActivationPolicy`).

---

## 4. UI & macOS 26 Liquid Glass Experience

- **Main Window:** `NavigationSplitView` adopting macOS 26 Tahoe native chrome (translucent sidebar, toolbar glass controls, adaptive Light/Dark appearance, SF Pro + `.monospacedDigit()` for all byte sizes, timers, and percentages).
- **Sidebar Navigation (6 items):**
  1. `Varredura Inteligente` (`sparkles`) — default landing screen
  2. `Lixo do Sistema` (`trash.circle`)
  3. `Space Lens` (`circle.hexagongrid` / `chart.pie`)
  4. `Grandes e Antigos` (`doc.badge.clock`)
  5. `Desinstalador` (`square.stack.3d.down.right` — segmented tabs: *Apps Instalados* | *Restos de Apps*)
  6. `Atualizador` (`arrow.triangle.2.circlepath.circle`)
- **Sidebar Footer:** Persistent green shield pill (`Guarda de Segurança Ativa`) that opens a popover listing protected folders and recent Trash session log.
- **Settings Scene (`Cmd+,`):** General (launch at login, menu bar agent visibility & label style), Permissions (Full Disk Access status & button), Safety Guard (read-only list of immutable protections + Trash history viewer).

---

## 5. Error Handling & Edge Cases

- **Permission Denied (`EACCES` / `EPERM`):** `FastDiskScanner` silently counts skipped inaccessible directories and reports `inaccessibleCount` in the scan result so UI can suggest Full Disk Access without failing the scan.
- **Files disappearing mid-scan (`ENOENT`):** Ignored cleanly; never aborts a scan.
- **Symlink loops:** Eliminated structurally via `O_NOFOLLOW` in `CSystemScanner` and canonical resolution in `SafetyGuard`.
- **APFS hardlinks & firmlinks:** Hardlinks deduplicated via `fileID` when `linkCount > 1`; volume boundary checked via `st_dev` and explicit firmlink skip list when scanning `/`.
- **Running apps during cleanup/uninstall/update:** Detected via `NSRunningApplication`; caches for running apps default to unselected; Uninstaller/Updater request clean termination before trashing.
- **Offline mode:** All modules except App Updater work 100% offline. App Updater shows a clean offline message without hanging.

---

## 6. Testing Strategy

All core logic is verified via `swift test` using isolated temporary fixture directories (never touching real user files):
1. **`SafetyGuardTests`:** Direct protected paths, descendant paths, symlinks pointing from `/tmp` or `~/Library/Caches` into `~/Documents` / `/System` / `Keychains` / `.photoslibrary` / `Mobile Documents`, `..` path traversal, `/Applications` root vs `/Applications/Foo.app` with different intents, CleanMyMac self-protection.
2. **`SafeTrashServiceTests`:** Verifies blocked URLs are never moved, allowed temporary files are moved to Trash (or mocked trash sink in unit tests so tests don't pollute the developer's real Trash!), and `TrashSessionLog` records accurate metadata.
3. **`FastDiskScannerTests`:** Fixture tree with nested folders, symlinks (including cyclic symlinks), hardlinks (asserts size isn't double-counted), empty files, cancellation responsiveness, and performance benchmark check.
4. **`SystemJunkCatalogTests`:** Fixture `$HOME` with fake `Caches`, `Logs`, `DerivedData`, `.npm`, `pnpm/store`, `.bun`, `.gradle`, `.cargo` (asserting `.cargo/bin` is untouched and `com.apple.*` caches are skipped).
5. **`SunburstLayoutEngineTests`:** Verifies angle sums, depth limits, small-slice aggregation into "Outros", and polar hit-testing accuracy.
6. **`LargeOldFileServiceTests`:** Verifies size thresholds, category classification, age filtering, and exclusion of SafetyGuard-protected directories.
7. **`UninstallerAndLeftoversTests`:** Fixture apps + Library footprint mapping, shared Group Container protection, and false-positive resistance (`com.apple.*`, installed apps, developer runtimes).
8. **`UpdaterTests`:** Real-world Sparkle XML appcast fixtures (including GitHub Releases, minimumSystemVersion filtering, arm64/universal), `VersionComparator` edge cases, `brew outdated --json=v2` parsing, and `mas outdated` parsing.
9. **`SystemMetricsTests`:** Live smoke tests confirming valid non-NaN CPU/memory/disk/network readings on macOS.

---

## 7. Delivery Phases & GitHub Packaging

The unified architecture is delivered in **4 testable, runnable milestones** (the sidebar progressively exposes completed modules in each phase so every milestone ships as a clean, working app with no dead placeholder screens):

- **Phase 1 — Foundation, Safety Guard (08), APFS Engine, Smart Scan (01) & System Junk (02):**
  Package setup, `CSystemScanner` (`getattrlistbulk`), `SafetyGuard` + `SafeTrashService` + `PermissionService`, `DiskTreeArena` + `FastDiskScanner`, `SystemJunkScanner`, `SmartScanService`, macOS 26 Liquid Glass `NavigationSplitView` shell with Smart Scan & System Junk views, plus full Phase 1 test suite.
- **Phase 2 — Space Lens (03) & Large & Old Files (04):**
  `SunburstLayoutEngine`, Metal-accelerated SwiftUI `Canvas` concentric ring chart with interactive drill-down & breadcrumbs, `LargeOldFileService` with instant type/age/size filters and Quick Look preview, plus Phase 2 tests.
- **Phase 3 — App Uninstaller & App Leftovers (05):**
  `AppDiscoveryService`, `LibraryFootprintMapper`, `AppUninstallerService`, `LeftoverDetectorService` wired into both the Uninstaller tab and Smart Scan, plus Phase 3 tests.
- **Phase 4 — Unified App Updater (06), Menu Bar Agent (07) & GitHub Release Packaging:**
  `HomebrewUpdateProvider`, `SparkleUpdateProvider` (with code-sign/Team ID verification + GitHub appcasts), `AppStoreUpdateProvider` (`mas` + App Store fallback), `AppUpdaterCoordinator` ("Atualizar Tudo"), `system_metrics.c` + `SystemMetricsCollector`, `MenuBarExtra(.window)` popover, Settings scene, and `Packaging/build-dmg.sh` + `README.md` for easy installation from GitHub.
