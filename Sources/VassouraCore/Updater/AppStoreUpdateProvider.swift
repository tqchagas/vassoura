import AppKit
import Foundation

public struct AppStoreUpdateProvider: Sendable {
    public static func locateMas() -> String? {
        for path in ["/opt/homebrew/bin/mas", "/usr/local/bin/mas"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public init() {}

    public func checkOutdatedApps() async throws -> [AppUpdateItem] {
        guard let masPath = Self.locateMas() else { return [] }
        let output = try await ProcessRunner.run(
            executablePath: masPath,
            arguments: ["outdated"],
            timeoutSeconds: 30
        )
        guard output.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(output.exitCode, output.stderrString)
        }
        return Self.parseMasOutdated(output.stdoutString)
    }

    public func upgradeApp(appID: String) async throws {
        guard let masPath = Self.locateMas() else {
            throw ProcessRunnerError.nonZeroExit(127, "CLI `mas` não encontrado.")
        }
        let output = try await ProcessRunner.run(
            executablePath: masPath,
            arguments: ["upgrade", appID],
            timeoutSeconds: 300
        )
        guard output.exitCode == 0 else {
            let errText = output.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ProcessRunnerError.nonZeroExit(output.exitCode, errText.isEmpty ? output.stdoutString : errText)
        }
    }

    @MainActor
    public static func openAppStoreUpdatesPage() {
        if let url = URL(string: "macappstore://showUpdatesPage") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Parses lines in `mas outdated` format: `<appID> <App Name> (<current> -> <available>)`
    public static func parseMasOutdated(_ output: String) -> [AppUpdateItem] {
        var results: [AppUpdateItem] = []
        let lines = output.split(whereSeparator: \.isNewline)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard let firstSpace = line.firstIndex(of: " ") else { continue }
            let appID = String(line[..<firstSpace])
            guard appID.allSatisfy(\.isNumber) else { continue }

            let rest = String(line[line.index(after: firstSpace)...]).trimmingCharacters(in: .whitespaces)
            guard let openParen = rest.lastIndex(of: "("),
                  let closeParen = rest.lastIndex(of: ")"),
                  openParen < closeParen else { continue }

            let appName = String(rest[..<openParen]).trimmingCharacters(in: .whitespaces)
            let versionSpan = String(rest[rest.index(after: openParen)..<closeParen])
            let parts = versionSpan.components(separatedBy: "->")
            guard parts.count == 2 else { continue }

            let current = parts[0].trimmingCharacters(in: .whitespaces)
            let available = parts[1].trimmingCharacters(in: .whitespaces)

            results.append(
                AppUpdateItem(
                    id: "mas:\(appID)",
                    appName: appName,
                    bundleIdentifier: nil,
                    bundleURL: nil,
                    source: .appStore,
                    providerIdentifier: appID,
                    currentVersion: current,
                    availableVersion: available
                )
            )
        }

        return results
    }
}
