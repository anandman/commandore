import SwiftUI
import WidgetKit
import FleetBridgeCore

struct AgentTimelineProvider:AppIntentTimelineProvider {
    func placeholder(in context:Context)->AgentWidgetEntry {.example()}
    func snapshot(for configuration:SelectAgentWidgetIntent,in context:Context)async->AgentWidgetEntry {
        if context.isPreview {return .example()}
        let snapshot=(try? PhoneRepository.live().snapshot()) ?? .empty
        return .make(snapshot:snapshot,selection:configuration.widget?.id,at:Date(),
                     sort:configuration.sort.override,filter:configuration.filter.override)
    }
    func timeline(for configuration:SelectAgentWidgetIntent,in context:Context)async->Timeline<AgentWidgetEntry> {
        let now=Date()
        let snapshot:PhoneSnapshot
        if let repository=try? PhoneRepository.live(),let refreshed=try? await repository.refresh() {snapshot=refreshed}
        else {snapshot = .empty}
        if #available(iOS 26.0, *) { await PhoneWidgetRefresh.live()?.renewIfNeeded() }
        let entry = AgentWidgetEntry.make(snapshot: snapshot, selection: configuration.widget?.id, at: now,
                                          sort: configuration.sort.override, filter: configuration.filter.override)
        let refresh = now.addingTimeInterval(900)
        var transitions = Set<Date>()
        if let agents = entry.widget?.agents {
            let presentation = PhoneAgentPresentation(agents, preferences: entry.preferences, at: now)
            let capacity = AgentWidgetLayout.capacity(for: context.family, accessibility: false)
            for row in presentation.rows.prefix(capacity) where row.freshness(at: now) == .current {
                if let date = row.sourceObservedAt { transitions.insert(date.addingTimeInterval(1801)) }
            }
            if let date = agents.sourceObservedAt { transitions.insert(date.addingTimeInterval(1801)) }
            transitions.formUnion(presentation.doneTransitions)
        }
        let entries = [entry] + transitions.filter { $0 > now && $0 < refresh }.sorted().map { date in
            var future = entry
            future.date = date
            return future
        }
        return Timeline(entries: entries, policy: .after(refresh))
    }
}

struct CommandoreAgentWidget:SwiftUI.Widget {
    let kind="dev.commandore.mobile.agents"
    var body:some WidgetConfiguration {
        AppIntentConfiguration(kind:kind,intent:SelectAgentWidgetIntent.self,provider:AgentTimelineProvider()) {entry in
            AgentWidgetEntryView(entry:entry)
        }
        .configurationDisplayName("Agents")
        .description("Follow Claude Code and Codex sessions across your machines. Tap a session to open its app.")
        .supportedFamilies(AgentWidgetLayout.supportedFamilies)
    }
}
