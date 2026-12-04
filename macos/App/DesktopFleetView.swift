import SwiftUI
import FleetBridgeCore

struct DesktopFleetView: View {
    @ObservedObject var store: DesktopFleetStore
    @State private var showingEarlier = false
    @State private var panel: SessionPanel?

    var body: some View {
        VStack(spacing: 0) {
            CommandoreToolbar { header }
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
        .background(PhonePalette.canvas)
        .tint(PhonePalette.purple)
        .sheet(item: $panel) { item in
            DesktopSessionPanel(store: store, row: item.row, kind: item.kind)
        }
        .onChange(of: store.selectedView?.id) { _, _ in
            showingEarlier = false
            panel = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if showingEarlier {
                Button("Agents", systemImage: "chevron.left") { showingEarlier = false }
                Text("Earlier Done").font(.headline)
            } else {
                PhoneRainbowMark()
                    .frame(width: 31, height: 29)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 2) {
                    if store.views.count > 1 {
                        Menu {
                            Picker("Agent list", selection: Binding(get: { store.selectedView?.id }, set: store.selectView)) {
                                ForEach(store.views) { Text($0.name).tag(Optional($0.id)) }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(store.selectedView?.name ?? "Agents").font(.headline).lineLimit(1)
                                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .accessibilityLabel("Agent list")
                    } else {
                        Text(store.selectedView?.name ?? (store.preview ? "Fleet" : "Agents"))
                            .font(.headline).lineLimit(1)
                    }
                    Text(store.preview ? "Preview fleet" : store.sourceLabel).font(.caption.monospaced())
                        .foregroundStyle(PhonePalette.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { sortMenu(showTitle: true); layoutMenu(showTitle: true) }
                HStack(spacing: 6) { sortMenu(showTitle: false); layoutMenu(showTitle: false) }
            }
            Button {
                Task { await store.refresh() }
            } label: {
                CommandoreToolbarLabel(symbol: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh agents").accessibilityLabel("Refresh agents")
            .disabled(store.refreshing || store.performingAction)

            SettingsLink {
                CommandoreToolbarLabel(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .help("Settings").accessibilityLabel("Settings")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func sortMenu(showTitle: Bool) -> some View {
        let filtered = store.preferences.filter == .attention
        return Menu {
            Picker("Sort", selection: preference(\.sort)) {
                ForEach(PhoneAgentSort.allCases) { Text($0.title).tag($0) }
            }
            Picker("Filter", selection: preference(\.filter)) {
                ForEach(PhoneAgentFilter.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            if showTitle {
                Label(store.preferences.sort.title, systemImage: filtered ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
            } else {
                Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(showTitle ? .visible : .hidden)
        .tint(filtered ? PhonePalette.attention : .primary)
        .padding(.horizontal, showTitle ? 8 : 0)
        .frame(minWidth: 30, minHeight: 30)
        .commandoreControlPlate()
        .accessibilityLabel("Sort and filter")
        .accessibilityValue(store.preferences.sort.title + ", " + store.preferences.filter.title)
        .help("Sort and filter")
        .fixedSize()
    }

    private func layoutMenu(showTitle: Bool) -> some View {
        Menu {
            Picker("Layout", selection: Binding(get: { store.compact }, set: store.setCompact)) {
                Text("Compact").tag(true)
                Text("Normal").tag(false)
            }
        } label: {
            if showTitle {
                Label(store.compact ? "Compact" : "Normal", systemImage: store.compact ? "list.bullet" : "list.bullet.rectangle")
            } else {
                Image(systemName: store.compact ? "list.bullet" : "list.bullet.rectangle")
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(showTitle ? .visible : .hidden)
        .tint(.primary)
        .padding(.horizontal, showTitle ? 8 : 0)
        .frame(minWidth: 30, minHeight: 30)
        .commandoreControlPlate()
        .accessibilityLabel("Layout")
        .accessibilityValue(store.compact ? "Compact" : "Normal")
        .help("Layout")
        .fixedSize()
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
            .padding(.horizontal, 12)
            .padding(.top, 10)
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
            Rectangle().fill(PhonePalette.rule).frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 10) {
                Text(prefix + time).font(.caption.monospacedDigit())
                    .foregroundStyle(offline || stale ? PhonePalette.attention : PhonePalette.secondary)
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
