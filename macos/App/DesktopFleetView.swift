import SwiftUI
import FleetBridgeCore

struct DesktopFleetView: View {
    @ObservedObject var store: DesktopFleetStore
    @State private var showingEarlier = false
    @State private var panel: SessionPanel?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                if let agents = store.agents(at: timeline.date) {
                    if let problem = store.localCollectionProblem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                    }
                    list(agents, at: timeline.date)
                } else if store.offline {
                    ContentUnavailableView {
                        Label("Fleet unavailable", systemImage: "wifi.slash")
                    } description: {
                        Text(store.connectionError ?? "Commandore couldn’t connect to FleetBridge.")
                    } actions: {
                        Button("Retry") { Task { await store.refresh() } }
                        SettingsLink { Text("Fleet Settings") }
                    }
                } else if store.publishedFeed != nil {
                    ContentUnavailableView("No agent lists published", systemImage: "list.bullet",
                                           description: Text("Enable an Agent list on the publishing Mac."))
                } else {
                    ProgressView("Connecting to FleetBridge…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .sheet(item: $panel) { item in
            DesktopSessionPanel(store: store, row: item.row, kind: item.kind)
        }
        .onChange(of: store.selectedView?.id) { _, _ in
            showingEarlier = false
            panel = nil
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if showingEarlier {
                Button("Agents", systemImage: "chevron.left") { showingEarlier = false }
                Text("Earlier Done").font(.headline)
            } else {
                PhoneRainbowMark().frame(width: 26, height: 26)
                if store.views.count > 1 {
                    Picker("Agent list", selection: Binding(
                        get: { store.selectedView?.id },
                        set: { store.selectView($0) }
                    )) {
                        ForEach(store.views) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(store.selectedView?.name ?? "Agents").font(.headline)
                }
                Text(store.sourceLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu {
                Picker("Sort", selection: preference(\.sort)) {
                    ForEach(PhoneAgentSort.allCases) { Text($0.title).tag($0) }
                }
                Picker("Filter", selection: preference(\.filter)) {
                    ForEach(PhoneAgentFilter.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label(store.preferences.sort.title, systemImage: store.preferences.filter == .attention
                      ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
            }
            .fixedSize().accessibilityLabel("Sort and filter")

            Picker("Layout", selection: Binding(get: { store.compact }, set: store.setCompact)) {
                Text("Compact").tag(true)
                Text("Normal").tag(false)
            }
            .labelsHidden().fixedSize()

            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh agents").accessibilityLabel("Refresh agents")
            .disabled(store.refreshing || store.performingAction)

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .help("Settings").accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func preference<Value>(_ keyPath: WritableKeyPath<PhoneAgentPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.preferences[keyPath: keyPath] },
                set: { store.setPreference(keyPath, to: $0) })
    }

    private func list(_ agents: PublishedAgents, at now: Date) -> some View {
        let presentation = PhoneAgentPresentation(agents, preferences: store.preferences, at: now)
        let rows = showingEarlier ? presentation.earlierRows : presentation.rows
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.preview {
                    Text("Sample data").font(.caption).foregroundStyle(.secondary).padding(16)
                }
                if let message = store.message {
                    Text(message).font(.callout).foregroundStyle(PhonePalette.attention).padding(16)
                }
                if showingEarlier {
                    AgentListSections(sections: [PhoneAgentSection(id: "earlier", rows: rows)]) { row, _ in
                        sessionRow(row, showStatus: false, at: now)
                    }
                } else {
                    AgentListSections(sections: presentation.sections) { row, showStatus in
                        sessionRow(row, showStatus: showStatus, at: now)
                    }
                }
                if rows.isEmpty {
                    Text(showingEarlier ? "No unread earlier completions" :
                         (store.preferences.filter == .attention ? "No agents need attention" : "No active sessions"))
                        .font(.callout).foregroundStyle(.secondary).padding(16)
                    if !showingEarlier, store.source == .local, store.localConfiguration?.machines.isEmpty == true {
                        SettingsLink { Text("Connect to a fleet or add machines…") }
                            .padding(.horizontal, 16)
                    }
                }
            }
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer(agents, presentation: presentation, at: now)
        }
    }

    private func sessionRow(_ row: PublishedAgentRow, showStatus: Bool, at now: Date) -> some View {
        AgentSessionRow(row: row, compact: store.compact, showStatus: showStatus,
                        offline: store.offline, at: now, performingAction: store.controlsBusy,
                        open: {
                            guard store.openingID == nil else { return }
                            Task {
                                if await store.open(row) == .unavailable {
                                    panel = SessionPanel(row: row, kind: .unavailable)
                                }
                            }
                        },
                        review: action(.reviewDone, controls: row.controls, rowID: row.id),
                        mark: action(.markBlocked, controls: row.controls, rowID: row.id),
                        clear: action(.clearManualBlocked, controls: row.controls, rowID: row.id),
                        backgroundTasks: { panel = SessionPanel(row: row, kind: .background) },
                        details: { panel = SessionPanel(row: row, kind: .details) })
    }

    private func action(_ kind: AgentControlAction, controls: PublishedAgentControls?, rowID: String? = nil) -> (() -> Void)? {
        guard let command = store.command(kind, controls: controls, rowID: rowID) else { return nil }
        return { Task { await store.perform(command) } }
    }

    private func footer(_ agents: PublishedAgents, presentation: PhoneAgentPresentation, at now: Date) -> some View {
        let offline = store.offline || (agents.offlineSourceCount ?? 0) > 0
        let stale = agents.asOf.map { abs(now.timeIntervalSince($0)) > 1800 } ?? false
        let prefix = offline ? "Offline · " : (stale ? "Stale · " : "")
        let time = agents.asOf.map { "As of " + $0.formatted(date: .omitted, time: .shortened) } ?? "Waiting for data"
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Text(prefix + time).foregroundStyle(offline || stale ? PhonePalette.attention : .secondary)
                Spacer(minLength: 0)
                if showingEarlier && !presentation.earlierRows.isEmpty,
                   Set(presentation.earlierRows.map(\.id)) == Set((agents.earlierRows ?? []).map(\.id)),
                   let review = action(.reviewEarlierDone, controls: agents.earlierControls) {
                    Button("Review earlier Done", action: review).disabled(store.controlsBusy)
                } else if !showingEarlier && store.preferences.filter != .attention,
                          let review = action(.reviewAllDone, controls: agents.controls) {
                    Menu {
                        Button("Review all Done", action: review)
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .fixedSize().accessibilityLabel("Done actions")
                    .disabled(store.controlsBusy)
                }
                if !showingEarlier && presentation.earlierDoneCount > 0 {
                    Button("Earlier Done · \(presentation.earlierDoneCount) unread") { showingEarlier = true }
                        .buttonStyle(.plain)
                }
            }
            .font(.caption)
            .frame(minHeight: 40)
            .padding(.horizontal, 16)
        }
        .background(PhonePalette.paper)
    }
}

private struct SessionPanel: Identifiable {
    let row: PublishedAgentRow
    let kind: DesktopSessionPanel.Kind
    var id: String { row.id }
}
