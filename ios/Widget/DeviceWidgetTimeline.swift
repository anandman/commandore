import FleetBridgeCore
import SwiftUI
import WidgetKit

struct DeviceWidgetEntry: TimelineEntry {
    var date: Date
    let kind: PhoneDeviceWidgetKind
    let generation: UUID?
    let connection: PhoneConnectionState
    let selection: String?
    let hasPublishedSources: Bool
    let music: DeviceWidgetMusic?
    let system: DeviceWidgetSystem?
    let playback: [NowPlayingAction: String]
    let notice: PhonePlaybackNotice?
    let awaitingPlaybackObservation: Bool
    var sample = false

    var name: String? { music?.name ?? system?.name }
    var observedAt: Date? { music?.observedAt ?? system?.observedAt }
    var progress: DevicePlaybackProgress? {
        music.flatMap { PhoneDeviceWidgetPresentation.progress(for: $0, connection: connection) }
    }
    var sourceState: RemoteSourceState? {
        guard let state = music?.state ?? system?.state else { return nil }
        return PhoneDeviceWidgetPresentation.sourceState(state, connection: connection, observedAt: observedAt,
                                                         at: date, freshness: NativeSourcePresentation.freshnessInterval)
    }

    var allowsRendering: Bool {
        guard !sample, let generation else { return true }
        return (try? PhoneDeviceWidgetRepository.live().allowsRendering(generation: generation)) == true
    }

    static func make(kind: PhoneDeviceWidgetKind, snapshot: PhoneDeviceWidgetSnapshot, selection: String?,
                     at now: Date) -> Self {
        let feed = snapshot.feed
        let music = kind == .nowPlaying ? DeviceWidgetHostID.music(selection, in: feed) : nil
        let system = kind == .system ? DeviceWidgetHostID.system(selection, in: feed) : nil

        var playback: [NowPlayingAction: String] = [:]
        if let music {
            for action in NowPlayingAction.allCases {
                guard let receipt = snapshot.playbackReceipt(for: music, action: action, at: now),
                      let data = try? JSONEncoder().encode(receipt) else { continue }
                playback[action] = String(data: data, encoding: .utf8)
            }
        }

        return Self(date: now, kind: kind, generation: snapshot.generation, connection: snapshot.state, selection: selection,
                    hasPublishedSources: kind == .nowPlaying ? feed?.music.isEmpty == false : feed?.systems.isEmpty == false,
                    music: music, system: system, playback: playback,
                    notice: music.flatMap { source in
                        feed.flatMap { snapshot.playbackNotice(publisherID: $0.publisherID, hostID: source.hostID, at: now) }
                    }, awaitingPlaybackObservation: music.map { snapshot.awaitingPlaybackObservation(for: $0) } ?? false)
    }

    static func example(kind: PhoneDeviceWidgetKind, at now: Date = Date()) -> Self {
        let id = UUID()
        let music = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: now, state: .ready,
                                      title: "Blue Hours", artist: "Juniper Lane", album: "Evening Light",
                                      isPlaying: true, position: 80, duration: 238)
        let system = DeviceWidgetSystem(hostID: "local", name: "Studio", observedAt: now, state: .ready, cpuPercent: 24,
                                        memoryUsedBytes: 13_000_000_000, memoryTotalBytes: 32_000_000_000,
                                        drives: [DeviceWidgetDrive(name: "Startup disk", freeBytes: 238_000_000_000, totalBytes: 1_000_000_000_000),
                                                 DeviceWidgetDrive(name: "Archive", freeBytes: 1_440_000_000_000, totalBytes: 2_000_000_000_000)])
        let snapshot = PhoneDeviceWidgetSnapshot(generation: nil, state: .current,
                                                 feed: DeviceWidgetFeed(publisherID: id, generatedAt: now, music: [music], systems: [system]))
        var example = make(kind: kind, snapshot: snapshot, selection: DeviceWidgetHostID.make(publisherID: id, hostID: "local"), at: now)
        example.sample = true
        return example
    }
}

struct DeviceWidgetTimelineProvider<Configuration: DeviceWidgetConfiguration>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DeviceWidgetEntry { .example(kind: Configuration.kind) }

    func snapshot(for configuration: Configuration, in context: Context) async -> DeviceWidgetEntry {
        if context.isPreview { return .example(kind: Configuration.kind) }
        let snapshot = (try? PhoneDeviceWidgetRepository.live().snapshot()) ?? .empty
        return .make(kind: Configuration.kind, snapshot: snapshot, selection: configuration.selectedHostID, at: Date())
    }

    func timeline(for configuration: Configuration, in context: Context) async -> Timeline<DeviceWidgetEntry> {
        let repository = try? PhoneDeviceWidgetRepository.live()
        let recentPlayback = Configuration.kind == .nowPlaying ? configuration.selectedHostID : nil
        let snapshot = (try? await repository?.refresh(reusingRecentFeed: true, preferringRecentPlaybackFor: recentPlayback))
            ?? (try? repository?.snapshot()) ?? .empty
        if snapshot.revokedPairing { WidgetCenter.shared.reloadAllTimelines() }
        if #available(iOS 26.0, *) { await PhoneWidgetRefresh.live()?.renewIfNeeded() }
        let now = Date()
        let entry = DeviceWidgetEntry.make(kind: Configuration.kind, snapshot: snapshot, selection: configuration.selectedHostID, at: now)
        let refresh = entry.awaitingPlaybackObservation && entry.sourceState == .ready
            ? now.addingTimeInterval(15)
            : PhoneDeviceWidgetPresentation.refreshDate(kind: entry.kind, music: entry.music, progress: entry.progress, at: now)
        var dates = Set<Date>()
        if let observedAt = entry.observedAt {
            if entry.sourceState == .ready {
                dates.insert(observedAt.addingTimeInterval(NativeSourcePresentation.freshnessInterval + 1))
            }
            if !entry.playback.isEmpty {
                dates.insert(observedAt.addingTimeInterval(PhoneMusicPlaybackReceipt.maximumAge + 1))
            }
        }

        let entries = [entry] + dates.filter { $0 > now && $0 < refresh }.sorted().map { date in
            DeviceWidgetEntry.make(kind: Configuration.kind, snapshot: snapshot, selection: configuration.selectedHostID, at: date)
        }
        return Timeline(entries: entries, policy: .after(refresh))
    }
}

struct CommandoreNowPlayingWidget: SwiftUI.Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PhoneDeviceWidgetKind.nowPlaying.rawValue, intent: SelectMusicWidgetHost.self,
                               provider: DeviceWidgetTimelineProvider<SelectMusicWidgetHost>()) { entry in
            DeviceWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("See what’s playing on a machine you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CommandoreSystemWidget: SwiftUI.Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PhoneDeviceWidgetKind.system.rawValue, intent: SelectSystemWidgetHost.self,
                               provider: DeviceWidgetTimelineProvider<SelectSystemWidgetHost>()) { entry in
            DeviceWidgetView(entry: entry)
        }
        .configurationDisplayName("System")
        .description("Follow CPU, RAM and disk space on a machine you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CommandoreWidgetBundle: WidgetBundle {
    var body: some SwiftUI.Widget {
        CommandoreAgentWidget()
        CommandoreNowPlayingWidget()
        CommandoreSystemWidget()
        CommandoreUsageWidget()
        CommandoreGiteaWidget()
    }
}

@available(iOS 26.0, *)
private struct RefreshableWidget<Content: SwiftUI.Widget>: SwiftUI.Widget {
    var body: some WidgetConfiguration { Content().body.pushHandler(CommandoreWidgetPushHandler.self) }
}

@available(iOS 26.0, *)
private struct CommandorePushWidgetBundle: WidgetBundle {
    var body: some SwiftUI.Widget {
        RefreshableWidget<CommandoreAgentWidget>()
        RefreshableWidget<CommandoreNowPlayingWidget>()
        RefreshableWidget<CommandoreSystemWidget>()
        CommandoreUsageWidget()
        CommandoreGiteaWidget()
    }
}

@main struct CommandoreWidgetEntryPoint {
    @MainActor static func main() {
        if #available(iOS 26.0, *), PhoneWidgetRefresh.environment != nil {
            CommandorePushWidgetBundle.main()
        } else {
            CommandoreWidgetBundle.main()
        }
    }
}
