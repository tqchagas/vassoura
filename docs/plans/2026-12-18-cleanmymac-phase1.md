# CleanMyMac — Phase 1 Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans (or subagent-driven-development) to implement this plan task-by-task.

**Goal:** Deliver a working, runnable, native macOS 26 SwiftUI `CleanMyMac` app implementing the modular SwiftPM foundation, immutable `SafetyGuard` + Trash-first `SafeTrashService` (Feature 08), high-performance APFS `getattrlistbulk` scanner engine, Smart Scan ~2s dashboard (Feature 01), and System Junk cleaner (Feature 02), backed by comprehensive unit and adversarial tests.

**Architecture:** Three SwiftPM targets — `CSystemScanner` (C11 `getattrlistbulk` APFS reader), `CleanMyMacCore` (pure Swift 6 `Sendable` services, zero SwiftUI imports, 100% unit-testable via `swift test`), and `CleanMyMacApp` (macOS 26 Liquid Glass `NavigationSplitView` UI). Subsequent phases (Phase 2: Space Lens + Large & Old; Phase 3: Uninstaller + Leftovers; Phase 4: Unified Updater + Menu Bar Agent + GitHub DMG Packaging) plug directly into `CleanMyMacCore` and progressively unlock sidebar tabs.

**Tech Stack:** Swift 6.2+, macOS 26.0+ SDK, SwiftUI (Liquid Glass), C11 (`sys/attr.h`, `getattrlistbulk`), AppKit (`NSWorkspace`, `NSRunningApplication`), Swift Testing (`Testing` / `XCTest`), Swift Package Manager.

**Spec Reference:** `docs/superpowers/specs/2026-12-18-cleanmymac-design.md`

---

### Task 1: Project Scaffold (`Package.swift`, `.gitignore`, Target Skeletons)

**Files:**
- Create: `.gitignore`
- Create: `Package.swift`
- Create: `Sources/CSystemScanner/include/apfs_scanner.h`
- Create: `Sources/CSystemScanner/apfs_scanner.c`
- Create: `Sources/CleanMyMacCore/CleanMyMacCore.swift`
- Create: `Sources/CleanMyMacApp/CleanMyMacApp.swift`
- Create: `Sources/CleanMyMacApp/Resources/pt-BR.lproj/Localizable.strings`
- Create: `Tests/CleanMyMacCoreTests/SmokeTests.swift`

**Step 1: Create `.gitignore` and `Package.swift`**

`.gitignore`:
```gitignore
.build/
.swiftpm/
*.xcodeproj
*.xcworkspace
DerivedData/
.DS_Store
dist/
*.dmg
```

`Package.swift`:
```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanMyMac",
    defaultLocalization: "pt-BR",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "CleanMyMacCore", targets: ["CleanMyMacCore"]),
        .executable(name: "CleanMyMacApp", targets: ["CleanMyMacApp"])
    ],
    targets: [
        .target(
            name: "CSystemScanner",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-O3"], .when(configuration: .release))
            ]
        ),
        .target(
            name: "CleanMyMacCore",
            dependencies: ["CSystemScanner"]
        ),
        .executableTarget(
            name: "CleanMyMacApp",
            dependencies: ["CleanMyMacCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "CleanMyMacCoreTests",
            dependencies: ["CleanMyMacCore"]
        )
    ]
)
```

**Step 2: Create minimal stubs for all 4 targets**

Create minimal compilable stubs in `apfs_scanner.h`, `apfs_scanner.c`, `CleanMyMacCore.swift`, `CleanMyMacApp.swift`, `pt-BR.lproj/Localizable.strings`, and `SmokeTests.swift`.

**Step 3: Verify build and test runner**

Run: `swift test`
Expected: Compiles cleanly with Swift 6.2 and passes `SmokeTests`.

**Step 4: Commit**

```bash
git add .gitignore Package.swift Sources Tests
git commit -m "chore: scaffold CleanMyMac SwiftPM workspace and targets"
```

---

### Task 2: Immutable Safety Guard (Feature 08)

**Files:**
- Create: `Sources/CleanMyMacCore/Safety/SafetyGuard.swift`
- Create: `Tests/CleanMyMacCoreTests/SafetyGuardTests.swift`

**Step 1: Write failing adversarial unit tests (`SafetyGuardTests.swift`)**

Cover all required invariants in `SafetyGuardTests`:
- Blocks `/` , `/System`, `/System/Library/CoreServices`, `/usr/bin/env`, `/bin/sh`, `/sbin/mount`, `/private/var/db/test`, `/private/etc/hosts`, `/Library/Apple/test`, `/Library/SystemExtensions/test`, `/Library/Keychains/System.keychain`.
- Blocks exact protected roots: `$HOME`, `~/Library`, `/Applications`, `~/Applications`, `~/Desktop`, `~/Downloads`, `~/Pictures`, `~/Movies`, `~/Music`.
- Blocks protected subtrees AND all descendants:
  - `~/Documents` and `~/Documents/report.pdf`
  - `~/Library/Keychains` and `~/Library/Keychains/login.keychain-db`
  - `~/Pictures/Photos Library.photoslibrary` and `~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite` and any arbitrary `~/Other/My.photoslibrary/img.jpg`
  - `~/Library/Mobile Documents` and `~/Library/Mobile Documents/com~apple~CloudDocs/file.txt`
  - `~/Library/CloudStorage/GoogleDrive/file.txt`
- Blocks CleanMyMac self-path (bundled `.app` and descendants; or executable path when unbundled).
- Blocks symlink escape attacks:
  - Symlink inside `~/Library/Caches/evil_link` pointing to `~/Documents/secret.txt` -> `.blocked(.protectedDocuments)`
  - Symlink inside `~/Library/Caches/sys_link` pointing to `/System/Library` -> `.blocked(.protectedSystem)`
  - Path traversal `~/Library/Caches/../../Documents/secret.txt` -> `.blocked(.protectedDocuments)`
- Application & bundle rules:
  - `/Applications/Foo.app` with `.generalCleanup` -> `.blocked(.applicationRequiresUninstallIntent)`
  - `/Applications/Foo.app` with `.uninstallApp` -> `.allowed`
  - `/Applications/Vendor/Foo.app` with `.uninstallApp` -> `.allowed`
  - `~/Applications/Bar.app` with `.replaceUpdatingApp` -> `.allowed`
  - `/Applications/Utilities/Terminal.app` with `.uninstallApp` -> `.blocked(.protectedSystem)`
  - `/System/Applications/Safari.app` with `.uninstallApp` -> `.blocked(.protectedSystem)`
  - `/Applications/Foo.app/Contents/MacOS/Foo` with ANY intent -> `.blocked(.insideApplicationBundle)`
  - `~/Downloads/MyApp.app/Contents/Info.plist` with `.generalCleanup` -> `.blocked(.insideApplicationBundle)`
- Allows valid cleanup targets:
  - `~/Library/Caches/com.example.app` with `.systemJunk` -> `.allowed`
  - `~/Downloads/old-installer.dmg` with `.largeOrOldFile` -> `.allowed`
  - `~/Library/Developer/Xcode/DerivedData/MyApp-abc` with `.systemJunk` -> `.allowed`

**Step 2: Run tests to verify failure**

Run: `swift test --filter SafetyGuardTests`
Expected: FAIL (type `SafetyGuard` not found).

**Step 3: Implement `SafetyGuard.swift`**

Define:
- `public enum SafetyIntent: Sendable, Hashable`: `.systemJunk`, `.leftover`, `.largeOrOldFile`, `.spaceLens`, `.uninstallApp`, `.replaceUpdatingApp`
- `public enum SafetyBlockReason: Sendable, Hashable, CustomStringConvertible`: `.invalidURL`, `.protectedSystem`, `.protectedRootFolder`, `.protectedDocuments`, `.protectedKeychains`, `.protectedPhotosLibrary`, `.protectedCloudDrive`, `.protectedSelf`, `.applicationRequiresUninstallIntent`, `.insideApplicationBundle`
- `public enum SafetyVerdict: Sendable, Hashable`: `.allowed(resolvedURL: URL)`, `.blocked(SafetyBlockReason)`
- `public struct SafetyGuard: Sendable`:
  - `init(homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser, protectedSelfURL: URL? = SafetyGuard.defaultSelfProtectionURL())`
  - `public func validate(_ url: URL, intent: SafetyIntent) -> SafetyVerdict`
  - `public func isProtectedSubtree(_ url: URL) -> Bool` (used by scanners/UI to badge or exclude protected subtrees)
  - Canonical path normalization helper handling `/private/var` vs `/var`, `/private/tmp` vs `/tmp`, `/private/etc` vs `/etc`, symlink resolution on BOTH raw standardized path and `resolvingSymlinksInPath()` (resolving parent if leaf doesn't exist yet).

**Step 4: Run tests to verify pass**

Run: `swift test --filter SafetyGuardTests`
Expected: All `SafetyGuardTests` PASS.

**Step 5: Commit**

```bash
git add Sources/CleanMyMacCore/Safety/SafetyGuard.swift Tests/CleanMyMacCoreTests/SafetyGuardTests.swift
git commit -m "feat(safety): implement immutable SafetyGuard with adversarial tests"
```

---

### Task 3: Trash-First `SafeTrashService`, `TrashSessionLog`, and `PermissionService`

**Files:**
- Create: `Sources/CleanMyMacCore/Safety/TrashSessionLog.swift`
- Create: `Sources/CleanMyMacCore/Safety/SafeTrashService.swift`
- Create: `Sources/CleanMyMacCore/Safety/PermissionService.swift`
- Create: `Tests/CleanMyMacCoreTests/SafeTrashServiceTests.swift`

**Step 1: Write failing unit tests (`SafeTrashServiceTests.swift`)**

Use a mock `TrashExecutor` protocol so tests NEVER pollute the developer's real macOS Trash:
- Test that blocked URLs are rejected before `TrashExecutor` is ever called and appear in `result.blocked`.
- Test that allowed files are moved via `TrashExecutor`, recorded in `TrashSessionLog` (persisted to a temporary history file), and returned in `result.trashed` with accurate `reclaimedBytes`.
- Test that a mixed batch (some allowed, some blocked) trashes only the allowed items and reports both lists accurately.
- Test `TrashSessionLog` persistence and 500-entry cap.

**Step 2: Run tests to verify failure**

Run: `swift test --filter SafeTrashServiceTests`
Expected: FAIL.

**Step 3: Implement `TrashSessionLog.swift`, `SafeTrashService.swift`, `PermissionService.swift`**

- `TrashExecutor` protocol (`Sendable`) with `SystemTrashExecutor`:
  - Uses `FileManager.default.trashItem(at:resultingItemURL:)`.
  - Falls back to `NSWorkspace.shared.recycle([url])` (bridged via `withCheckedThrowingContinuation`) on permission errors for `.uninstallApp` / `.replaceUpdatingApp`.
- `SafeTrashService` (`actor` or `Sendable` struct with actor-backed `TrashSessionLog`):
  - Single funnel for all deletion in the app.
  - Computes item size before trashing if not supplied.
  - Persists `TrashLogEntry` (`id`, `originalPath`, `trashPath`, `byteSize`, `timestamp`, `sourceFeature`) to `~/Library/Application Support/CleanMyMac/trash-history.json` (injectable path for tests).
- `PermissionService` (`Sendable`):
  - `checkFullDiskAccess() -> PermissionStatus` (`.granted`, `.denied`) probing protected TCC directories safely without prompting.
  - `openFullDiskAccessSettings()` opening `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`.

**Step 4: Run tests to verify pass**

Run: `swift test --filter SafeTrashServiceTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/CleanMyMacCore/Safety Tests/CleanMyMacCoreTests/SafeTrashServiceTests.swift
git commit -m "feat(safety): add SafeTrashService, TrashSessionLog, and PermissionService"
```

---

### Task 4: High-Performance APFS `getattrlistbulk` Scanner (`CSystemScanner` + `DiskTreeArena` + `FastDiskScanner`)

**Files:**
- Modify: `Sources/CSystemScanner/include/apfs_scanner.h`
- Modify: `Sources/CSystemScanner/apfs_scanner.c`
- Create: `Sources/CleanMyMacCore/Scanning/DiskTreeArena.swift`
- Create: `Sources/CleanMyMacCore/Scanning/FastDiskScanner.swift`
- Create: `Tests/CleanMyMacCoreTests/FastDiskScannerTests.swift`

**Step 1: Write failing tests (`FastDiskScannerTests.swift`)**

Create temporary fixture directory trees testing:
- Nested directories with known file sizes -> accurate `itemCount`, `allocatedSize` (>0), and full tree reconstruction (`path(for:)`).
- Hardlink deduplication: create a 64 KB file and hardlink it twice -> total directory `allocatedSize` counts the file's allocated blocks only ONCE.
- Cyclic symlink (`dirA/loop -> dirA`) -> scanner does NOT loop infinitely and finishes in milliseconds.
- `directorySizeOnly(at:)` fast path for System Junk / Smart Scan.
- Cooperative task cancellation stops scan cleanly.

**Step 2: Run tests to verify failure**

Run: `swift test --filter FastDiskScannerTests`
Expected: FAIL.

**Step 3: Implement `apfs_scanner.h` and `apfs_scanner.c`**

C API exposing:
```c
typedef struct {
    const char *name;
    uint16_t name_len;
    uint8_t obj_type;        // 1 = file, 2 = dir, 3 = symlink, 0 = other
    uint64_t file_id;
    uint64_t alloc_size;
    uint64_t total_size;
    uint32_t link_count;
    int64_t mod_time;
    int64_t acc_time;
} cmm_dir_entry_t;

typedef int (*cmm_entry_callback_t)(const cmm_dir_entry_t *entry, void *context);

// Returns 0 on success, or errno (e.g. EACCES, ENOENT) on open/read failure.
int cmm_scan_directory(
    const char *dir_path,
    uint64_t expected_dev,
    int check_dev,
    cmm_entry_callback_t callback,
    void *context
);

int cmm_get_dev(const char *path, uint64_t *out_dev);
```

Implementation details in `apfs_scanner.c`:
- `open(dir_path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)`
- If `check_dev`, verify `fstat(fd, &st)` and return `0` immediately (skip) if `st.st_dev != expected_dev`.
- `struct attrlist` requesting:
  - `commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID | ATTR_CMN_MODTIME | ATTR_CMN_ACCTIME`
  - `fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE`
- Loop `getattrlistbulk(fd, &attrList, buf, 128 * 1024, FSOPT_PACK_INVAL_ATTRS)` parsing each packed record strictly in macOS `getattrlistbulk` field order (`length`, `attribute_set_t returned`, then each present attribute using `attrreference_t` for `ATTR_CMN_NAME`).
- Invoke callback for each entry; close `fd` before returning.

**Step 4: Implement `DiskTreeArena.swift` and `FastDiskScanner.swift`**

- `DiskNode` compact value struct + `DiskTreeArena` (`Sendable`) with `name(for:)`, `url(for:)`, `children(of:)`, and `subtractTrashedNode(at:)` (for live UI updates in Space Lens).
- `FastDiskScanner` (`Sendable`):
  - `scanTree(rootURL:skipSubtrees:onProgress:) async throws -> DiskScanResult` using bounded concurrent worker pool (`TaskGroup`, max 8–10 workers) with work queue, sharded hardlink dedup (`linkCount > 1`), bottom-up size/count aggregation, and `inaccessibleCount` tracking.
  - `measureDirectory(url:) async -> DirectoryMeasurement` fast parallel size/count helper used by `SystemJunkScanner` and `SmartScanService`.

**Step 5: Run tests to verify pass**

Run: `swift test --filter FastDiskScannerTests`
Expected: PASS.

**Step 6: Commit**

```bash
git add Sources/CSystemScanner Sources/CleanMyMacCore/Scanning/DiskTreeArena.swift Sources/CleanMyMacCore/Scanning/FastDiskScanner.swift Tests/CleanMyMacCoreTests/FastDiskScannerTests.swift
git commit -m "feat(scanner): implement APFS getattrlistbulk C scanner and DiskTreeArena"
```

---

### Task 5: System Junk Catalog & Scanner (Feature 02)

**Files:**
- Create: `Sources/CleanMyMacCore/SystemJunk/JunkCategory.swift`
- Create: `Sources/CleanMyMacCore/SystemJunk/JunkCatalog.swift`
- Create: `Sources/CleanMyMacCore/SystemJunk/SystemJunkScanner.swift`
- Create: `Tests/CleanMyMacCoreTests/SystemJunkCatalogTests.swift`

**Step 1: Write failing tests (`SystemJunkCatalogTests.swift`)**

Create a fake `$HOME` directory containing:
- `~/Library/Caches/com.example.App` (cleanable, default selected)
- `~/Library/Caches/com.apple.CloudKit` (skipped!)
- `~/Library/Caches/com.running.App` (flagged `isRunningApp = true`, default unselected when `runningBundleIDs` contains `com.running.App`)
- `~/Library/Logs/ExampleApp/app.log` (cleanable)
- `~/Library/Developer/Xcode/DerivedData/Demo-123` (cleanable)
- `~/.npm/_cacache/entry` (cleanable)
- `~/Library/pnpm/store/v3/pkg` (cleanable)
- `~/.bun/install/cache/pkg` (cleanable)
- `~/.gradle/caches/modules-2/a.jar` and `~/.gradle/gradle.properties` (`caches` cleanable, `gradle.properties` NEVER included)
- `~/.cargo/registry/cache/crate.crate`, `~/.cargo/git/db/repo`, and `~/.cargo/bin/rustc` (`bin` NEVER included!)

Assert exact categories, byte totals, default selections, and that every returned item passes `SafetyGuard.validate(url, intent: .systemJunk)`.

**Step 2: Run tests to verify failure**

Run: `swift test --filter SystemJunkCatalogTests`
Expected: FAIL.

**Step 3: Implement `JunkCategory.swift`, `JunkCatalog.swift`, `SystemJunkScanner.swift`**

- `JunkCategoryKind`: `.appCaches`, `.appLogs`, `.xcodeDerivedData`, `.xcodeOptional`, `.npmCache`, `.pnpmCache`, `.bunCache`, `.gradleCache`, `.cargoCache`
- `JunkItem` (`Identifiable`, `Sendable`): `id`, `name`, `url`, `sizeBytes`, `itemCount`, `category`, `isDefaultSelected`, `isRunningApp`, `warningNote`
- `JunkCategoryResult`: `kind`, `title`, `subtitle`, `items`, `totalBytes`
- `SystemJunkScanner`: scans all catalog targets in parallel via `TaskGroup` + `FastDiskScanner.measureDirectory`, filters through `SafetyGuard`, skips empty targets, sorts largest-first.

**Step 4: Run tests to verify pass**

Run: `swift test --filter SystemJunkCatalogTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/CleanMyMacCore/SystemJunk Tests/CleanMyMacCoreTests/SystemJunkCatalogTests.swift
git commit -m "feat(junk): add SystemJunkCatalog and parallel SystemJunkScanner"
```

---

### Task 6: Volume Capacity, Leftovers Seam & Smart Scan Coordinator (Feature 01)

**Files:**
- Create: `Sources/CleanMyMacCore/Scanning/VolumeCapacityService.swift`
- Create: `Sources/CleanMyMacCore/Scanning/SmartScanService.swift`
- Create: `Tests/CleanMyMacCoreTests/SmartScanServiceTests.swift`

**Step 1: Write failing tests (`SmartScanServiceTests.swift`)**

- Verify `SmartScanService` runs System Junk, injected `LeftoverDetecting` provider, and `VolumeCapacityProviding` concurrently and computes `projectedFreeBytes = diskFreeBytes + totalReclaimableBytes`.
- Verify `SmartScanService` works with `NoOpLeftoverDetector` (Phases 1–2) and with a stubbed leftover provider returning mock items (verifying Phase 3 seam).
- Verify cleaning selected Smart Scan items delegates to `SafeTrashService` and returns reclaimed bytes.

**Step 2: Run tests to verify failure**

Run: `swift test --filter SmartScanServiceTests`
Expected: FAIL.

**Step 3: Implement `VolumeCapacityService.swift` and `SmartScanService.swift`**

- `VolumeCapacitySnapshot`: `totalBytes`, `freeBytes`, `usedBytes`, `importantAvailableBytes`
- `LeftoverItem` + `LeftoverConfidence` + `LeftoverDetecting` protocol (`func scanLeftovers() async -> [LeftoverItem]`) + `NoOpLeftoverDetector`
- `SmartScanService`: runs all 3 jobs concurrently, records `scanDurationSeconds`, produces `SmartScanResult`.

**Step 4: Run tests to verify pass**

Run: `swift test --filter SmartScanServiceTests`
Expected: PASS.

**Step 5: Commit**

```bash
git add Sources/CleanMyMacCore/Scanning/VolumeCapacityService.swift Sources/CleanMyMacCore/Scanning/SmartScanService.swift Tests/CleanMyMacCoreTests/SmartScanServiceTests.swift
git commit -m "feat(smart-scan): implement SmartScanService and VolumeCapacityService"
```

---

### Task 7: macOS 26 Liquid Glass SwiftUI App Shell (Smart Scan + System Junk + Safety Guard + Settings)

**Files:**
- Create: `Sources/CleanMyMacApp/State/AppViewModel.swift`
- Create: `Sources/CleanMyMacApp/Views/Sidebar/SidebarView.swift`
- Create: `Sources/CleanMyMacApp/Views/Sidebar/SafetyGuardPopoverView.swift`
- Create: `Sources/CleanMyMacApp/Views/SmartScan/SmartScanView.swift`
- Create: `Sources/CleanMyMacApp/Views/SystemJunk/SystemJunkView.swift`
- Create: `Sources/CleanMyMacApp/Views/Settings/SettingsView.swift`
- Create: `Sources/CleanMyMacApp/Views/Components/DiskFormatting.swift`
- Create: `Sources/CleanMyMacApp/Views/Components/PermissionBannerView.swift`
- Modify: `Sources/CleanMyMacApp/CleanMyMacApp.swift`
- Modify: `Sources/CleanMyMacApp/Resources/pt-BR.lproj/Localizable.strings`

**Step 1: Build `AppViewModel` (`@MainActor @Observable`)**

Owns:
- `selectedDestination: SidebarDestination` (Phase 1 exposes `.smartScan` and `.systemJunk`; subsequent phases unlock `.spaceLens`, `.largeOld`, `.uninstaller`, `.updater`)
- `smartScanState` (idle / scanning / completed / cleaning / cleaned)
- `systemJunkState` + `selectedJunkItemIDs: Set<UUID>`
- `permissionStatus: PermissionStatus`
- `trashHistory: [TrashLogEntry]`
- Methods: `runSmartScan()`, `cleanSmartScan()`, `scanSystemJunk()`, `cleanSelectedJunk()`, `refreshPermissions()`, `revealInFinder(_:)`.

**Step 2: Build macOS 26 Native Liquid Glass Views**

- `CleanMyMacApp.swift`: `WindowGroup("CleanMyMac")` with `.windowStyle(.titleBar)`, `.windowToolbarStyle(.unified)`, minimum size `960x640`, plus `Settings { SettingsView(...) }`.
- `NavigationSplitView`:
  - Translucent native sidebar with Phase 1 destinations (`Varredura Inteligente`, `Lixo do Sistema`), subtle section label, and footer green shield button (`Guarda de Segurança Ativa`) opening `SafetyGuardPopoverView` (lists immutable protected zones + recent Trash history with "Abrir Lixeira").
- `SmartScanView`:
  - Hero header with elapsed scan time (`ex: 1,4s`), total reclaimable bytes in large monospaced display type, and primary Liquid Glass CTA (`Varrer Agora` / `Limpar para a Lixeira`).
  - 3 glass metric cards in a clean grid: **Lixo do Sistema**, **Restos de Apps**, and **Disco Livre** (showing free → projected free with visual capacity bar).
  - Non-intrusive `PermissionBannerView` when Full Disk Access is not yet granted.
- `SystemJunkView`:
  - Two-column or expandable grouped category list showing every cache group (`Caches de Apps`, `Logs`, `Xcode DerivedData`, `npm`, `pnpm`, `bun`, `Gradle`, `Cargo`), running-app badges, per-item checkboxes, reveal-in-Finder hover button, and bottom Liquid Glass action bar showing selected total + `Mover para a Lixeira`.
- `SettingsView`:
  - Permissions tab (Full Disk Access status + Open System Settings button) and Safety Guard tab (read-only list of protected directories + Trash session log).

**Step 3: Build, test, and smoke-launch**

Run:
```bash
swift test
swift build
```
Expected: All tests PASS with 0 warnings/errors and `CleanMyMacApp` executable compiles cleanly on macOS 26 SDK.

**Step 4: Commit**

```bash
git add Sources/CleanMyMacApp
git commit -m "feat(ui): implement macOS 26 Liquid Glass app shell for Smart Scan and System Junk"
```

---

## Roadmap After Phase 1
- **Phase 2 Plan:** Space Lens (`SunburstLayoutEngine` + Metal `Canvas` ring view) & Large & Old Files (`LargeOldFileService` + filters + Quick Look).
- **Phase 3 Plan:** App Uninstaller (`AppDiscoveryService`, `LibraryFootprintMapper`, `AppUninstallerService`) & Leftover Detector (`LeftoverDetectorService` wired into Smart Scan).
- **Phase 4 Plan:** Unified App Updater (`Homebrew`, `Sparkle` + GitHub + code-sign/rollback, `App Store` / `mas`), Menu Bar Agent (`system_metrics.c` + `MenuBarExtra`), and GitHub `.app`/`.dmg` packaging (`Packaging/build-dmg.sh` + `README.md`).
