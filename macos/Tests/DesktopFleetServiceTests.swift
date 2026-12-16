import FleetBridgeCore
import FleetBridgeHosting
import XCTest

@MainActor final class DesktopFleetServiceTests: XCTestCase {
    func testPackagedServiceInstallsAndReusesTheSameLocalAuthority() async throws {
        let app = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("Commandore.app", isDirectory: true)
        let runtime = app.appendingPathComponent("Contents/Helpers/fleetbridge")
        guard FileManager.default.isExecutableFile(atPath: runtime.path) else {
            throw XCTSkip("Build the app with script/build_and_run.sh --build-only before running this integration test.")
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let launcher = IsolatedServiceLauncher(home: root)
        defer {
            try? launcher.stop()
            try? FileManager.default.removeItem(at: root)
        }
        let installer = ServiceInstaller(root: root.appendingPathComponent("service"),
                                         launchAgentURL: root.appendingPathComponent("LaunchAgents/fleetbridge.plist"),
                                         launcher: launcher)
        let connection = DesktopFleetService(installer: installer, bundleURL: app)
        let client = try await connection.client()
        let initial = try await client.snapshot()
        XCTAssertFalse(initial.state.configuration.publishing.enabled)
        XCTAssertEqual(launcher.starts, 1)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        var localFeed = initial.state.feeds["local"]
        while localFeed?.connected != true, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(200))
            localFeed = try await client.snapshot().state.feeds["local"]
        }
        XCTAssertTrue(localFeed?.connected == true, localFeed?.error ?? "The bundled collector did not report.")

        var config = initial.state.configuration
        config.views[0].name = "Shared Fleet"
        _ = try await client.configure(config, expectedRevision: config.revision)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DesktopFleetStore(preview: false, defaults: defaults, credentials: TestFleetCredentials(), service: connection)
        await store.refresh()
        var updated = try XCTUnwrap(store.localConfiguration)
        var machine = RemoteHost(name: "Test Collector", destination: "collector.example")
        machine.enabled = false
        updated.machines.append(machine)
        _ = try await store.withMachineEdit {
            try await store.configureMachines(updated)
            return "Saved"
        }

        let secondClient = try await DesktopFleetService(installer: installer, bundleURL: app).client()
        XCTAssertEqual(secondClient.registry.instanceID, client.registry.instanceID)
        let reused = try await secondClient.snapshot()
        XCTAssertEqual(reused.state.configuration.views.first?.name, "Shared Fleet")
        XCTAssertEqual(reused.state.configuration.machines, [machine])
        XCTAssertEqual(launcher.starts, 1)

        try launcher.stop()
        await store.refresh()
        let recoveredClient = try await connection.client()
        let recovered = try await recoveredClient.snapshot()
        XCTAssertEqual(recovered.state.configuration.views.first?.name, "Shared Fleet")
        XCTAssertEqual(recovered.state.configuration.machines, [machine])
        XCTAssertEqual(launcher.starts, 2)
    }
}

/// Exercise the real installed runtime without loading a LaunchAgent in the user session.
@MainActor private final class IsolatedServiceLauncher: ServiceLaunching {
    private let home: URL
    private var process: Process?
    private(set) var starts = 0

    init(home: URL) { self.home = home }

    func start(plist: URL) throws {
        let contents = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
        let properties = try XCTUnwrap(contents as? [String: Any])
        let arguments = try XCTUnwrap(properties["ProgramArguments"] as? [String])
        let executable = try XCTUnwrap(arguments.first)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(arguments.dropFirst())
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process
        starts += 1
    }

    func stop() throws {
        if let process, process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        process = nil
    }
}
