import FleetBridgeCore
import Foundation

enum DeviceWidgetHostID {
    static func make(publisherID: UUID, hostID: String) -> String {
        publisherID.uuidString + "/" + hostID
    }

    static func music(_ selection: String?, in feed: DeviceWidgetFeed?) -> DeviceWidgetMusic? {
        guard let selection, let feed else { return nil }
        return feed.music.first { make(publisherID: feed.publisherID, hostID: $0.hostID) == selection }
    }

    static func system(_ selection: String?, in feed: DeviceWidgetFeed?) -> DeviceWidgetSystem? {
        guard let selection, let feed else { return nil }
        return feed.systems.first { make(publisherID: feed.publisherID, hostID: $0.hostID) == selection }
    }
}

enum PhoneDeviceWidgetPresentation {
    static func disk(in source: DeviceWidgetSystem) -> DeviceWidgetDrive? {
        source.drives.first
    }

    static func sourceState(_ state: RemoteSourceState, connection: PhoneConnectionState,
                            observedAt: Date?, at now: Date, freshness: TimeInterval) -> RemoteSourceState {
        if connection == .offline || state == .offline { return .offline }
        guard state == .ready else { return state }
        guard let observedAt, (-30...freshness).contains(now.timeIntervalSince(observedAt)) else { return .stale }
        return .ready
    }

    static func controlID(for source: DeviceWidgetMusic, connection: PhoneConnectionState, at now: Date) -> String? {
        guard connection == .current,
              sourceState(source.state, connection: connection, observedAt: source.observedAt,
                          at: now, freshness: NativeSourcePresentation.freshnessInterval) == .ready,
              FleetMusicCommand.validControlID(source.controlID) else { return nil }
        return source.controlID
    }

    static func canPerform(_ action: NowPlayingAction, on source: DeviceWidgetMusic) -> Bool {
        switch action {
        case .play: return !source.isPlaying
        case .pause: return source.isPlaying
        case .previous, .next: return true
        }
    }
}

enum PhoneDeviceWidgetKind: String, CaseIterable {
    case nowPlaying = "dev.commandore.mobile.now-playing"
    case system = "dev.commandore.mobile.system"
}
