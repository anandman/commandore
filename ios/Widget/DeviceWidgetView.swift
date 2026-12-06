import FleetBridgeCore
import SwiftUI
import WidgetKit

struct DeviceWidgetView: View {
    let entry: DeviceWidgetEntry

    var body: some View {
        let visible = entry.allowsRendering ? entry : .make(kind: entry.kind, snapshot: .empty, selection: nil, at: entry.date)
        DeviceWidgetContent(entry: visible)
            .containerBackground(for: .widget) { PhonePalette.paper }
            .widgetURL(URL(string: "commandore://dashboard"))
    }
}

private struct DeviceWidgetContent: View {
    let entry: DeviceWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var compact: Bool { family == .systemSmall }
    private var branded: Bool { renderingMode == .fullColor }
    private var secondary: Color { branded ? PhonePalette.secondary : .secondary }
    private var title: LocalizedStringKey { entry.kind == .nowPlaying ? "Now Playing" : "System" }
    private var symbol: String { entry.kind == .nowPlaying ? "music.note" : "desktopcomputer" }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            header
            Spacer(minLength: 0)
            if let music = entry.music {
                musicContent(music)
            } else if let system = entry.system {
                SystemWidgetMetrics(source: system, family: family)
            } else {
                Text(emptyMessage).font(.subheadline).foregroundStyle(secondary)
                    .lineLimit(4)
            }
            Spacer(minLength: 0)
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
        let artworkSize: CGFloat = compact ? 30 : (family == .systemLarge ? 108 : 66)
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        artwork(source.artwork, size: artworkSize)
                        track(source)
                    }
                    playback(source)
                }
            } else {
                HStack(spacing: 12) {
                    artwork(source.artwork, size: artworkSize)
                    VStack(alignment: .leading, spacing: 5) {
                        track(source)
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
                    .font(compact ? .caption.weight(.semibold) : (family == .systemLarge ? .title2.weight(.semibold) : .headline))
                    .lineLimit(family == .systemLarge ? 2 : 1)
                if !source.artist.isEmpty {
                    Text(source.artist)
                        .font(compact ? .caption2 : .subheadline)
                        .foregroundStyle(secondary).lineLimit(1)
                }
                if family == .systemLarge, !source.album.isEmpty {
                    Text(source.album).font(.caption).foregroundStyle(secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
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
        if !entry.playback.isEmpty {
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
        if let request = entry.playback[action] {
            Button(intent: PerformMusicPlaybackIntent(request: request)) {
                Image(systemName: icon)
                    .font(.footnote.weight(.semibold))
                    .frame(width: compact ? 32 : 43, height: compact ? 26 : 30)
                    .foregroundStyle(branded ? PhonePalette.purple : .primary)
                    .background(branded ? PhonePalette.control : Color.primary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                    .widgetAccentable()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .invalidatableContent()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let notice = entry.notice {
                Text(noticeLabel(notice)).font(.caption2.weight(.medium))
                    .foregroundStyle(branded ? PhonePalette.attention : .primary)
                    .widgetAccentable().lineLimit(1)
            } else if entry.awaitingPlaybackObservation && entry.sourceState == .ready {
                Text("Updating playback…").font(.caption2).foregroundStyle(secondary).lineLimit(1)
            }
            HStack(spacing: 3) {
                Text(sourceLabel).lineLimit(1)
                if let observedAt = entry.observedAt {
                    Text(observedAt, style: .time).lineLimit(1)
                        .accessibilityLabel(observedAt.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .font(.caption2).monospacedDigit()
            .foregroundStyle(entry.sourceState != .ready && branded ? PhonePalette.attention : secondary)
            .accessibilityElement(children: .combine)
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

private struct SystemWidgetMetrics: View {
    let source: DeviceWidgetSystem
    let family: WidgetFamily
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var branded: Bool { renderingMode == .fullColor }

    var body: some View {
        if family == .systemMedium {
            HStack(spacing: 10) {
                ForEach(metrics) { metric in column(metric) }
            }
        } else if family == .systemLarge && source.drives.count > 1 {
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    rows
                    ForEach(Array(source.drives.dropFirst().prefix(2).enumerated()), id: \.offset) { _, drive in
                        extraDrive(drive)
                    }
                }
                rows
            }
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(spacing: family == .systemSmall ? 4 : 12) {
            ForEach(metrics) { metric in row(metric) }
        }
    }

    private var metrics: [Metric] {
        let drive = PhoneDeviceWidgetPresentation.disk(in: source)
        let cpu = SystemMetricFraction.cpu(source.cpuPercent)
        let ram = SystemMetricFraction.used(source.memoryUsedBytes, total: source.memoryTotalBytes)
        let disk = SystemMetricFraction.driveUsed(free: drive?.freeBytes, total: drive?.totalBytes)
        return [
            Metric(name: "CPU", icon: "cpu", tint: PhonePalette.monitoring, fraction: cpu,
                   reading: cpu.map { $0.formatted(.percent.precision(.fractionLength(0))) }, detail: "utilization"),
            Metric(name: "RAM", icon: "memorychip", tint: PhonePalette.purple, fraction: ram,
                   reading: (ram == nil ? nil : source.memoryUsedBytes).map(bytes), detail: "used"),
            Metric(name: "Disk", icon: "internaldrive", tint: PhonePalette.working, fraction: disk,
                   reading: (disk == nil ? nil : drive?.freeBytes).map(bytes), detail: "free"),
        ]
    }

    private func column(_ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            label(metric)
            Text(metric.reading ?? "—")
                .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            bar(metric)
            Text(metric.reading == nil ? "No reading" : metric.detail)
                .font(.caption2).foregroundStyle(branded ? PhonePalette.secondary : .secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ metric: Metric) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                label(metric)
                Spacer(minLength: 0)
                Text(metric.reading ?? "—").monospacedDigit().lineLimit(1)
                if metric.reading != nil, metric.name != "CPU" {
                    Text(metric.detail).font(.caption2).foregroundStyle(branded ? PhonePalette.secondary : .secondary).lineLimit(1)
                }
            }
            .font(family == .systemSmall ? .caption : .subheadline)
            if family != .systemSmall { bar(metric) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(metric.name))
        .accessibilityValue(Text(metric.reading.map { "\($0) \(metric.detail)" } ?? "No reading"))
    }

    private func extraDrive(_ drive: DeviceWidgetDrive) -> some View {
        HStack(spacing: 5) {
            Text(drive.name).lineLimit(1)
            Spacer(minLength: 0)
            if SystemMetricFraction.driveUsed(free: drive.freeBytes, total: drive.totalBytes) != nil, let free = drive.freeBytes {
                Text("\(bytes(free)) free").monospacedDigit().lineLimit(1)
            } else {
                Text("No reading").lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(branded ? PhonePalette.secondary : .secondary)
        .accessibilityElement(children: .combine)
    }

    private func label(_ metric: Metric) -> some View {
        Label {
            Text(metric.name).lineLimit(1)
        } icon: {
            Image(systemName: metric.icon)
                .foregroundStyle(branded ? metric.tint : .primary)
                .widgetAccentable()
                .accessibilityHidden(true)
        }
        .font(.caption.weight(.semibold))
    }

    private func bar(_ metric: Metric) -> some View {
        GeometryReader { geometry in
            Capsule().fill(branded ? PhonePalette.rule : Color.primary.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule().fill(branded ? metric.tint : Color.primary)
                        .frame(width: geometry.size.width * (metric.fraction ?? 0))
                        .widgetAccentable()
                }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .decimal)
    }

    private struct Metric: Identifiable {
        let name: String
        let icon: String
        let tint: Color
        let fraction: Double?
        let reading: String?
        let detail: String
        var id: String { name }
    }
}
