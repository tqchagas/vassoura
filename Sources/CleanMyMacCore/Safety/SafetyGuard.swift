import Foundation

public enum SafetyIntent: Sendable, Hashable {
    case systemJunk
    case leftover
    case largeOrOldFile
    case spaceLens
    case uninstallApp
    case replaceUpdatingApp
}

public enum SafetyBlockReason: Sendable, Hashable, CustomStringConvertible {
    case invalidURL
    case protectedSystem
    case protectedRootFolder
    case protectedDocuments
    case protectedKeychains
    case protectedPhotosLibrary
    case protectedCloudDrive
    case protectedSelf
    case applicationRequiresUninstallIntent
    case insideApplicationBundle

    public var description: String {
        switch self {
        case .invalidURL:
            return "Caminho inválido"
        case .protectedSystem:
            return "Protegido pela Guarda de Segurança: Pasta do Sistema"
        case .protectedRootFolder:
            return "Protegido pela Guarda de Segurança: Pasta Raiz Essencial"
        case .protectedDocuments:
            return "Protegido pela Guarda de Segurança: Documentos"
        case .protectedKeychains:
            return "Protegido pela Guarda de Segurança: Chaves (Keychains)"
        case .protectedPhotosLibrary:
            return "Protegido pela Guarda de Segurança: Biblioteca de Fotos"
        case .protectedCloudDrive:
            return "Protegido pela Guarda de Segurança: iCloud Drive / Armazenamento em Nuvem"
        case .protectedSelf:
            return "Protegido pela Guarda de Segurança: Próprio CleanMyMac"
        case .applicationRequiresUninstallIntent:
            return "Aplicativos em /Applications exigem o módulo Desinstalador ou Atualizador"
        case .insideApplicationBundle:
            return "Protegido pela Guarda de Segurança: Conteúdo interno de aplicativo (.app)"
        }
    }
}

public enum SafetyVerdict: Sendable, Hashable {
    case allowed(resolvedURL: URL)
    case blocked(SafetyBlockReason)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

public struct ProtectedZoneInfo: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let pathDisplay: String
    public let symbolName: String

    public init(id: String, title: String, pathDisplay: String, symbolName: String) {
        self.id = id
        self.title = title
        self.pathDisplay = pathDisplay
        self.symbolName = symbolName
    }
}

public struct SafetyGuard: Sendable {
    private let homePath: String
    private let protectedSelfPath: String?

    public static let immutableProtectedZones: [ProtectedZoneInfo] = [
        ProtectedZoneInfo(id: "system", title: "Pastas do Sistema", pathDisplay: "/System, /usr, /bin, /sbin, /Library/System*", symbolName: "lock.shield"),
        ProtectedZoneInfo(id: "documents", title: "Documentos", pathDisplay: "~/Documents", symbolName: "doc.text.fill"),
        ProtectedZoneInfo(id: "keychains", title: "Chaves (Keychains)", pathDisplay: "~/Library/Keychains", symbolName: "key.fill"),
        ProtectedZoneInfo(id: "photos", title: "Fotos", pathDisplay: "*.photoslibrary", symbolName: "photo.on.rectangle.angled"),
        ProtectedZoneInfo(id: "icloud", title: "iCloud Drive e Nuvem", pathDisplay: "~/Library/Mobile Documents, ~/Library/CloudStorage", symbolName: "icloud.fill")
    ]

    public init(
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        protectedSelfURL: URL? = SafetyGuard.defaultSelfProtectionURL()
    ) {
        self.homePath = Self.canonicalizePath(homeDirectoryURL)
        self.protectedSelfPath = protectedSelfURL.map { Self.canonicalizePath($0) }
    }

    public static func defaultSelfProtectionURL() -> URL? {
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.pathExtension.lowercased() == "app" {
            return bundleURL
        }
        return Bundle.main.executableURL
    }

    public func validate(_ url: URL, intent: SafetyIntent) -> SafetyVerdict {
        guard url.isFileURL else {
            return .blocked(.invalidURL)
        }
        let rawPath = url.standardizedFileURL.path
        guard !rawPath.isEmpty else {
            return .blocked(.invalidURL)
        }

        let resolvedPath = Self.canonicalizePath(url)

        // Validate both the unresolved standardized path and the symlink-resolved canonical path.
        if let reason = checkPath(resolvedPath, intent: intent) {
            return .blocked(reason)
        }
        let normalizedRaw = Self.normalizeTrailingSlash(rawPath)
        if normalizedRaw != resolvedPath, let reason = checkPath(normalizedRaw, intent: intent) {
            return .blocked(reason)
        }

        return .allowed(resolvedURL: URL(fileURLWithPath: resolvedPath))
    }

    /// Returns true if the URL itself or its entire subtree is unconditionally protected
    /// (used by scanners to exclude protected folders from cleanable results).
    public func isProtectedSubtree(_ url: URL) -> Bool {
        guard url.isFileURL else { return true }
        let resolvedPath = Self.canonicalizePath(url)
        return checkProtectedSubtrees(resolvedPath) != nil
    }

    // MARK: - Internal Rules

    private func checkPath(_ path: String, intent: SafetyIntent) -> SafetyBlockReason? {
        // 1. Self protection
        if let selfPath = protectedSelfPath, Self.isSameOrDescendant(path, of: selfPath) {
            return .protectedSelf
        }

        // 2. Unconditionally protected subtrees (System, Documents, Keychains, Photos, iCloud)
        if let subtreeBlock = checkProtectedSubtrees(path) {
            return subtreeBlock
        }

        // 3. Exact protected root folders
        let protectedRoots: [String] = [
            "/",
            "/Applications",
            "/Library",
            "/Users",
            "/Volumes",
            homePath,
            homePath + "/Applications",
            homePath + "/Library",
            homePath + "/Desktop",
            homePath + "/Downloads",
            homePath + "/Pictures",
            homePath + "/Movies",
            homePath + "/Music"
        ]
        if protectedRoots.contains(path) {
            return .protectedRootFolder
        }

        // 4. Inside any .app bundle is unconditionally blocked under all intents
        if isInsideAppBundle(path) {
            return .insideApplicationBundle
        }

        // 5. Application directory rules (/Applications and ~/Applications)
        if let appRuleBlock = checkApplicationRules(path, intent: intent) {
            return appRuleBlock
        }

        return nil
    }

    private func checkProtectedSubtrees(_ path: String) -> SafetyBlockReason? {
        // Photos libraries anywhere on disk (any path component ending with .photoslibrary)
        let components = path.split(separator: "/").map(String.init)
        for component in components {
            if component.lowercased().hasSuffix(".photoslibrary") {
                return .protectedPhotosLibrary
            }
        }

        // User Documents
        let documentsPath = homePath + "/Documents"
        if Self.isSameOrDescendant(path, of: documentsPath) {
            return .protectedDocuments
        }

        // Keychains (user and system)
        let userKeychains = homePath + "/Library/Keychains"
        if Self.isSameOrDescendant(path, of: userKeychains) || Self.isSameOrDescendant(path, of: "/Library/Keychains") {
            return .protectedKeychains
        }

        // iCloud Drive & Cloud Storage
        let mobileDocs = homePath + "/Library/Mobile Documents"
        let cloudStorage = homePath + "/Library/CloudStorage"
        if Self.isSameOrDescendant(path, of: mobileDocs) || Self.isSameOrDescendant(path, of: cloudStorage) {
            return .protectedCloudDrive
        }

        // System & SIP paths
        let systemSubtrees = [
            "/System",
            "/usr",
            "/bin",
            "/sbin",
            "/private/var/db",
            "/var/db",
            "/private/etc",
            "/etc",
            "/Library/Apple",
            "/Applications/Utilities"
        ]
        for sys in systemSubtrees {
            if Self.isSameOrDescendant(path, of: sys) {
                return .protectedSystem
            }
        }

        // Any /Library/System* subtree (e.g., /Library/SystemExtensions, /Library/SystemProfiler)
        if components.count >= 2 && components[0] == "Library" && components[1].lowercased().hasPrefix("system") {
            return .protectedSystem
        }

        return nil
    }

    private func isInsideAppBundle(_ path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        guard components.count >= 2 else { return false }
        let fm = FileManager.default
        var prefix = ""
        // Check strictly ancestor components (all except last)
        for index in 0..<(components.count - 1) {
            prefix += "/" + components[index]
            if components[index].lowercased().hasSuffix(".app") {
                let nextComponent = components[index + 1]
                // Distinguish real macOS .app bundles from reverse-DNS cache folders like `com.vendor.app`
                if nextComponent == "Contents"
                    || fm.fileExists(atPath: prefix + "/Contents")
                    || Self.isStrictDescendant(prefix, of: "/Applications")
                    || Self.isStrictDescendant(prefix, of: homePath + "/Applications")
                    || Self.isStrictDescendant(prefix, of: "/System/Applications") {
                    return true
                }
            }
        }
        return false
    }

    private func checkApplicationRules(_ path: String, intent: SafetyIntent) -> SafetyBlockReason? {
        let appRoots = ["/Applications", homePath + "/Applications"]
        for appRoot in appRoots {
            guard Self.isStrictDescendant(path, of: appRoot) else { continue }
            let relative = String(path.dropFirst(appRoot.count + 1))
            let parts = relative.split(separator: "/")

            let isAppIntent = (intent == .uninstallApp || intent == .replaceUpdatingApp)
            let isValidAppTarget = (parts.count == 1 || parts.count == 2)
                && (parts.last?.lowercased().hasSuffix(".app") ?? false)

            if !isAppIntent || !isValidAppTarget {
                return .applicationRequiresUninstallIntent
            }
        }
        return nil
    }

    private static func isSameOrDescendant(_ path: String, of root: String) -> Bool {
        if path == root { return true }
        if root == "/" { return path.hasPrefix("/") }
        return path.hasPrefix(root + "/")
    }

    private static func isStrictDescendant(_ path: String, of root: String) -> Bool {
        if root == "/" { return path.hasPrefix("/") && path != "/" }
        return path.hasPrefix(root + "/")
    }

    private static func canonicalizePath(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        // Resolve symlinks through the deepest existing ancestor so non-existent leaf paths
        // still inherit symlink resolution (e.g. /var -> /private/var).
        let resolved = resolveSymlinksResiliently(standardized)
        return normalizeTrailingSlash(resolved.path)
    }

    private static func resolveSymlinksResiliently(_ url: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            return url.resolvingSymlinksInPath().standardizedFileURL
        }
        var trailingComponents: [String] = []
        var cursor = url.standardizedFileURL
        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            trailingComponents.append(cursor.lastPathComponent)
            cursor = cursor.deletingLastPathComponent()
        }
        var resolvedBase = cursor.resolvingSymlinksInPath().standardizedFileURL
        for component in trailingComponents.reversed() {
            resolvedBase.appendPathComponent(component)
        }
        return resolvedBase.standardizedFileURL
    }

    private static func normalizeTrailingSlash(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        var copy = path
        while copy.count > 1 && copy.hasSuffix("/") {
            copy.removeLast()
        }
        return copy
    }
}
