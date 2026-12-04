import Darwin
import FleetBridgeCore
import FleetBridgeMacTransport
import Foundation

/// A deep link addresses a row within the exact fleet and list that supplied it.
struct DesktopAgentLink: Equatable {
    let publisherID: UUID
    let listID: UUID
    let rowID: String

    init(publisherID: UUID, listID: UUID, rowID: String) {
        self.publisherID = publisherID
        self.listID = listID
        self.rowID = rowID
    }

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "commandore-mac", components.host == "agent",
              components.path.isEmpty, components.port == nil, components.user == nil,
              components.password == nil, components.fragment == nil,
              let parameters = components.queryItems, parameters.count == 3,
              Set(parameters.map(\.name)) == ["fleet", "list", "row"],
              let publisher = parameters.first(where: { $0.name == "fleet" })?.value.flatMap(UUID.init(uuidString:)),
              let list = parameters.first(where: { $0.name == "list" })?.value.flatMap(UUID.init(uuidString:)),
              let row = parameters.first(where: { $0.name == "row" })?.value,
              !row.isEmpty, row.utf8.count <= 2160, row.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        self.init(publisherID: publisher, listID: list, rowID: row)
    }

    var url: URL {
        var parts = URLComponents()
        parts.scheme = "commandore-mac"
        parts.host = "agent"
        parts.queryItems = [URLQueryItem(name: "fleet", value: publisherID.uuidString),
                            URLQueryItem(name: "list", value: listID.uuidString),
                            URLQueryItem(name: "row", value: rowID)]
        return parts.url!
    }
}

struct DesktopWidgetSnapshot: Codable, Sendable {
    let publisherID: UUID
    let listID: UUID
    let name: String
    let rows: [PublishedAgentRow]
    let totalCount: Int
    let observedAt: Date?
    let cachedAt: Date
    let offline: Bool

    func link(for row: PublishedAgentRow) -> DesktopAgentLink {
        DesktopAgentLink(publisherID: publisherID, listID: listID, rowID: row.id)
    }

    func review(for row: PublishedAgentRow, at now: Date) -> AgentControlCommand? {
        guard !offline, abs(now.timeIntervalSince(cachedAt)) < 20, row.connected, row.completionPending,
              let controls = row.controls, controls.allowed.contains(.reviewDone) else { return nil }
        var command = AgentControlCommand(publisherID: publisherID, widgetID: listID, rowID: row.id,
                                          action: .reviewDone, revision: controls.revision)
        command.issuedAt = now
        return command
    }

    fileprivate var isValid: Bool {
        rows.count <= 12 && rows.allSatisfy(\.isValid) && totalCount >= rows.count
            && name.utf8.count <= 720
    }

    /// Feed poll timestamps change even when the visible content has not.
    func hasSamePresentation(as other: Self) -> Bool {
        publisherID == other.publisherID && listID == other.listID && name == other.name
            && totalCount == other.totalCount && offline == other.offline
            && rows.map(Self.presentation) == other.rows.map(Self.presentation)
    }

    private static func presentation(_ row: PublishedAgentRow) -> RowPresentation {
        RowPresentation(id: row.id, title: row.session.title, host: row.hostName,
                        state: row.session.state, connected: row.connected,
                        monitoring: row.session.isMonitoring, pending: row.completionPending,
                        canReview: row.controls?.allowed.contains(.reviewDone) == true)
    }

    private struct RowPresentation: Equatable {
        let id: String
        let title: String
        let host: String
        let state: AgentState
        let connected: Bool
        let monitoring: Bool
        let pending: Bool
        let canReview: Bool
    }
}

/// The sandboxed widget reads an app-group snapshot and only submits bounded review receipts.
/// FleetBridge's administration token and the pairing credential stay in the app.
struct DesktopWidgetExchange: Sendable {
    static let kind = "dev.commandore.macos.agents"
    let directory: URL
    private var snapshotFile: URL { directory.appendingPathComponent("snapshot.json") }
    private var requests: URL { directory.appendingPathComponent("requests", isDirectory: true) }
    private var responses: URL { directory.appendingPathComponent("responses", isDirectory: true) }

    static func live(bundle: Bundle = .main) -> Self? {
        guard let group = bundle.object(forInfoDictionaryKey: "CommandoreWidgetAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return Self(directory: container.appendingPathComponent("AgentsWidget", isDirectory: true))
    }

    func read() throws -> DesktopWidgetSnapshot? {
        guard let bytes = try ServicePrivateFiles.read(snapshotFile, maximumBytes: 256 * 1024) else { return nil }
        let value = try JSONDecoder().decode(DesktopWidgetSnapshot.self, from: bytes)
        guard value.isValid else { throw FleetBridgeError.invalid }
        return value
    }

    func write(_ value: DesktopWidgetSnapshot?) throws {
        guard let value else {
            if FileManager.default.fileExists(atPath: snapshotFile.path) {
                try FileManager.default.removeItem(at: snapshotFile)
            }
            return
        }
        guard value.isValid else { throw FleetBridgeError.invalid }
        try ServicePrivateFiles.write(JSONEncoder().encode(value), to: snapshotFile, maximumBytes: 256 * 1024)
    }

    func submit(_ command: AgentControlCommand) throws {
        guard command.action == .reviewDone, command.isValid else { throw AgentControlError.invalid }
        try ServicePrivateFiles.write(command.encoded(), to: file(for: command.id, in: requests),
                                      maximumBytes: 16384)
    }

    func watchRequests(_ changed: @escaping @Sendable () -> Void) throws -> any DispatchSourceFileSystemObject {
        try ServicePrivateFiles.prepareDirectory(requests)
        let descriptor = open(requests.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw FleetBridgeError.unavailable }
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        watcher.setEventHandler(handler: changed)
        watcher.setCancelHandler { close(descriptor) }
        watcher.resume()
        return watcher
    }

    func pending(at now: Date) throws -> [AgentControlCommand] {
        try ServicePrivateFiles.prepareDirectory(requests)
        let files = try FileManager.default.contentsOfDirectory(at: requests, includingPropertiesForKeys: nil)
        return files.prefix(32).compactMap { url in
            guard url.pathExtension == "json",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            guard let bytes = try? ServicePrivateFiles.read(url, maximumBytes: 16384),
                  let command = try? AgentControlCommand.decode(bytes),
                  id == command.id, command.action == .reviewDone, command.isValid,
                  abs(now.timeIntervalSince(command.issuedAt)) < 12 else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return command
        }.sorted { $0.issuedAt < $1.issuedAt }
    }

    func complete(_ id: UUID, success: Bool) throws {
        try cancel(id)
        try ServicePrivateFiles.write(Data([success ? 1 : 0]), to: file(for: id, in: responses), maximumBytes: 1)
    }

    func result(for id: UUID) throws -> Bool? {
        let path = file(for: id, in: responses)
        guard let result = try ServicePrivateFiles.read(path, maximumBytes: 1) else { return nil }
        try? FileManager.default.removeItem(at: path)
        return result.first == 1
    }

    func cancel(_ id: UUID) throws {
        let request = file(for: id, in: requests)
        if FileManager.default.fileExists(atPath: request.path) {
            try FileManager.default.removeItem(at: request)
        }
    }

    func removeExpiredResponses(at now: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(at: responses, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in files where url.pathExtension == "json" {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = values.contentModificationDate, now.timeIntervalSince(modified) > 60 else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func file(for id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }
}
