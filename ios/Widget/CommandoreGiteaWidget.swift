import AppIntents
import FleetBridgeCore
import SwiftUI
import WidgetKit

enum IssueWidgetStatus: String, AppEnum {
    case needsAnand, ready, doing, waiting, done

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workflow Status"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .needsAnand: "Needs Anand", .ready: "Ready", .doing: "Doing", .waiting: "Waiting", .done: "Done"
    ]

    var status: GiteaIssueStatus {
        switch self {
        case .needsAnand: return .needsAnand
        case .ready: return .ready
        case .doing: return .doing
        case .waiting: return .waiting
        case .done: return .done
        }
    }
}

struct SelectIssueStatuses: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Gitea Issues"
    static let description = IntentDescription("Show issues from the selected workflow columns.")
    @Parameter(title: "Statuses", default: [.needsAnand]) var statuses: [IssueWidgetStatus]
}

struct IssueWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: PhoneGiteaSnapshot
    let statuses: Set<GiteaIssueStatus>
    var preview = false

    static let example: Self = {
        let issues = [
            GiteaIssue(id: 1, number: 14, project: "Infrastructure", title: "Choose a backup schedule",
                       status: .needsAnand, updatedAt: .now, url: URL(string: "https://gitea.example.com/team/infra/issues/14")!),
            GiteaIssue(id: 2, number: 8, project: "Dashboard", title: "Review the mobile layout",
                       status: .needsAnand, updatedAt: .now, url: URL(string: "https://gitea.example.com/team/dashboard/issues/8")!)
        ]
        return Self(date: .now, snapshot: .init(generation: nil, feed: .init(publisherID: UUID(), state: .current,
                                                                          observedAt: .now, issues: issues),
                                               status: .current), statuses: [.needsAnand], preview: true)
    }()
}

struct IssueWidgetTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> IssueWidgetEntry { .example }

    func snapshot(for configuration: SelectIssueStatuses, in context: Context) async -> IssueWidgetEntry {
        if context.isPreview { return .example }
        let cached = (try? PhoneGiteaRepository.live().snapshot()) ?? .empty
        return IssueWidgetEntry(date: .now, snapshot: cached, statuses: Set(configuration.statuses.map(\.status)))
    }

    func timeline(for configuration: SelectIssueStatuses, in context: Context) async -> Timeline<IssueWidgetEntry> {
        let value = (try? await PhoneGiteaRepository.live().refresh()) ?? .empty
        let now = Date()
        let entry = IssueWidgetEntry(date: now, snapshot: value, statuses: Set(configuration.statuses.map(\.status)))
        return Timeline(entries: [entry], policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct CommandoreGiteaWidget: SwiftUI.Widget {
    static let kind = "dev.commandore.mobile.gitea"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: SelectIssueStatuses.self, provider: IssueWidgetTimeline()) { entry in
            IssueWidgetView(entry: entry)
                .containerBackground(for: .widget) { PhonePalette.canvas }
        }
        .configurationDisplayName("Gitea Issues")
        .description("See issues from your enrolled projects and open them in Gitea.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

private struct IssueWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: IssueWidgetEntry

    private var limit: Int {
        switch family {
        case .systemSmall, .systemMedium: return 2
        case .systemLarge, .systemExtraLarge: return 6
        default: return 2
        }
    }

    var body: some View {
        let snapshot = entry.snapshot
        let visible = entry.preview || PhoneRepository.widgetDisplayAllowed(for: .gitea, generation: snapshot.generation)
        let issues = visible ? (snapshot.feed?.matching(entry.statuses) ?? []) : []
        let list = PhoneGiteaLink(statuses: entry.statuses).url
        let single = family == .systemSmall && issues.count == 1 ? destination(issues[0]) : nil
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Gitea Issues", systemImage: "tray.full").font(.headline).lineLimit(1)
                Spacer(minLength: 3)
                Text(issues.count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("\(issues.count) issues")
            }
            Divider()
            if issues.isEmpty {
                Text(snapshot.notice ?? (visible ? "No matching issues" : "Open Commandore to refresh issues.")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(issues.prefix(limit)) { issue in
                if family != .systemSmall, let url = destination(issue) {
                    Link(destination: url) { row(issue) }
                } else {
                    row(issue)
                }
            }
            Spacer(minLength: 0)
            if issues.count > limit, let list {
                if family == .systemSmall {
                    Text("+\(issues.count - limit) more").font(.caption2)
                } else {
                    Link("+\(issues.count - limit) more", destination: list).font(.caption)
                }
            } else if visible, let observed = snapshot.feed?.observedAt {
                Text(snapshot.notice ?? "As of \(observed.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .widgetURL(single ?? list)
        .privacySensitive()
    }

    private func destination(_ issue: GiteaIssue) -> URL? {
        PhoneGiteaLink(statuses: entry.statuses, publisherID: entry.snapshot.feed?.publisherID, issueID: issue.id).url
    }

    private func row(_ issue: GiteaIssue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(issue.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(issue.project) · #\(issue.number) · \(issue.status.rawValue)")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
