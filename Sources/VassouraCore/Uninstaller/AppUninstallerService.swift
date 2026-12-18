import AppKit
import Foundation

public struct AppUninstallerService: Sendable {
    private let trashService: SafeTrashService

    public init(trashService: SafeTrashService = SafeTrashService()) {
        self.trashService = trashService
    }

    /// Requests clean termination for a running app before moving it to Trash.
    /// Returns true if the app is no longer running after a short grace window.
    @MainActor
    public func terminateIfRunning(bundleIdentifier: String) async -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard !running.isEmpty else { return true }

        for app in running {
            app.terminate()
        }

        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(150))
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
                return true
            }
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// Moves the `.app` bundle and all selected Library footprint files to Trash via `SafeTrashService`.
    public func uninstall(
        app: InstalledApp,
        selectedRelatedFiles: [AppRelatedFile]
    ) async -> TrashBatchResult {
        var requests: [TrashRequest] = [
            TrashRequest(
                url: app.bundleURL,
                intent: .uninstallApp,
                knownSizeBytes: app.appSizeBytes,
                sourceFeature: "Desinstalador — \(app.name)"
            )
        ]

        requests.append(contentsOf: selectedRelatedFiles.map { file in
            TrashRequest(
                url: file.url,
                intent: .leftover,
                knownSizeBytes: file.sizeBytes,
                sourceFeature: "Desinstalador — \(app.name) (\(file.locationLabel))"
            )
        })

        return await trashService.trash(requests)
    }
}
