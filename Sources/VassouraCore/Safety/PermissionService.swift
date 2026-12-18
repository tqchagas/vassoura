import AppKit
import Foundation

public enum PermissionStatus: Sendable, Hashable {
    case granted
    case denied
}

public struct PermissionService: Sendable {
    private let homeDirectoryURL: URL

    public init(homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectoryURL = homeDirectoryURL
    }

    /// Probes TCC-protected user directories non-destructively to detect Full Disk Access.
    public func checkFullDiskAccess() -> PermissionStatus {
        let probes = [
            homeDirectoryURL.appendingPathComponent("Library/Safari", isDirectory: true),
            homeDirectoryURL.appendingPathComponent("Library/Mail", isDirectory: true),
            homeDirectoryURL.appendingPathComponent("Library/Messages", isDirectory: true),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db")
        ]

        let fm = FileManager.default
        for probe in probes {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: probe.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if (try? fm.contentsOfDirectory(atPath: probe.path)) != nil {
                    return .granted
                }
                return .denied
            } else {
                if fm.isReadableFile(atPath: probe.path) {
                    return .granted
                }
                return .denied
            }
        }

        // If none of the TCC probe paths exist on this clean account, test Library/Cookies
        let cookies = homeDirectoryURL.appendingPathComponent("Library/Cookies", isDirectory: true)
        if (try? fm.contentsOfDirectory(atPath: cookies.path)) != nil {
            return .granted
        }
        return .denied
    }

    @MainActor
    public func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
