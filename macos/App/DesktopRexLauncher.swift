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

    func open(_ row: PublishedAgentRow, source: DesktopRexSource, clientLabel: String) async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") else { return false }
        let rex = app.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path
        guard FileManager.default.isExecutableFile(atPath: rex),
              let label = clientLabel.isEmpty ? Host.current().localizedName : clientLabel, !label.isEmpty else { return false }

        let lookup = ["rex-target", "--provider", row.session.provider, "--session-id", row.session.id]
        do {
            try await Task.detached(priority: .userInitiated) { [python] in
                try await Self.navigate(source: source, python: python, lookup: lookup, rex: rex, label: label)
            }.value
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: .init())
            log.notice("Opened the verified Rex pane.")
            return true
        } catch {
            log.info("Rex could not open the verified session.")
            return false
        }
    }

    private nonisolated static func navigate(source: DesktopRexSource, python: LocalPythonDiscovery,
                                             lookup: [String], rex: String, label: String) async throws {
        let clearRexEnvironment = ProcessInfo.processInfo.environment.keys.sorted().filter { $0.hasPrefix("REX_") }
            .flatMap { ["-u", $0] }
        func runRex(_ command: [String], endpoint: String? = nil) throws -> Data {
            let connection = endpoint.map { ["--timeout=3s", "-S", $0] } ?? ["--timeout=1s"]
            return try CommandRunner.run("/usr/bin/env",
                                         arguments: clearRexEnvironment + [rex, "--autostart=false"] + connection + command,
                                         timeout: 6, maxBytes: 256 * 1024)
        }

        let data: Data
        let endpoint: String?
        switch source {
        case .local:
            data = try await localLookup(lookup, python: python, standaloneAllowed: false)
            endpoint = nil
        case .remote(let host):
            let path = host.collectorPath.hasPrefix("~/")
                ? #""$HOME"/"# + RemoteCommand.shellQuote(String(host.collectorPath.dropFirst(2)))
                : RemoteCommand.shellQuote(host.collectorPath)
            let command = ([path] + lookup.map(RemoteCommand.shellQuote)).joined(separator: " ")
            data = try CommandRunner.run("/usr/bin/ssh", arguments: RemoteCommand.sshArguments(
                destination: host.destination, command: command), timeout: 5, maxBytes: 4096)
            endpoint = "ssh://" + RemoteCommand.scpDestination(host.destination)
        case .paired(let hostID):
            let inventory = try runRex(["hosts", "list", "--json"])
            let collector = try await pairedCollector(hostID: hostID, localHostID: localHostID(), inventory: inventory) { host in
                let command = remoteShell(readCollectorID)
                guard let data = try? CommandRunner.run("/usr/bin/ssh", arguments: host.arguments(command: command),
                                                         timeout: 4, maxBytes: 1024) else { return nil }
                return collectorID(data)
            }
            switch collector {
            case .local:
                guard localHostID() == hostID else { throw LookupError.unverified }
                data = try await localLookup(lookup, python: python, standaloneAllowed: true)
                endpoint = nil
            case .remote(let host):
                let server = try JSONDecoder().decode(RexServer.self, from: runRex(["whoami", "--json"], endpoint: host.endpoint))
                guard server.endpoint == host.endpoint, UUID(uuidString: server.hostID) != nil else {
                    throw LookupError.unverified
                }
                let expected = RemoteCommand.shellQuote(hostID.uuidString.lowercased())
                let match = #"[ "$(/usr/bin/tr 'A-F' 'a-f' < "$identity_file")" = "# + expected + " ] || exit 1"
                let lookupCommand = #"exec "$HOME/.local/bin/wokintosh-agent" "#
                    + lookup.map(RemoteCommand.shellQuote).joined(separator: " ")
                let command = remoteShell([collectorIdentityScript, match, lookupCommand].joined(separator: "\n"))
                data = try CommandRunner.run("/usr/bin/ssh", arguments: host.arguments(command: command),
                                             timeout: 5, maxBytes: 4096)
                endpoint = host.endpoint
            }
        }

        let target = try JSONDecoder().decode(Target.self, from: data)
        try select(target, clientLabel: label) { command in
            try runRex(command, endpoint: endpoint)
        }
    }

    private nonisolated static func localLookup(_ lookup: [String], python: LocalPythonDiscovery,
                                                standaloneAllowed: Bool) async throws -> Data {
        if let collector = try? installedCollector(), let interpreter = await python.path() {
            return try CommandRunner.run(interpreter, arguments: [collector.path] + lookup, timeout: 5, maxBytes: 4096)
        }
        let standalone = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/wokintosh-agent")
        guard standaloneAllowed, FileManager.default.isExecutableFile(atPath: standalone.path) else {
            throw LookupError.unverified
        }
        return try CommandRunner.run(standalone.path, arguments: lookup, timeout: 5, maxBytes: 4096)
    }

    nonisolated static func pairedCollector(hostID: UUID, localHostID: UUID?, inventory: Data,
                                            probe: @escaping @Sendable (PairedSSH) async -> UUID?) async throws -> PairedCollector {
        let hosts = try JSONDecoder().decode(HostInventory.self, from: inventory).hosts
        let endpoints = Set(hosts.filter { !$0.held }.flatMap { $0.host.endpoints }.compactMap(PairedSSH.init))
        guard endpoints.count <= 12 else { throw LookupError.unverified }
        let matches = await withTaskGroup(of: PairedSSH?.self) { group in
            for endpoint in endpoints {
                group.addTask { await probe(endpoint) == hostID ? endpoint : nil }
            }
            var matches = [PairedCollector]()
            if localHostID == hostID { matches.append(.local) }
            for await match in group {
                if let match { matches.append(.remote(match)) }
            }
            return matches
        }
        guard matches.count == 1, let match = matches.first else { throw LookupError.unverified }
        return match
    }

    private nonisolated static func localHostID() -> UUID? {
        guard let data = try? CommandRunner.run("/bin/sh", arguments: ["-c", readCollectorID],
                                                timeout: 1, maxBytes: 1024) else { return nil }
        return collectorID(data)
    }

    private nonisolated static func collectorID(_ data: Data) -> UUID? {
        UUID(uuidString: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private nonisolated static func remoteShell(_ script: String) -> String {
        "/bin/sh -c " + RemoteCommand.shellQuote(script)
    }

    // Same per-user identity as the collector. Reading it never initializes a collector.
    private nonisolated static let collectorIdentityScript = """
        case "$(/usr/bin/uname -s)" in
            Darwin) identity_file="$HOME/Library/Application Support/Wokintosh/collector/host-id" ;;
            Linux) identity_file="${XDG_STATE_HOME-$HOME/.local/state}/wokintosh/host-id" ;;
            *) exit 1 ;;
        esac
        [ -f "$identity_file" ] || exit 1
        """
    private nonisolated static let readCollectorID = collectorIdentityScript + "\n" + #"exec /bin/cat "$identity_file""#

    enum PairedCollector: Equatable, Sendable {
        case local
        case remote(PairedSSH)
    }

    struct PairedSSH: Hashable, Sendable {
        let endpoint: String
        private let destination: String
        private let port: Int?

        init?(_ endpoint: String) {
            guard endpoint.utf8.count <= 275, let parts = URLComponents(string: endpoint),
                  parts.scheme == "ssh", let host = parts.host, parts.password == nil,
                  parts.path.isEmpty, parts.query == nil, parts.fragment == nil,
                  parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
            let destination = (parts.user.map { $0 + "@" } ?? "") + host
            guard RemoteCommand.isValidDestination(destination),
                  endpoint == "ssh://" + RemoteCommand.scpDestination(destination) + (parts.port.map { ":" + String($0) } ?? "") else {
                return nil
            }
            self.endpoint = endpoint
            self.destination = destination
            self.port = parts.port
        }

        func arguments(command: String) -> [String] {
            (port.map { ["-p", String($0)] } ?? []) + RemoteCommand.sshArguments(destination: destination, command: command)
        }
    }

    private struct HostInventory: Decodable {
        struct Entry: Decodable {
            struct Host: Decodable { let endpoints: [String] }
            let held: Bool
            let host: Host
        }
        let hosts: [Entry]
    }

    private struct RexServer: Decodable {
        let endpoint: String
        let hostID: String
        private enum CodingKeys: String, CodingKey { case endpoint, hostID = "host_id" }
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
