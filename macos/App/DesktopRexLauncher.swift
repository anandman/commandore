import AppKit
import FleetBridgeCore
import FleetBridgeHosting
import FleetBridgeMacTransport
import OSLog

extension DesktopSessionLauncher {
    static var live: Self {
        let rex = DesktopRexLauncher()
        return Self(openRex: rex.open,
                    openURL: { NSWorkspace.shared.open($0) },
                    openApp: { identifier in
                        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
                        return (try? await NSWorkspace.shared.openApplication(at: app, configuration: .init())) != nil
                    })
    }
}

@MainActor final class DesktopRexLauncher {
    private let python = LocalPythonDiscovery()
    private let log = Logger(subsystem: "dev.commandore.macos", category: "routing")

    func open(_ row: PublishedAgentRow, snapshot: FleetBridgeSnapshot, clientLabel: String) async -> Bool {
        guard let source = DesktopRexSource.resolve(row, in: snapshot),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") else { return false }
        let rex = app.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path
        guard FileManager.default.isExecutableFile(atPath: rex),
              let label = clientLabel.isEmpty ? Host.current().localizedName : clientLabel, !label.isEmpty else { return false }

        let lookup = ["rex-target", "--provider", row.session.provider, "--session-id", row.session.id]
        let pythonPath: String?
        if case .local = source { pythonPath = await python.path() }
        else { pythonPath = nil }

        do {
            try await Task.detached(priority: .userInitiated) {
                try Self.navigate(source: source, python: pythonPath, lookup: lookup, rex: rex, label: label)
            }.value
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
            log.notice("Opened the verified Rex pane.")
            return true
        } catch {
            log.info("Rex could not open the verified session.")
            return false
        }
    }

    private nonisolated static func navigate(source: DesktopRexSource, python: String?, lookup: [String],
                                             rex: String, label: String) throws {
        let data: Data
        var arguments = ["--autostart=false", "--timeout=1s"]
        switch source {
        case .local:
            guard let python else { throw LookupError.unverified }
            let collector = try installedCollector()
            data = try CommandRunner.run(python, arguments: [collector.path] + lookup, timeout: 5, maxBytes: 4096)
        case .remote(let host):
            let path = host.collectorPath.hasPrefix("~/")
                ? #""$HOME"/"# + RemoteCommand.shellQuote(String(host.collectorPath.dropFirst(2)))
                : RemoteCommand.shellQuote(host.collectorPath)
            let command = ([path] + lookup.map(RemoteCommand.shellQuote)).joined(separator: " ")
            data = try CommandRunner.run("/usr/bin/ssh", arguments: RemoteCommand.sshArguments(
                destination: host.destination, command: command), timeout: 5, maxBytes: 4096)
            arguments = ["--autostart=false", "--timeout=3s", "-S", "ssh://" + RemoteCommand.scpDestination(host.destination)]
        }

        let decoder = JSONDecoder()
        let target = try decoder.decode(Target.self, from: data)
        let clearRexEnvironment = ProcessInfo.processInfo.environment.keys.sorted().filter { $0.hasPrefix("REX_") }
            .flatMap { ["-u", $0] }
        func run(_ command: [String]) throws -> Data {
            try CommandRunner.run("/usr/bin/env", arguments: clearRexEnvironment + [rex] + arguments + command,
                                  timeout: 6, maxBytes: 256 * 1024)
        }
        try select(target, clientLabel: label, run: run)
    }

    nonisolated static func select(_ target: Target, clientLabel: String, run: ([String]) throws -> Data) throws {
        guard objectID(target.sessionID, kind: "session"), objectID(target.blockID, kind: "block"),
              target.foregroundPID > 1 else { throw LookupError.unverified }
        let decoder = JSONDecoder()
        let clients = try decoder.decode(Clients.self, from: run(["client", "ls", "--json"]))
        let matches = clients.clients.filter { $0.info?.kind == "app" && $0.info?.platform == "macos" && $0.info?.label == clientLabel }
        guard matches.count == 1, let client = matches.first?.clientID, objectID(client, kind: "client") else { throw LookupError.unverified }

        let listing = try decoder.decode(Blocks.self, from: run(["block", "ls", "-s", target.sessionID, "--json"]))
        let panes = listing.blocks.filter { $0.blockID == target.blockID }
        guard panes.count == 1, let window = panes.first?.windowID, objectID(window, kind: "window") else { throw LookupError.unverified }

        let process = try decoder.decode(ProcessStatus.self, from: run(["block", "call", "-b", target.blockID, "process"]))
        guard process.foreground?.pid == target.foregroundPID else { throw LookupError.unverified }
        _ = try run(["-C", client, "do", "session.select", "session_id=" + target.sessionID, "window_id=" + window])
        let focus = try JSONEncoder().encode(["block_id": target.blockID])
        _ = try run(["api", "call", "-s", target.sessionID, "session.focus_block", String(decoding: focus, as: UTF8.self)])
    }

    private nonisolated static func installedCollector() throws -> URL {
        let root = ServiceInstaller.defaultRoot
        guard let data = try ServicePrivateFiles.read(root.appendingPathComponent("installed.json"), maximumBytes: 16384) else {
            throw LookupError.unverified
        }
        let manifest = try JSONDecoder().decode(ServiceArtifactManifest.self, from: data)
        guard manifest.isValid else { throw LookupError.unverified }

        let directory = root.appendingPathComponent("versions").appendingPathComponent(manifest.installationName)
        let artifact = try ServiceArtifact(directory: directory)
        guard artifact.manifest == manifest else { throw LookupError.unverified }
        try artifact.validate(signature: ServiceArtifact.verifySignature)
        return artifact.collector
    }

    private nonisolated static func objectID(_ value: String, kind: String) -> Bool {
        let prefix = kind + ":"
        return value.hasPrefix(prefix) && UUID(uuidString: String(value.dropFirst(prefix.count))) != nil
    }

    private enum LookupError: Error { case unverified }

    struct Target: Decodable {
        let sessionID: String
        let blockID: String
        let foregroundPID: Int32
    }

    private struct Clients: Decodable {
        struct Client: Decodable {
            struct Info: Decodable {
                let kind: String
                let platform: String
                let label: String?
            }
            let clientID: String
            let info: Info?
            private enum CodingKeys: String, CodingKey { case clientID = "client_id", info }
        }
        let clients: [Client]
    }

    private struct Blocks: Decodable {
        struct Block: Decodable {
            let blockID: String
            let windowID: String?
            private enum CodingKeys: String, CodingKey { case blockID = "block_id", windowID = "window_id" }
        }
        let blocks: [Block]
    }

    private struct ProcessStatus: Decodable {
        struct Foreground: Decodable { let pid: Int32 }
        let foreground: Foreground?
    }
}
