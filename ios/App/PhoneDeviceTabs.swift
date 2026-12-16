import FleetBridgeCore
import SwiftUI

struct PhoneSystemTab: View {
    let snapshot: PhoneDeviceWidgetSnapshot
    let paired: Bool
    let refresh: () async -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let sources = snapshot.feed?.systems, !sources.isEmpty {
            GeometryReader { geometry in
                let crowded = sources.count > 1 || sources.contains { $0.drives.count > 2 }
                let compact = crowded && !typeSize.isAccessibilitySize &&
                    (geometry.size.width < 600 || geometry.size.height < 440)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 285), spacing: 12, alignment: .topLeading)], spacing: 12) {
                        ForEach(sources, id: \.hostID) { source in
                            VStack(alignment: .leading, spacing: compact ? 8 : 12) {
                                DeviceSourceHeader(title: source.name, symbol: "desktopcomputer", observed: source.observedAt,
                                                   offline: snapshot.state == .offline, state: source.state)
                                if compact {
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                        metrics(source, compact: true)
                                    }
                                } else {
                                    metrics(source, compact: false)
                                }
                            }
                            .deviceCard(padding: compact ? 12 : 16)
                        }
                    }
                    .devicePage()
                }
                .refreshable { await refresh() }
            }
        } else {
            DeviceTabEmpty(title: "System", symbol: "desktopcomputer", paired: paired, offline: snapshot.state == .offline)
        }
    }

    @ViewBuilder private func metrics(_ source: DeviceWidgetSystem, compact: Bool) -> some View {
        if let cpu = SystemMetricFraction.cpu(source.cpuPercent) {
            metric("CPU", symbol: "cpu", color: PhonePalette.monitoring, fraction: cpu,
                   value: cpu.formatted(.percent.precision(.fractionLength(0))), compact: compact)
        }
        if let ram = SystemMetricFraction.used(source.memoryUsedBytes, total: source.memoryTotalBytes),
           let used = source.memoryUsedBytes, let total = source.memoryTotalBytes {
            metric("RAM", symbol: "memorychip", color: PhonePalette.purple, fraction: ram,
                   value: "\(bytes(used)) of \(bytes(total))", compact: compact)
        }
        ForEach(source.drives.indices, id: \.self) { index in
            let drive = source.drives[index]
            metric(drive.name, symbol: "internaldrive", color: PhonePalette.working,
                   fraction: SystemMetricFraction.driveUsed(free: drive.freeBytes, total: drive.totalBytes),
                   value: drive.freeBytes.map { "\(bytes($0)) free" } ?? "—", compact: compact)
        }
    }

    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .decimal)
    }

    private func metric(_ title: String, symbol: String, color: Color, fraction: Double?, value: String,
                        compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            let label = Label(title, systemImage: symbol).foregroundStyle(color)
            let reading = Text(value).monospacedDigit().foregroundStyle(PhonePalette.secondary)
            if compact {
                VStack(alignment: .leading, spacing: 2) {
                    label.font(.caption.weight(.semibold)).lineLimit(1)
                    reading.font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        label.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        reading.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) { label; reading }
                }
                .font(.subheadline)
            }
            if let fraction { ProgressView(value: fraction).tint(color).accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PhoneNowPlayingTab: View {
    let snapshot: PhoneDeviceWidgetSnapshot
    let paired: Bool
    let performing: Bool
    let refresh: () async -> Void
    let control: (PhoneMusicPlaybackReceipt) async -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let sources = snapshot.feed?.music, !sources.isEmpty {
            GeometryReader { geometry in
                let pageWidth = max(0, min(geometry.size.width, 940) - 32)
                let columnCount = sources.count > 1 && pageWidth >= 640 && !typeSize.isAccessibilitySize ? 2 : 1
                let cardWidth = (pageWidth - CGFloat(columnCount - 1) * 12) / CGFloat(columnCount)
                let sideBySide = columnCount == 1 && cardWidth >= 570 && !typeSize.isAccessibilitySize
                let artworkSide = max(0, sideBySide ? min((cardWidth - 56) * 0.54, 440, geometry.size.height * 0.86)
                                      : min(cardWidth - 32, sources.count == 1 ? 320 : 260))
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                             count: columnCount), spacing: 12) {
                        ForEach(sources, id: \.hostID) { source in
                            musicCard(source, artworkSide: artworkSide, sideBySide: sideBySide)
                        }
                    }
                    .devicePage()
                }
                .refreshable { await refresh() }
            }
        } else {
            DeviceTabEmpty(title: "Now Playing", symbol: "music.note", paired: paired, offline: snapshot.state == .offline)
        }
    }

    private func musicCard(_ source: DeviceWidgetMusic, artworkSide: CGFloat, sideBySide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceSourceHeader(title: source.name, symbol: "music.note", observed: source.observedAt,
                               offline: snapshot.state == .offline, state: source.state)
            if !source.title.isEmpty {
                let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
                layout {
                    MusicArtwork(data: source.artwork, side: artworkSide)
                    trackDetails(source)
                }
            } else if source.state == .ready {
                Text("Nothing playing").foregroundStyle(PhonePalette.secondary)
            }
        }
        .deviceCard()
    }

    private func trackDetails(_ source: DeviceWidgetMusic) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(source.title).font(.title2.weight(.semibold))
                if !source.artist.isEmpty { Text(source.artist).font(.headline) }
                if !source.album.isEmpty { Text(source.album).font(.subheadline).foregroundStyle(PhonePalette.secondary) }
            }
            if let progress = PhoneDeviceWidgetPresentation.progress(for: source, connection: snapshot.state) {
                TimelineView(.periodic(from: .now, by: source.isPlaying ? 1 : 60)) { clock in
                    let elapsed = progress.elapsed(at: clock.date)
                    VStack(spacing: 3) {
                        ProgressView(value: elapsed, total: progress.duration).tint(PhonePalette.purple)
                        HStack {
                            Text(clockText(elapsed))
                            Spacer()
                            Text(clockText(progress.duration))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(PhonePalette.secondary)
                    }
                }
            }
            let at = Date()
            let actions: [NowPlayingAction] = [.previous, source.isPlaying ? .pause : .play, .next]
            let receipts = actions.compactMap { snapshot.playbackReceipt(for: source, action: $0, at: at) }
            if !receipts.isEmpty {
                HStack(spacing: 8) {
                    ForEach(receipts, id: \.action) { receipt in
                        Button {
                            Task { await control(receipt) }
                        } label: {
                            let action = playbackLabel(receipt.action)
                            Image(systemName: action.symbol).frame(maxWidth: .infinity, minHeight: 34)
                                .accessibilityLabel(action.title)
                        }
                        .buttonStyle(.bordered)
                        .disabled(performing)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func clockText(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    private func playbackLabel(_ action: NowPlayingAction) -> (symbol: String, title: String) {
        switch action {
        case .previous: return ("backward.end.fill", "Previous track")
        case .play: return ("play.fill", "Play")
        case .pause: return ("pause.fill", "Pause")
        case .next: return ("forward.end.fill", "Next track")
        }
    }
}

private struct MusicArtwork: View {
    let data: Data?
    let side: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: Thumbnail?

    private struct Request: Equatable, Sendable {
        let data: Data?
        let maximumPixels: Int
    }

    private struct Thumbnail {
        let request: Request
        let image: CGImage
    }

    var body: some View {
        let request = Request(data: data, maximumPixels: max(64, Int((side * displayScale + 63) / 64) * 64))
        Group {
            if let thumbnail, thumbnail.request.data == request.data {
                Image(decorative: thumbnail.image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(PhonePalette.purple)
            }
        }
        .frame(width: side, height: side)
        .background(PhonePalette.control, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
        .task(id: request) {
            guard let data = request.data else {
                thumbnail = nil
                return
            }
            let image = await Task.detached(priority: .utility) {
                PhoneDeviceWidgetArtwork.thumbnail(data, maxPixelSize: request.maximumPixels)
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = image.map { Thumbnail(request: request, image: $0) }
        }
    }
}

private struct DeviceSourceHeader: View {
    let title: String
    let symbol: String
    let observed: Date?
    let offline: Bool
    let state: RemoteSourceState

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: symbol).font(.headline)
            Spacer(minLength: 4)
            Text(status).font(.caption).foregroundStyle(offline || state == .stale ? PhonePalette.attention : PhonePalette.secondary)
        }
    }

    private var status: String {
        if offline || state == .offline { return "Offline" }
        switch state {
        case .notShared: return "Sharing off"
        case .unavailable: return "Unavailable"
        case .stale: return "Stale"
        case .ready: return observed.map { "As of \($0.formatted(date: .omitted, time: .shortened))" } ?? "Waiting for data"
        case .offline: return "Offline"
        }
    }
}

private struct DeviceTabEmpty: View {
    let title: String
    let symbol: String
    let paired: Bool
    let offline: Bool

    var body: some View {
        ContentUnavailableView {
            Label(offline ? "FleetBridge Offline" : paired ? "No Shared \(title) Sources" : "Connect to FleetBridge", systemImage: symbol)
        } description: {
            Text(paired ? "Shared sources are managed on your publishing Mac." : "Pair this device in Settings.")
        }
    }
}

private extension View {
    func deviceCard(padding: CGFloat = 16) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(PhonePalette.paper, in: RoundedRectangle(cornerRadius: 12)).privacySensitive()
    }

    func devicePage() -> some View {
        padding(16).frame(maxWidth: 940).frame(maxWidth: .infinity)
    }
}
