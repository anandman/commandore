import SwiftUI
import WidgetKit
import AppIntents
import FleetBridgeCore

struct AgentWidgetContentView: View {
    let entry: AgentWidgetEntry
    let family: WidgetFamily
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var usesBrandColors: Bool { renderingMode == .fullColor }
    private var secondary: Color { usesBrandColors ? PhonePalette.secondary : .secondary }

    var body: some View {
        if let widget = entry.widget, let agents = widget.agents, let publisherID = entry.publisherID {
            let presentation = PhoneAgentPresentation(agents, preferences: entry.preferences, at: entry.date)
            let capacity = AgentWidgetLayout.capacity(for: family, accessibility: typeSize.isAccessibilitySize)
            let count = min(capacity, presentation.rows.count)
            ViewThatFits(in: .vertical) {
                ForEach(Array((0...count).reversed()), id: \.self) { limit in
                    candidate(widget: widget, agents: agents, publisherID: publisherID,
                              presentation: presentation, limit: limit)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    brandMark
                    Text("Commandore Agents").font(.headline)
                }
                .accessibilityAddTraits(.isHeader)
                Text(entry.paired ? "Choose an Agent list." : (entry.connection == .authorizationRequired ? "Pair with your Mac again." : "Pair with FleetBridge on your Mac."))
                    .font(.subheadline).foregroundStyle(secondary)
                Link("Open Commandore", destination: URL(string: "commandore://dashboard")!)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(usesBrandColors ? PhonePalette.purple : .primary)
                    .widgetAccentable()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func candidate(widget: PublishedWidget, agents: PublishedAgents, publisherID: UUID,
                           presentation: PhoneAgentPresentation, limit: Int) -> some View {
        let rows = Array(presentation.rows.prefix(limit))
        let twoColumns = AgentWidgetLayout.size(for: family).columns == 2
        let split = (rows.count + 1) / 2
        let statuses = presentation.rows.map(PhoneAgentStatus.init)
        let blocked = statuses.filter { $0 == .blocked }.count
        let needsYou = statuses.filter { $0 == .needsYou }.count
        let timestamp = WidgetTimestamp(rows: rows, source: agents.sourceObservedAt,
                                        offline: entry.connection == .offline || (agents.offlineSourceCount ?? 0) > 0,
                                        at: entry.date)
        let outdated = timestamp.offline || timestamp.stale
        return VStack(alignment: .leading, spacing: 4) {
            header(widget.name, needsYou: needsYou, blocked: blocked)
            if rows.isEmpty {
                Text(emptyLabel(count: presentation.totalCount, timestamp: timestamp))
                    .font(.caption).foregroundStyle(secondary).lineLimit(1)
            } else if twoColumns {
                HStack(alignment: .top, spacing: 18) {
                    column(rows.prefix(split), publisherID: publisherID, widgetID: widget.id)
                    column(rows.dropFirst(split), publisherID: publisherID, widgetID: widget.id)
                }
            } else {
                column(rows[...], publisherID: publisherID, widgetID: widget.id)
            }
            Spacer(minLength: 0)
            if entry.actionMessage != nil {
                Text("Action not confirmed · open Commandore").font(.caption2)
                    .foregroundStyle(usesBrandColors ? PhonePalette.attention : .primary)
                    .widgetAccentable().lineLimit(1)
            }
            HStack(spacing: 4) {
                Text(timestamp.label).lineLimit(1).layoutPriority(1)
                    .foregroundStyle(outdated && usesBrandColors ? PhonePalette.attention : secondary)
                    .widgetAccentable(outdated)
                Spacer(minLength: 0)
                if presentation.earlierDoneCount > 0 {
                    Link("Done · \(presentation.earlierDoneCount) unread",
                         destination: PhoneWidgetRoute(publisherID: publisherID, widgetID: widget.id).url)
                        .lineLimit(1)
                        .foregroundStyle(usesBrandColors ? PhonePalette.purple : .primary)
                        .widgetAccentable()
                }
                let hidden = max(0, presentation.totalCount - rows.count)
                if hidden > 0 {
                    Text("+\(hidden)").accessibilityLabel("\(hidden) more sessions")
                }
            }
            .font(.caption2).monospacedDigit().foregroundStyle(secondary)
        }
        .privacySensitive()
    }

    private var brandMark: some View {
        Group {
            if usesBrandColors {
                PhoneRainbowMark()
            } else {
                Image(systemName: "terminal").font(.footnote.weight(.semibold))
                    .widgetAccentable()
            }
        }
        .frame(width: 19, height: 17)
        .accessibilityHidden(true)
    }

    private func header(_ title: String, needsYou: Int, blocked: Int) -> some View {
        HStack(spacing: 6) {
            brandMark
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            summary(needsYou, status: .needsYou)
            summary(blocked, status: .blocked)
        }
        .overlay(alignment: .bottom) {
            rule.overlay(alignment: .leading) {
                if usesBrandColors {
                    HStack(spacing: 0) {
                        ForEach(PhonePalette.rainbow.indices, id: \.self) { index in
                            Rectangle().fill(PhonePalette.rainbow[index])
                        }
                    }
                    .frame(width: 42, height: 1)
                }
            }
            .offset(y: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var rule: some View {
        Rectangle().fill(usesBrandColors ? PhonePalette.rule.opacity(0.8) : Color.primary.opacity(0.16))
            .frame(height: 1 / displayScale)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func summary(_ count: Int, status: PhoneAgentStatus) -> some View {
        if count > 0 {
            HStack(spacing: 3) {
                PhoneStatusIcon(status: status).accessibilityHidden(true)
                Text(count.formatted()).monospacedDigit()
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(usesBrandColors ? status.color : .primary)
            .padding(.horizontal, usesBrandColors ? 4 : 0)
            .background {
                if usesBrandColors { Capsule().fill(status.color.opacity(0.10)) }
            }
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) \(status.title)")
        }
    }

    private func column(_ rows: ArraySlice<PublishedAgentRow>, publisherID: UUID, widgetID: UUID) -> some View {
        VStack(spacing: 2) {
            ForEach(rows) { row in
                sessionLink(row, publisherID: publisherID, widgetID: widgetID)
                if row.id != rows.last?.id { rule.padding(.leading, 22) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sessionLink(_ row: PublishedAgentRow, publisherID: UUID, widgetID: UUID) -> some View {
        let receipt: String? = {
            guard let controls = row.controls, controls.allowed.contains(.reviewDone),
                  let data = try? AgentControlCommand(publisherID: publisherID, widgetID: widgetID, rowID: row.id,
                                                      action: .reviewDone, revision: controls.revision).encoded() else { return nil }
            return String(data: data, encoding: .utf8)
        }()
        return HStack(spacing: 2) {
            Link(destination: PhoneRoute(publisherID: publisherID, widgetID: widgetID, rowID: row.id).url) {
                HStack(spacing: 2) {
                    PhoneAgentRowView(row: row, compact: true, inWidget: true, offline: entry.connection == .offline, at: entry.date)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if receipt == nil {
                        let status = PhoneAgentStatus(row)
                        PhoneStatusIcon(status: status).font(.subheadline).frame(width: 27)
                            .widgetAccentable(status == .needsYou || status == .blocked)
                    }
                }
                .frame(minHeight: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let receipt {
                Button(intent: PerformAgentControlIntent(receipt: receipt)) {
                    Image(systemName: "checkmark.circle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(usesBrandColors ? PhonePalette.purple : .primary)
                        .frame(width: 27, height: 24)
                        .background {
                            if usesBrandColors {
                                RoundedRectangle(cornerRadius: 5).fill(PhonePalette.purple.opacity(0.12))
                                    .frame(width: 22, height: 20)
                            }
                        }
                        .contentShape(Rectangle())
                        .widgetAccentable()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Review Done: \(row.session.title)")
                .invalidatableContent()
            }
        }
    }

    private func emptyLabel(count: Int, timestamp: WidgetTimestamp) -> String {
        if count > 0 { return "Open session list" }
        if timestamp.offline { return "Source unavailable" }
        if timestamp.stale { return "Waiting for fresh data" }
        return entry.preferences.filter == .attention ? "No agents need attention" : "No active sessions"
    }
}

private struct WidgetTimestamp {
    let offline: Bool
    let stale: Bool
    let label: String

    init(rows: [PublishedAgentRow], source: Date?, offline: Bool, at now: Date) {
        self.offline = offline || rows.contains { !$0.connected }
        let date = rows.isEmpty ? source : (rows.allSatisfy { $0.sourceObservedAt != nil } ? rows.compactMap(\.sourceObservedAt).min() : nil)
        stale = date.map { now.timeIntervalSince($0) > 1800 || $0.timeIntervalSince(now) > 60 } ?? true
        let prefix = self.offline ? "Offline · " : (stale ? "Stale · " : "")
        label = prefix + (date.map {
            "As of " + $0.formatted(date: Calendar.current.isDate($0, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        } ?? "Not yet updated")
    }
}

struct AgentWidgetEntryView: View {
    let entry: AgentWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var dashboardURL: URL {
        guard let publisher = entry.publisherID, let widget = entry.widget else { return URL(string: "commandore://dashboard")! }
        return PhoneWidgetRoute(publisherID: publisher, widgetID: widget.id, section: .agents).url
    }

    var body: some View {
        AgentWidgetContentView(entry: entry, family: family)
            .containerBackground(for: .widget) { PhonePalette.paper }
            .foregroundStyle(.primary)
            .widgetURL(dashboardURL)
    }
}
