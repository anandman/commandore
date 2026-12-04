import FleetBridgeCore
import FleetBridgeHosting
import Foundation

@MainActor final class DesktopFleetService {
    private let installer: ServiceInstaller
    private let bundleURL: URL
    private var checkedInstallation = false

    init(installer: ServiceInstaller? = nil, bundleURL: URL = Bundle.main.bundleURL) {
        self.installer = installer ?? ServiceInstaller()
        self.bundleURL = bundleURL
    }

    func client() async throws -> FleetBridgeClient {
        if checkedInstallation, let client = try? await installer.client() {
            return client
        }
        try Task.checkCancellation()

        let resources = bundleURL.appendingPathComponent("Contents/Resources/FleetBridge", isDirectory: true)
        let runtime = bundleURL.appendingPathComponent("Contents/Helpers/fleetbridge")
        // An unpackaged Xcode build can still connect to a running service.
        if FileManager.default.fileExists(atPath: resources.path) {
            let bundled = try ServiceArtifact(directory: resources, runtime: runtime)
            _ = try await installer.ensureInstalled(bundled)
        }

        let client = try await installer.client()
        checkedInstallation = true
        return client
    }
}
