import FleetBridgeCore
import FleetBridgeHosting
import Foundation

@MainActor final class DesktopFleetService {
    private let installer: ServiceInstaller
    private let bundleURL: URL
    private var cachedClient: FleetBridgeClient?
    private var discovering: Task<FleetBridgeClient, Error>?
    private var nextInstallAttempt = Date.distantPast
    private var checkedInstallation = false

    init(installer: ServiceInstaller? = nil, bundleURL: URL = Bundle.main.bundleURL) {
        self.installer = installer ?? ServiceInstaller()
        self.bundleURL = bundleURL
    }

    func invalidateClient() { cachedClient = nil }

    func client() async throws -> FleetBridgeClient {
        if let cachedClient { return cachedClient }
        if let discovering { return try await discovering.value }
        let task = Task { try await discoverClient() }
        discovering = task
        defer { discovering = nil }
        let client = try await task.value
        nextInstallAttempt = .distantPast
        cachedClient = client
        return client
    }

    private func discoverClient() async throws -> FleetBridgeClient {
        if checkedInstallation, let client = try? await installer.client() { return client }
        try Task.checkCancellation()

        let resources = bundleURL.appendingPathComponent("Contents/Resources/FleetBridge", isDirectory: true)
        let runtime = bundleURL.appendingPathComponent("Contents/Helpers/fleetbridge")
        // An unpackaged Xcode build can still connect to a running service.
        if Date() >= nextInstallAttempt, FileManager.default.fileExists(atPath: resources.path) {
            nextInstallAttempt = Date().addingTimeInterval(20)
            let bundled = try ServiceArtifact(directory: resources, runtime: runtime)
            _ = try await installer.ensureInstalled(bundled)
        }

        let client = try await installer.client()
        checkedInstallation = true
        return client
    }
}
