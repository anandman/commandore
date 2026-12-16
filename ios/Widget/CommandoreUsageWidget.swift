import AppIntents
import SwiftUI
import WidgetKit

struct UsageWidgetProvider: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Subscription"
    static let defaultQuery = UsageWidgetProviderQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct UsageWidgetProviderQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [UsageWidgetProvider] {
        let choices = available()
        return identifiers.map { id in
            choices.first(where: { $0.id == id }) ?? UsageWidgetProvider(id: id, name: "Unavailable subscription")
        }
    }

    func suggestedEntities() async throws -> [UsageWidgetProvider] { available() }

    private func available() -> [UsageWidgetProvider] {
        guard let repository = try? PhoneUsageRepository.live(), let snapshot = try? repository.snapshot() else { return [] }
        return (snapshot.feed?.selections ?? []).map { selection in
            UsageWidgetProvider(id: selection.id, name: "\(selection.provider.name) · \(selection.source.name)")
        }
    }
}

struct SelectUsageWidget: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "AI Usage"
    static let description = IntentDescription("Pick a subscription or show an overview.")
    @Parameter(title: "Subscription") var subscription: UsageWidgetProvider?
}

struct UsageWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: PhoneUsageSnapshot
    let selectedID: String?
    var preview = false

    static func example() -> Self {
        Self(date: .now, snapshot: .example(), selectedID: nil, preview: true)
    }
}

struct UsageWidgetTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> UsageWidgetEntry { .example() }

    func snapshot(for configuration: SelectUsageWidget, in context: Context) async -> UsageWidgetEntry {
        if context.isPreview { return .example() }
        let cache = (try? PhoneUsageRepository.live().snapshot()) ?? .unpaired
        return UsageWidgetEntry(date: .now, snapshot: cache, selectedID: configuration.subscription?.id)
    }

    func timeline(for configuration: SelectUsageWidget, in context: Context) async -> Timeline<UsageWidgetEntry> {
        let snapshot = (try? await PhoneUsageRepository.live().refresh(reusingRecentFeed: true)) ?? .unpaired
        let now = Date()
        let end = now.addingTimeInterval(900)
        let dates = Set(snapshot.feed?.selections.flatMap { $0.provider.windows.compactMap(\.reset) } ?? [])
        let entries = ([now] + dates.filter { $0 > now && $0 < end }.sorted()).map { date in
            UsageWidgetEntry(date: date, snapshot: snapshot, selectedID: configuration.subscription?.id)
        }
        return Timeline(entries: entries, policy: .after(end))
    }
}

struct CommandoreUsageWidget: SwiftUI.Widget {
    static let kind = "dev.commandore.mobile.usage"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectUsageWidget.self, provider: UsageWidgetTimeline()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("AI Usage")
        .description("See subscription quotas and reset times from CodexBar.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

private struct UsageWidgetView: View {
    let entry: UsageWidgetEntry
    @Environment(\.widgetFamily) private var family

    private var choices: [PhoneUsageFeed.Selection] {
        guard let feed = entry.snapshot.feed,
              entry.preview || PhoneRepository.widgetDisplayAllowed(for: .usage, generation: entry.snapshot.generation)
        else { return [] }
        if let id = entry.selectedID { return feed.selections.filter { $0.id == id } }
        return feed.selections.sorted { lhs, rhs in
            let lhsAvailable = !lhs.provider.windows.isEmpty, rhsAvailable = !rhs.provider.windows.isEmpty
            if lhsAvailable != rhsAvailable { return lhsAvailable }
            return lhs.provider.name < rhs.provider.name
        }
    }

    var body: some View {
        let selections = choices
        VStack(alignment: .leading, spacing: 7) {
            Label("AI Usage", systemImage: "gauge.with.dots.needle.33percent")
                .font(.caption.weight(.semibold)).lineLimit(1)
            if let first = selections.first {
                if family == .systemSmall || selections.count == 1 {
                    ViewThatFits(in: .vertical) {
                        reading(first, windowLimit: family == .systemSmall ? 3 : 6).fixedSize(horizontal: false, vertical: true)
                        reading(first, windowLimit: 2).fixedSize(horizontal: false, vertical: true)
                        reading(first, windowLimit: 1)
                    }
                } else {
                    let count = family == .systemMedium ? 2 : family == .systemLarge ? 4 : 6
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 9, alignment: .topLeading),
                                              count: family == .systemExtraLarge ? 3 : 2), alignment: .leading, spacing: 8) {
                        ForEach(selections.prefix(count)) { reading($0, windowLimit: 3) }
                    }
                }
            } else {
                Text(emptyTitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(PhonePalette.paper, for: .widget)
        .widgetURL(URL(string: "commandore://usage"))
        .privacySensitive()
    }

    private var emptyTitle: String {
        if entry.selectedID != nil { return "Subscription unavailable" }
        switch entry.snapshot.state {
        case .unpaired: return "Pair in Commandore"
        case .updateRequired: return "Update FleetBridge"
        case .offline: return "FleetBridge offline"
        case .awaiting: return "Waiting for usage"
        case .current: return "No quotas shared"
        }
    }

    private func reading(_ selection: PhoneUsageFeed.Selection, windowLimit: Int) -> some View {
        let provider = selection.provider
        let stale = provider.unavailable || selection.source.unavailable || entry.snapshot.state == .offline || provider.stale(at: entry.date)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                PhoneProviderMark(provider: provider.provider).frame(width: 12, height: 12).accessibilityHidden(true)
                Text(provider.name).font(.caption.weight(.semibold)).lineLimit(1)
                if stale { Image(systemName: "clock.badge.exclamationmark").accessibilityLabel("Stale") }
            }
            if provider.windows.isEmpty {
                Text("Quota unavailable").font(.caption2).foregroundStyle(.secondary)
            } else {
                UsageQuotaRows(windows: Array(provider.windows.prefix(windowLimit)), at: entry.date, compact: true)
            }
            if let observed = provider.observation {
                Text(stale ? "Stale · \(observed.formatted(date: .omitted, time: .shortened))" : "As of \(observed.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).foregroundStyle(stale ? PhonePalette.attention : .secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
