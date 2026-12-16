import FleetBridgeCore
import SwiftUI
import WidgetKit

struct DeviceWidgetView: View {
    let entry: DeviceWidgetEntry

    var body: some View {
        let visible = entry.allowsRendering ? entry : .make(kind: entry.kind, snapshot: .empty, selection: nil, at: entry.date)
        DeviceWidgetContent(entry: visible)
            .containerBackground(for: .widget) { PhonePalette.paper }
            .widgetURL(URL(string: entry.kind == .system ? "commandore://system" : "commandore://now-playing"))
    }
}

private struct DeviceWidgetContent: View {
    let entry: DeviceWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var compact: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }
    private var branded: Bool { renderingMode == .fullColor }
    private var secondary: Color { branded ? PhonePalette.secondary : .secondary }
    private var title: LocalizedStringKey { entry.kind == .nowPlaying ? "Now Playing" : "System" }
    private var symbol: String { entry.kind == .nowPlaying ? "music.note" : "desktopcomputer" }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            header
            if let music = entry.music {
                musicContent(music)
                    .frame(maxHeight: .infinity)
            } else if let system = entry.system {
                SystemWidgetMetrics(source: system, family: family)
                    .frame(maxHeight: .infinity)
            } else {
                Text(emptyMessage).font(.subheadline).foregroundStyle(secondary)
                    .lineLimit(4)
                    .frame(maxHeight: .infinity, alignment: .leading)
            }
            if entry.name != nil { footer }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .privacySensitive(entry.name != nil)
    }

    private var header: some View {
        HStack(spacing: 5) {
            if branded && !compact {
                PhoneRainbowMark().frame(width: 19, height: 16)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(branded ? PhonePalette.purple : .primary)
                    .widgetAccentable().accessibilityHidden(true)
            }
            if compact, let name = entry.name {
                Text(name).lineLimit(1)
                Spacer(minLength: 4)
                if let artworkData = entry.music?.artwork {
                    artwork(artworkData, size: 17)
                }
            } else {
                Text(title).lineLimit(1)
                if let name = entry.name {
                    Spacer(minLength: 4)
                    Text(name).font(.caption).foregroundStyle(secondary).lineLimit(1)
                }
            }
        }
        .font(.caption.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
        .overlay(alignment: .bottom) {
            if branded {
                HStack(spacing: 0) {
                    ForEach(PhonePalette.rainbow.indices, id: \.self) { index in
                        Rectangle().fill(PhonePalette.rainbow[index])
                    }
                    Rectangle().fill(PhonePalette.rule).frame(maxWidth: .infinity)
                }
                .frame(height: 1)
                .offset(y: 3)
                .accessibilityHidden(true)
            }
        }
    }

    private func musicContent(_ source: DeviceWidgetMusic) -> some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 4) {
                    track(source)
                    progressBar
                    playback(source)
                }
            } else if large {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geometry in
                        let cover = min(geometry.size.width, geometry.size.height)
                        artwork(source.artwork, size: cover)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    track(source).fixedSize(horizontal: false, vertical: true)
                    progressBar.fixedSize(horizontal: false, vertical: true)
                    playback(source)
                }
            } else {
                HStack(spacing: 12) {
                    artwork(source.artwork, size: 66)
                    VStack(alignment: .leading, spacing: 5) {
                        track(source)
                        progressBar
                        playback(source)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func track(_ source: DeviceWidgetMusic) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if source.title.isEmpty {
                Text(entry.sourceState == .ready ? "Nothing playing" : "No track available")
                    .font(compact ? .caption.weight(.semibold) : .headline)
                    .lineLimit(2)
            } else {
                Text(source.title)
                    .font(compact ? .caption.weight(.semibold) : (large ? .title2.weight(.semibold) : .headline))
                    .lineLimit(1)
                    .minimumScaleFactor(compact ? 0.82 : 0.85)
                if !source.artist.isEmpty {
                    Text(source.artist)
                        .font(compact ? .caption2 : .subheadline)
                        .foregroundStyle(secondary).lineLimit(1)
                }
                if large, !source.album.isEmpty {
                    Text(source.album).font(.caption).foregroundStyle(secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var progressBar: some View {
        if let progress = entry.progress {
            VStack(spacing: 3) {
                if let interval = progress.interval {
                    ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                } else {
                    ProgressView(value: progress.position, total: progress.duration)
                }
                if large {
                    HStack {
                        if let interval = progress.interval {
                            Text(timerInterval: interval, pauseTime: interval.upperBound, countsDown: false)
                                .multilineTextAlignment(.leading)
                        } else {
                            Text(playbackTime(progress.elapsed(at: entry.date)))
                        }
                        Spacer(minLength: 4)
                        Text(playbackTime(progress.duration))
                    }
                    .font(.caption2.monospacedDigit()).foregroundStyle(secondary)
                }
            }
            .progressViewStyle(.linear)
            .tint(branded ? PhonePalette.purple : .primary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Playback progress")
        }
    }

    private func playbackTime(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    private func artwork(_ data: Data?, size: CGFloat) -> some View {
        Group {
            if let data, let raster = PhoneDeviceWidgetArtwork.thumbnail(data, maxPixelSize: Int(size * 3)) {
                Image(decorative: raster, scale: 1)
                    .resizable().scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: 7)
                    .fill(branded ? PhonePalette.purple.opacity(0.13) : Color.primary.opacity(0.10))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.4, weight: .semibold))
                            .foregroundStyle(branded ? PhonePalette.purple : .primary)
                            .widgetAccentable()
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 5 : 8))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func playback(_ source: DeviceWidgetMusic) -> some View {
        if !entry.playback.isEmpty || (entry.awaitingPlaybackObservation && entry.sourceState == .ready) {
            HStack(spacing: compact ? 4 : 7) {
                control(.previous, icon: "backward.end.fill", title: "Previous track")
                if source.isPlaying {
                    control(.pause, icon: "pause.fill", title: "Pause")
                } else {
                    control(.play, icon: "play.fill", title: "Play")
                }
                control(.next, icon: "forward.end.fill", title: "Next track")
            }
        }
    }

    @ViewBuilder private func control(_ action: NowPlayingAction, icon: String, title: LocalizedStringKey) -> some View {
        let label = Image(systemName: icon)
            .font((large ? Font.body : .footnote).weight(.semibold))
            .frame(minWidth: compact ? 24 : 38, maxWidth: (compact || large) ? .infinity : 46)
            .frame(height: compact ? 24 : (large ? 38 : 28))
            .foregroundStyle(branded ? PhonePalette.purple : .primary)
            .background(branded ? PhonePalette.control : Color.primary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .widgetAccentable()
        if let request = entry.playback[action] {
            Button(intent: PerformMusicPlaybackIntent(request: request)) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
        } else {
            label.opacity(0.5).accessibilityHidden(true)
        }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                if let notice = entry.notice {
                    Text(noticeLabel(notice)).font(.caption2.weight(.medium))
                        .foregroundStyle(branded ? PhonePalette.attention : .primary)
                        .widgetAccentable().lineLimit(1)
                }
                HStack(spacing: 3) {
                    if entry.notice == nil && entry.awaitingPlaybackObservation && entry.sourceState == .ready {
                        Text("Updating…").lineLimit(1)
                    } else {
                        Text(sourceLabel).lineLimit(1)
                    }
                    if let observedAt = entry.observedAt {
                        Text(observedAt, style: .time).lineLimit(1)
                            .accessibilityLabel(observedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .font(.caption2).monospacedDigit()
                .foregroundStyle(entry.sourceState != .ready && branded ? PhonePalette.attention : secondary)
                .accessibilityElement(children: .combine)
            }
            if entry.generation != nil && !entry.sample {
                Spacer(minLength: 2)
                Button(intent: RefreshDeviceWidgetsIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(secondary)
                        .frame(width: 22, height: 17)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh Now Playing and System")
            }
        }
    }

    private var sourceLabel: LocalizedStringKey {
        switch entry.sourceState {
        case .ready: return "As of"
        case .stale: return entry.observedAt == nil ? "Stale" : "Stale ·"
        case .offline: return entry.observedAt == nil ? "Offline" : "Offline ·"
        case .notShared: return "Sharing off"
        case .unavailable: return "Unavailable"
        case nil: return "No reading"
        }
    }

    private var emptyMessage: LocalizedStringKey {
        if entry.connection == .authorizationRequired { return "Pair again in Commandore." }
        if entry.generation == nil { return "Pair with your Mac in Commandore." }
        if entry.connection == .offline { return "Publishing Mac offline." }
        if entry.selection != nil { return "This machine is no longer shared." }
        if entry.hasPublishedSources { return "Choose a Machine in Edit Widget." }
        return "Choose machines to share on your publishing Mac."
    }

    private func noticeLabel(_ notice: PhonePlaybackNotice) -> LocalizedStringKey {
        switch notice {
        case .changed: return "Playback changed"
        case .unavailable: return "Playback unavailable"
        case .unconfirmed: return "Playback not confirmed"
        }
    }
}
