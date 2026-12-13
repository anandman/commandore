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

    static func progress(for source: DeviceWidgetMusic, connection: PhoneConnectionState) -> DevicePlaybackProgress? {
        guard let position = source.position, let duration = source.duration,
              position.isFinite, duration.isFinite, duration > 0, (0...duration).contains(position) else { return nil }
        let interval: ClosedRange<Date>?
        if connection == .current, source.state == .ready, source.isPlaying, let observedAt = source.observedAt {
            let start = observedAt.addingTimeInterval(-position)
            interval = start...start.addingTimeInterval(duration)
        } else {
            interval = nil
        }
        return DevicePlaybackProgress(position: position, duration: duration, interval: interval)
    }

    static func refreshDate(kind: PhoneDeviceWidgetKind, music: DeviceWidgetMusic?,
                            progress: DevicePlaybackProgress?, at now: Date) -> Date {
        if kind == .system { return now.addingTimeInterval(900) }
        guard music?.state == .ready, music?.isPlaying == true else { return now.addingTimeInterval(600) }
        guard let end = progress?.interval?.upperBound else { return now.addingTimeInterval(300) }
        // Allow the source to observe the next track and avoid repeated requests for an expired estimate.
        return min(now.addingTimeInterval(480), max(now.addingTimeInterval(30), end.addingTimeInterval(8)))
    }
}

struct DevicePlaybackProgress {
    let position: TimeInterval
    let duration: TimeInterval
    let interval: ClosedRange<Date>?

    func elapsed(at date: Date) -> TimeInterval {
        guard let interval else { return position }
        return min(duration, max(0, date.timeIntervalSince(interval.lowerBound)))
    }
}

enum PhoneDeviceWidgetKind: String, CaseIterable {
    case nowPlaying = "dev.commandore.mobile.now-playing"
    case system = "dev.commandore.mobile.system"
}
