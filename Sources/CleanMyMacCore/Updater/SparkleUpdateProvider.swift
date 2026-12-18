import AppKit
import Foundation

public enum SparkleInstallError: Error, LocalizedError, Sendable {
    case missingDownloadURL
    case missingInstalledAppURL
    case noAppBundleFoundInArchive
    case bundleIdentifierMismatch(expected: String, actual: String)
    case codeSignatureInvalid(String)
    case teamIdentifierMismatch(expected: String, actual: String)
    case appStillRunning(String)
    case replaceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingDownloadURL: return "URL de download ausente no feed Sparkle."
        case .missingInstalledAppURL: return "Caminho do app instalado desconhecido."
        case .noAppBundleFoundInArchive: return "Nenhum bundle .app encontrado no pacote baixado."
        case .bundleIdentifierMismatch(let e, let a): return "CFBundleIdentifier não confere (\(a) ≠ \(e))."
        case .codeSignatureInvalid(let detail): return "Assinatura de código inválida: \(detail)"
        case .teamIdentifierMismatch(let e, let a): return "Team Identifier não confere (\(a) ≠ \(e))."
        case .appStillRunning(let name): return "Feche \(name) antes de concluir a atualização."
        case .replaceFailed(let msg): return "Falha ao instalar nova versão: \(msg)"
        }
    }
}

public struct SparkleUpdateProvider: Sendable {
    private let trashService: SafeTrashService
    private let uninstallerService: AppUninstallerService

    public init(
        trashService: SafeTrashService = SafeTrashService(),
        uninstallerService: AppUninstallerService = AppUninstallerService()
    ) {
        self.trashService = trashService
        self.uninstallerService = uninstallerService
    }

    public func checkUpdates(for apps: [InstalledApp]) async -> [AppUpdateItem] {
        let sparkleApps = apps.filter { $0.sparkleFeedURL != nil }
        guard !sparkleApps.isEmpty else { return [] }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)

        return await withTaskGroup(of: AppUpdateItem?.self) { group in
            for app in sparkleApps {
                guard let feedURL = app.sparkleFeedURL else { continue }
                group.addTask {
                    var req = URLRequest(url: feedURL)
                    req.setValue("CleanMyMac/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
                    guard let (data, response) = try? await session.data(for: req),
                          let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode) else {
                        return nil
                    }

                    let entries = SparkleAppcastParser.parse(data: data)
                    guard let latest = SparkleAppcastParser.latestCompatible(from: entries) else {
                        return nil
                    }

                    let isNewerBuild = !latest.buildVersion.isEmpty && VersionComparator.isNewer(latest.buildVersion, than: app.buildVersion)
                    let isNewerShort = !latest.shortVersion.isEmpty && VersionComparator.isNewer(latest.shortVersion, than: app.version)
                    guard isNewerBuild || isNewerShort else { return nil }

                    return AppUpdateItem(
                        id: "sparkle:\(app.bundleIdentifier)",
                        appName: app.name,
                        bundleIdentifier: app.bundleIdentifier,
                        bundleURL: app.bundleURL,
                        source: .sparkle,
                        providerIdentifier: feedURL.absoluteString,
                        currentVersion: app.version,
                        availableVersion: latest.shortVersion.isEmpty ? latest.buildVersion : latest.shortVersion,
                        downloadURL: latest.downloadURL,
                        releaseNotes: latest.releaseNotes,
                        releaseNotesURL: latest.releaseNotesURL,
                        expectedTeamIdentifier: app.teamIdentifier
                    )
                }
            }

            var items: [AppUpdateItem] = []
            for await item in group {
                if let item { items.append(item) }
            }
            return items
        }
    }

    /// Safe 1-click Sparkle update pipeline:
    /// 1) Download to staging, 2) Extract/mount (.zip/.dmg/.pkg),
    /// 3) Verify CFBundleIdentifier + codesign + TeamIdentifier,
    /// 4) Preflight destination writability -> trash old .app via SafeTrashService -> ditto new .app -> rollback on error.
    public func installUpdate(
        _ item: AppUpdateItem,
        onStateChange: @Sendable (AppUpdateState) -> Void
    ) async -> AppUpdateState {
        guard let downloadURL = item.downloadURL else {
            return .failed(SparkleInstallError.missingDownloadURL.localizedDescription)
        }
        guard let installedURL = item.bundleURL else {
            return .failed(SparkleInstallError.missingInstalledAppURL.localizedDescription)
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanMyMacUpdater-\(UUID().uuidString)", isDirectory: true)
        var mountedVolumeURL: URL?

        defer {
            if let vol = mountedVolumeURL {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                proc.arguments = ["detach", vol.path, "-quiet", "-force"]
                try? proc.run()
                proc.waitUntilExit()
            }
            try? FileManager.default.removeItem(at: stagingDir)
        }

        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            onStateChange(.downloading(progress: 0.1))

            let (tempFileURL, response) = try await URLSession.shared.download(from: downloadURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failed("Download falhou (HTTP \(http.statusCode)).")
            }

            let fileName = response.suggestedFilename ?? downloadURL.lastPathComponent
            let archiveURL = stagingDir.appendingPathComponent(fileName.isEmpty ? "update.download" : fileName)
            try FileManager.default.moveItem(at: tempFileURL, to: archiveURL)
            onStateChange(.downloading(progress: 1.0))

            let lowerName = archiveURL.lastPathComponent.lowercased()

            // Handle .pkg installer safely by opening macOS Installer
            if lowerName.hasSuffix(".pkg") || lowerName.hasSuffix(".mpkg") {
                let copyForInstaller = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?
                    .appendingPathComponent(archiveURL.lastPathComponent)
                let targetPkg = copyForInstaller ?? archiveURL
                if targetPkg != archiveURL {
                    try? FileManager.default.removeItem(at: targetPkg)
                    try FileManager.default.copyItem(at: archiveURL, to: targetPkg)
                }
                await MainActor.run {
                    _ = NSWorkspace.shared.open(targetPkg)
                }
                return .requiresInstaller
            }

            onStateChange(.verifying)

            // Extract or mount to locate the new .app bundle
            let extractedAppURL: URL
            if lowerName.hasSuffix(".dmg") {
                let mountURL = try await attachDMG(archiveURL)
                mountedVolumeURL = mountURL
                guard let foundApp = findAppBundle(in: mountURL) else {
                    return .failed(SparkleInstallError.noAppBundleFoundInArchive.localizedDescription)
                }
                extractedAppURL = foundApp
            } else if lowerName.hasSuffix(".zip") {
                let unpackDir = stagingDir.appendingPathComponent("unpacked", isDirectory: true)
                try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                let out = try await ProcessRunner.run(
                    executablePath: "/usr/bin/ditto",
                    arguments: ["-xk", archiveURL.path, unpackDir.path],
                    timeoutSeconds: 120
                )
                guard out.exitCode == 0, let foundApp = findAppBundle(in: unpackDir) else {
                    return .failed(SparkleInstallError.noAppBundleFoundInArchive.localizedDescription)
                }
                extractedAppURL = foundApp
            } else if lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") || lowerName.hasSuffix(".tar.xz") {
                let unpackDir = stagingDir.appendingPathComponent("unpacked", isDirectory: true)
                try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)
                let out = try await ProcessRunner.run(
                    executablePath: "/usr/bin/tar",
                    arguments: ["-xf", archiveURL.path, "-C", unpackDir.path],
                    timeoutSeconds: 120
                )
                guard out.exitCode == 0, let foundApp = findAppBundle(in: unpackDir) else {
                    return .failed(SparkleInstallError.noAppBundleFoundInArchive.localizedDescription)
                }
                extractedAppURL = foundApp
            } else {
                // Unknown format: reveal in Downloads for manual install
                return .requiresManualInstall("Formato não suportado para troca automática")
            }

            // Step 3: Verify CFBundleIdentifier + codesign + TeamIdentifier
            try await verifyDownloadedApp(
                extractedAppURL,
                expectedBundleID: item.bundleIdentifier,
                expectedTeamID: item.expectedTeamIdentifier
            )

            // Step 4: Preflight destination writability BEFORE touching the installed app
            let destinationParent = installedURL.deletingLastPathComponent()
            guard FileManager.default.isWritableFile(atPath: destinationParent.path) else {
                if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                    let manualCopy = downloads.appendingPathComponent(archiveURL.lastPathComponent)
                    try? FileManager.default.removeItem(at: manualCopy)
                    try? FileManager.default.copyItem(at: archiveURL, to: manualCopy)
                    await MainActor.run {
                        NSWorkspace.shared.activateFileViewerSelecting([manualCopy])
                    }
                }
                return .requiresManualInstall("Requer permissão de administrador (baixado em Downloads)")
            }

            onStateChange(.installing)

            // Terminate running app cleanly if needed
            if let bid = item.bundleIdentifier {
                let stopped = await uninstallerService.terminateIfRunning(bundleIdentifier: bid)
                if !stopped {
                    return .failed(SparkleInstallError.appStillRunning(item.appName).localizedDescription)
                }
            }

            // Move old .app to Trash via SafeTrashService
            let trashResult = await trashService.trash([
                TrashRequest(
                    url: installedURL,
                    intent: .replaceUpdatingApp,
                    sourceFeature: "Atualizador Sparkle — \(item.appName)"
                )
            ])

            guard let trashedOutcome = trashResult.trashed.first else {
                let msg = trashResult.blocked.first?.reason.description
                    ?? trashResult.failed.first?.errorMessage
                    ?? "Não foi possível reciclar a versão antiga."
                return .failed(msg)
            }

            // Copy verified new .app into place with rollback on failure
            let copyOut = try await ProcessRunner.run(
                executablePath: "/usr/bin/ditto",
                arguments: [extractedAppURL.path, installedURL.path],
                timeoutSeconds: 120
            )

            if copyOut.exitCode != 0 {
                // Automatic rollback from Trash so user never loses their installed app
                try? FileManager.default.moveItem(at: trashedOutcome.trashURL, to: installedURL)
                return .failed(SparkleInstallError.replaceFailed(copyOut.stderrString).localizedDescription)
            }

            return .updated
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Verification & Archive Helpers

    private func verifyDownloadedApp(
        _ appURL: URL,
        expectedBundleID: String?,
        expectedTeamID: String?
    ) async throws {
        // 1. Verify CFBundleIdentifier matches installed app
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let downloadedBundleID = dict["CFBundleIdentifier"] as? String else {
            throw SparkleInstallError.noAppBundleFoundInArchive
        }

        if let expected = expectedBundleID, downloadedBundleID.lowercased() != expected.lowercased() {
            throw SparkleInstallError.bundleIdentifierMismatch(expected: expected, actual: downloadedBundleID)
        }

        // 2. Verify code signature integrity
        let signCheck = try await ProcessRunner.run(
            executablePath: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path],
            timeoutSeconds: 30
        )
        if signCheck.exitCode != 0 {
            throw SparkleInstallError.codeSignatureInvalid(
                signCheck.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        // 3. Verify TeamIdentifier matches installed app when installed app is signed
        if let expectedTeam = expectedTeamID, !expectedTeam.isEmpty {
            let signing = AppDiscoveryService.readSigningMetadata(for: appURL)
            let actualTeam = signing.teamIdentifier ?? "nenhum"
            if actualTeam != expectedTeam {
                throw SparkleInstallError.teamIdentifierMismatch(expected: expectedTeam, actual: actualTeam)
            }
        }
    }

    private func attachDMG(_ dmgURL: URL) async throws -> URL {
        let out = try await ProcessRunner.run(
            executablePath: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"],
            timeoutSeconds: 60
        )
        guard out.exitCode == 0,
              let plist = try? PropertyListSerialization.propertyList(from: out.stdout, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw SparkleInstallError.replaceFailed("Não foi possível montar o arquivo .dmg.")
        }

        for entity in entities {
            if let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty {
                return URL(fileURLWithPath: mountPoint, isDirectory: true)
            }
        }
        throw SparkleInstallError.replaceFailed("Volume .dmg montado sem ponto de montagem.")
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        if let direct = entries.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return direct
        }

        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDir else { continue }
            if let nested = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
               let found = nested.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return found
            }
        }
        return nil
    }
}
