import Foundation

public struct HomebrewUpdateProvider: Sendable {
    public static func locateBrew() -> String? {
        for path in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public init() {}

    public func checkOutdatedCasks() async throws -> [AppUpdateItem] {
        guard let brewPath = Self.locateBrew() else { return [] }
        let output = try await ProcessRunner.run(
            executablePath: brewPath,
            arguments: ["outdated", "--cask", "--greedy", "--json=v2"],
            environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
            timeoutSeconds: 45
        )
        guard output.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(output.exitCode, output.stderrString)
        }
        return try Self.parseOutdatedJSON(output.stdout)
    }

    public func upgradeCask(token: String) async throws {
        guard let brewPath = Self.locateBrew() else {
            throw ProcessRunnerError.nonZeroExit(127, "Homebrew não encontrado.")
        }
        let output = try await ProcessRunner.run(
            executablePath: brewPath,
            arguments: ["upgrade", "--cask", token],
            environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
            timeoutSeconds: 300
        )
        guard output.exitCode == 0 else {
            let errText = output.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ProcessRunnerError.nonZeroExit(output.exitCode, errText.isEmpty ? output.stdoutString : errText)
        }
    }

    public func installMasCLI() async throws {
        guard let brewPath = Self.locateBrew() else {
            throw ProcessRunnerError.nonZeroExit(127, "Homebrew não encontrado.")
        }
        let output = try await ProcessRunner.run(
            executablePath: brewPath,
            arguments: ["install", "mas"],
            environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
            timeoutSeconds: 180
        )
        guard output.exitCode == 0 else {
            throw ProcessRunnerError.nonZeroExit(output.exitCode, output.stderrString)
        }
    }

    public static func parseOutdatedJSON(_ data: Data) throws -> [AppUpdateItem] {
        struct BrewOutdatedResponse: Decodable {
            struct CaskEntry: Decodable {
                let name: String
                let installed_versions: [String]
                let current_version: String
            }
            let casks: [CaskEntry]?
        }

        let decoded = try JSONDecoder().decode(BrewOutdatedResponse.self, from: data)
        let casks = decoded.casks ?? []
        return casks.map { cask in
            let current = cask.installed_versions.last ?? "—"
            let displayName = cask.name
                .split(separator: "-")
                .map { $0.capitalized }
                .joined(separator: " ")

            return AppUpdateItem(
                id: "brew:\(cask.name)",
                appName: displayName,
                bundleIdentifier: nil,
                bundleURL: nil,
                source: .homebrew,
                providerIdentifier: cask.name,
                currentVersion: current,
                availableVersion: cask.current_version
            )
        }
    }
}
