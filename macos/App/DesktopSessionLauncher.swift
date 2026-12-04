import FleetBridgeCore
import Foundation

enum DesktopOpenPreference: String { case native, rex }
enum DesktopOpenResult: Equatable { case native, rex, nativeFallback, unavailable }

enum DesktopRexSource: Equatable, Sendable {
    case local
    case remote(RemoteHost)

    static func resolve(_ row: PublishedAgentRow, in snapshot: FleetBridgeSnapshot) -> Self? {
        let session = row.session
        guard row.connected, !session.isHelper, session.parentId == nil,
              ["claude", "codex", "antigravity"].contains(session.provider),
              UUID(uuidString: session.id) != nil else { return nil }

        let feeds = snapshot.state.feeds.filter { $0.value.connected && $0.value.snapshot?.host.id == row.hostID }
        guard feeds.count == 1, let (key, feed) = feeds.first,
              feed.snapshot?.sessions.contains(where: {
                  $0.id == session.id && $0.provider == session.provider && !$0.isHelper && $0.parentId == nil
              }) == true else { return nil }
        if key == "local" { return .local }

        guard let host = snapshot.state.configuration.machines.first(where: { $0.enabled && $0.id.uuidString == key }),
              RemoteCommand.isValidDestination(host.destination),
              RemoteCommand.isValidCollectorPath(host.collectorPath) else { return nil }
        return .remote(host)
    }
}

@MainActor struct DesktopSessionLauncher {
    let openRex: (PublishedAgentRow, FleetBridgeSnapshot, String) async -> Bool
    let openURL: (URL) -> Bool
    let openApp: (String) async -> Bool

    func open(_ row: PublishedAgentRow, prefer: DesktopOpenPreference,
              snapshot: FleetBridgeSnapshot?, clientLabel: String) async -> DesktopOpenResult {
        if prefer == .rex, let snapshot, await openRex(row, snapshot, clientLabel) { return .rex }
        let result: DesktopOpenResult = prefer == .rex ? .nativeFallback : .native

        let target = row.session.openURLs?.macOS
        for url in [target?.url, target?.fallbackURL].compactMap({ $0 }) {
            if openURL(url) { return result }
        }
        let appID: String?
        switch AgentProvider(rawValue: row.session.provider) {
        case .codex: appID = "com.openai.codex"
        case .claude: appID = "com.anthropic.claudefordesktop"
        case .antigravity, .opencode, nil: appID = nil
        }
        if let appID, await openApp(appID) { return result }
        return .unavailable
    }
}
