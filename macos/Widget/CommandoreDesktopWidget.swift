import AppIntents
import FleetBridgeCore
import SwiftUI
import WidgetKit

private struct ReviewDesktopAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Review Done"
    static var openAppWhenRun = false

    @Parameter(title: "Review receipt") var receipt: String

    init() {}
    init(command: AgentControlCommand) {
        receipt = (try? command.encoded()).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func perform() async throws -> some IntentResult {
        let incoming = try AgentControlCommand.decode(Data(receipt.utf8))
        guard incoming.action == .reviewDone, let exchange = DesktopWidgetExchange.live(),
              let snapshot = try exchange.read(), snapshot.publisherID == incoming.publisherID,
              snapshot.listID == incoming.widgetID,
              let row = snapshot.rows.first(where: { $0.id == incoming.rowID }),
              let command = snapshot.review(for: row, at: Date()), command.revision == incoming.revision else {
            throw DesktopWidgetReviewError.stale
        }
        try exchange.submit(command)
        defer { try? exchange.cancel(command.id) }
        for _ in 0..<36 {
            if let completed = try exchange.result(for: command.id) {
                if completed { return .result() }
                throw AgentControlError.unconfirmed
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw AgentControlError.unconfirmed
    }
}

private enum DesktopWidgetReviewError: LocalizedError {
    case stale
    var errorDescription: String? { "Open Commandore to refresh this widget and review the agent." }
}

private struct DesktopAgentsEntry: TimelineEntry {
    let date: Date
    let snapshot: DesktopWidgetSnapshot?
    var preview = false

    static var sample: Self {
        let now = Date()
        let feed = PhoneFixtures.feed(at: now, includeControls: true)
        let widget = feed.widgets.first
        return DesktopAgentsEntry(date: now, snapshot: widget.flatMap { widget in
            widget.agents.map {
                DesktopWidgetSnapshot(publisherID: feed.publisherID, listID: widget.id, name: widget.name,
                                      rows: Array($0.rows.prefix(12)), totalCount: $0.totalCount,
                                      observedAt: $0.asOf, cachedAt: now, offline: false)
            }
        }, preview: true)
    }
}

private struct DesktopAgentsTimeline: TimelineProvider {
    func placeholder(in context: Context) -> DesktopAgentsEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (DesktopAgentsEntry) -> Void) {
        completion(context.isPreview ? .sample : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DesktopAgentsEntry>) -> Void) {
        let entry = current()
        completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(15 * 60))))
    }

    private func current() -> DesktopAgentsEntry {
        DesktopAgentsEntry(date: Date(), snapshot: try? DesktopWidgetExchange.live()?.read())
    }
}

private struct DesktopAgentsWidgetView: View {
    let entry: DesktopAgentsEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                content(snapshot)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Commandore Agents", systemImage: "terminal").font(.headline)
                    Text("Open Commandore to choose a fleet.").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .widgetURL(URL(string: "commandore-mac://dashboard"))
        .containerBackground(for: .widget) { PhonePalette.paper }
    }

    private func content(_ snapshot: DesktopWidgetSnapshot) -> some View {
        let visible = Array(snapshot.rows.prefix(family == .systemLarge ? 8 : 3))
        let stale = snapshot.observedAt.map { entry.date.timeIntervalSince($0) > 1800 || $0.timeIntervalSince(entry.date) > 60 } ?? false
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if rendering == .fullColor {
                    PhoneRainbowMark().frame(width: 19, height: 17)
                } else {
                    Image(systemName: "terminal").font(.caption.weight(.semibold)).widgetAccentable()
                }
                Text(snapshot.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            Rectangle().fill(.quaternary).frame(height: 1)
                .overlay(alignment: .leading) {
                    if rendering == .fullColor {
                        HStack(spacing: 0) {
                            ForEach(PhonePalette.rainbow.indices, id: \.self) { index in
                                Rectangle().fill(PhonePalette.rainbow[index])
                            }
                        }
                        .frame(width: 42, height: 1)
                    }
                }
                .accessibilityHidden(true)
            if visible.isEmpty {
                Text("No active sessions").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(visible) { row in
                session(row, snapshot: snapshot)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(timestamp(snapshot, stale: stale))
                    .foregroundStyle(snapshot.offline || stale ? PhonePalette.attention : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                let hidden = max(0, snapshot.totalCount - visible.count)
                if hidden > 0 {
                    Text("+\(hidden)").monospacedDigit().accessibilityLabel("\(hidden) more sessions")
                }
            }
            .font(.caption2)
        }
        .privacySensitive()
    }

    private func session(_ row: PublishedAgentRow, snapshot: DesktopWidgetSnapshot) -> some View {
        HStack(spacing: 5) {
            Link(destination: snapshot.link(for: row).url) {
                PhoneAgentRowView(row: row, compact: true, inWidget: true, offline: snapshot.offline, at: entry.date)
                    .frame(maxWidth: .infinity)
            }
            if !entry.preview, let control = snapshot.review(for: row, at: entry.date) {
                Button(intent: ReviewDesktopAgentIntent(command: control)) {
                    Image(systemName: "checkmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PhonePalette.purple)
                        .frame(width: 22, height: 21)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Review Done: \(row.session.title)")
            } else {
                PhoneStatusIcon(status: PhoneAgentStatus(row)).font(.caption).frame(width: 22)
            }
        }
        .frame(minHeight: 23)
    }

    private func timestamp(_ snapshot: DesktopWidgetSnapshot, stale: Bool) -> String {
        let prefix = snapshot.offline ? "Offline · " : (stale ? "Stale · " : "")
        return prefix + (snapshot.observedAt.map { "As of " + $0.formatted(date: .omitted, time: .shortened) }
                         ?? "Awaiting data")
    }
}

@main struct CommandoreDesktopWidget: SwiftUI.Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DesktopWidgetExchange.kind, provider: DesktopAgentsTimeline()) { entry in
            DesktopAgentsWidgetView(entry: entry)
        }
        .configurationDisplayName("Agents")
        .description("See sessions from the fleet selected in Commandore.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}
