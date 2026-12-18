import Foundation

public struct JunkTargetRule: Sendable, Hashable {
    public enum Mode: Sendable, Hashable {
        /// Enumerate immediate children of this directory as individual cleanable items.
        case enumerateChildren
        /// Treat this exact path as a single cleanable item (if it exists and is non-empty).
        case wholeTarget(displayName: String)
    }

    public let category: JunkCategoryKind
    public let relativePath: String
    public let mode: Mode
    public let defaultSelected: Bool
    public let warningNote: String?

    public init(
        category: JunkCategoryKind,
        relativePath: String,
        mode: Mode,
        defaultSelected: Bool = true,
        warningNote: String? = nil
    ) {
        self.category = category
        self.relativePath = relativePath
        self.mode = mode
        self.defaultSelected = defaultSelected
        self.warningNote = warningNote
    }
}

public enum JunkCatalog {
    public static let skippedCachePrefixes: [String] = [
        "com.apple.",
        "CloudKit",
        "GeoServices",
        "FamilyCircle",
        "PassKit",
        "VoiceTrigger",
        "com.cleanmymac."
    ]

    public static let rules: [JunkTargetRule] = [
        // 1. App Caches
        JunkTargetRule(
            category: .appCaches,
            relativePath: "Library/Caches",
            mode: .enumerateChildren,
            defaultSelected: true
        ),
        // 2. App Logs & Diagnostic Reports
        JunkTargetRule(
            category: .appLogs,
            relativePath: "Library/Logs",
            mode: .enumerateChildren,
            defaultSelected: true
        ),
        // 3. Xcode DerivedData
        JunkTargetRule(
            category: .xcodeDerivedData,
            relativePath: "Library/Developer/Xcode/DerivedData",
            mode: .enumerateChildren,
            defaultSelected: true
        ),
        // 4. Xcode Optional (opt-in)
        JunkTargetRule(
            category: .xcodeOptional,
            relativePath: "Library/Developer/Xcode/iOS DeviceSupport",
            mode: .enumerateChildren,
            defaultSelected: false,
            warningNote: "Símbolos de depuração de dispositivos iOS (opcional)"
        ),
        JunkTargetRule(
            category: .xcodeOptional,
            relativePath: "Library/Developer/CoreSimulator/Caches",
            mode: .enumerateChildren,
            defaultSelected: false,
            warningNote: "Cache do iOS Simulator (opcional)"
        ),
        // 5. npm
        JunkTargetRule(
            category: .npmCache,
            relativePath: ".npm/_cacache",
            mode: .wholeTarget(displayName: "npm _cacache"),
            defaultSelected: true
        ),
        JunkTargetRule(
            category: .npmCache,
            relativePath: ".npm/_logs",
            mode: .wholeTarget(displayName: "npm _logs"),
            defaultSelected: true
        ),
        // 6. pnpm
        JunkTargetRule(
            category: .pnpmCache,
            relativePath: "Library/pnpm/store",
            mode: .wholeTarget(displayName: "pnpm Store (Library)"),
            defaultSelected: true,
            warningNote: "O pnpm baixará novamente os pacotes no próximo install"
        ),
        JunkTargetRule(
            category: .pnpmCache,
            relativePath: ".local/share/pnpm/store",
            mode: .wholeTarget(displayName: "pnpm Store (.local)"),
            defaultSelected: true,
            warningNote: "O pnpm baixará novamente os pacotes no próximo install"
        ),
        // 7. bun
        JunkTargetRule(
            category: .bunCache,
            relativePath: ".bun/install/cache",
            mode: .wholeTarget(displayName: "bun install cache"),
            defaultSelected: true
        ),
        // 8. Gradle
        JunkTargetRule(
            category: .gradleCache,
            relativePath: ".gradle/caches",
            mode: .wholeTarget(displayName: "Gradle caches"),
            defaultSelected: true
        ),
        // 9. Cargo (strictly excludes ~/.cargo/bin and config)
        JunkTargetRule(
            category: .cargoCache,
            relativePath: ".cargo/registry/cache",
            mode: .wholeTarget(displayName: "Cargo registry cache"),
            defaultSelected: true
        ),
        JunkTargetRule(
            category: .cargoCache,
            relativePath: ".cargo/registry/src",
            mode: .wholeTarget(displayName: "Cargo registry src"),
            defaultSelected: true
        ),
        JunkTargetRule(
            category: .cargoCache,
            relativePath: ".cargo/git/db",
            mode: .wholeTarget(displayName: "Cargo git db"),
            defaultSelected: true
        )
    ]

    public static func shouldSkipCacheName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == "cleanmymac" || lower == ".ds_store" {
            return true
        }
        return skippedCachePrefixes.contains { prefix in
            lower.hasPrefix(prefix.lowercased())
        }
    }
}
