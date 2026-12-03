import SwiftUI
import FleetBridgeCore

struct PhoneRootView: View {
    @ObservedObject var store: PhoneStore

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.snapshot.paired, let agents = store.selectedWidget?.agents {
                controls
                Divider()
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    agentList(agents, at: timeline.date)
                }
            } else {
                emptyState
            }
        }
        .background(PhonePalette.paper.ignoresSafeArea())
        .sheet(isPresented: $store.settingsVisible, onDismiss: store.settingsDismissed) { PhoneSettingsView(store: store) }
        .sheet(item: Binding(get: { store.earlierSelection == nil ? store.selectedSession : nil },
                             set: { store.selectedSession = $0 }), onDismiss: store.sessionDetailsDismissed) { row in
            PhoneSessionSheet(store: store, row: row)
        }
        .sheet(item: $store.earlierSelection, onDismiss: store.earlierDoneDismissed) { selection in
            PhoneEarlierDoneView(store: store, selection: selection)
        }
        .alert("Commandore", isPresented: Binding(get: { !store.settingsVisible && store.earlierSelection == nil && store.message != nil },
                                                 set: { if !$0 { store.message = nil } })) {
            Button("OK") { store.message = nil }
        } message: {
            Text(store.message ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            PhoneRainbowMark().frame(width: 31, height: 29)
            Text("Commandore").font(.title2.bold()).lineLimit(1)
            Text("Alpha").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if store.refreshing || store.performingAction {
                ProgressView().frame(width: 44, height: 44)
            } else {
                Button { Task { await store.refresh(acknowledgingActionError: true) } } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).accessibilityLabel("Refresh")
            }
            Button { store.settingsVisible = true } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).accessibilityLabel("Settings")
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: 940)
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                listPicker
                Spacer(minLength: 12)
                sortPicker
                densityPicker
            }
            VStack(alignment: .leading) {
                listPicker
                HStack { sortPicker; densityPicker }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16).padding(.vertical, 4)
        .frame(maxWidth: 940)
    }

    @ViewBuilder private var listPicker: some View {
        if let widgets = store.snapshot.feed?.widgets, widgets.count > 1 {
            Menu {
                Picker("Agent list", selection: $store.selectedWidgetID) {
                    ForEach(widgets) { Text($0.name).tag(Optional($0.id)) }
                }
            } label: {
                menuLabel(store.selectedWidget?.name ?? "Agents")
            }
            .accessibilityLabel("Agent list")
            .accessibilityValue(store.selectedWidget?.name ?? "Agents")
        } else {
            Text(store.selectedWidget?.name ?? "Agents").fontWeight(.semibold).lineLimit(1).frame(minHeight: 36)
        }
    }

    private var sortPicker: some View {
        Menu {
            Picker("Sort", selection: preference(\.sort)) {
                ForEach(PhoneAgentSort.allCases) { Text($0.title).tag($0) }
            }
            Picker("Filter", selection: preference(\.filter)) {
                ForEach(PhoneAgentFilter.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            menuLabel(store.displayPreferences.sort.title, filtered: store.displayPreferences.filter == .attention)
        }
        .accessibilityLabel("Sort and filter")
        .accessibilityValue(store.displayPreferences.sort.title + ", " + store.displayPreferences.filter.title)
    }

    private var densityPicker: some View {
        Menu {
            Picker("Layout", selection: $store.compactRows) {
                Text("Compact").tag(true)
                Text("Normal").tag(false)
            }
        } label: {
            menuLabel(store.compactRows ? "Compact" : "Normal")
        }
        .accessibilityLabel("Layout")
        .accessibilityValue(store.compactRows ? "Compact" : "Normal")
    }

    private func menuLabel(_ text: String, filtered: Bool = false) -> some View {
        HStack(spacing: 5) {
            if filtered { Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(PhonePalette.attention) }
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
        }
        .frame(minHeight: 36)
        .foregroundStyle(.primary)
    }

    private func preference<Value>(_ keyPath: WritableKeyPath<PhoneAgentPreferences, Value>) -> Binding<Value> {
        Binding(get: { store.displayPreferences[keyPath: keyPath] }, set: { value in
            var preferences = store.displayPreferences
            preferences[keyPath: keyPath] = value
            store.setDisplayPreferences(preferences)
        })
    }

    private func agentList(_ agents: PublishedAgents, at now: Date) -> some View {
        let presentation = PhoneAgentPresentation(agents, preferences: store.displayPreferences, at: now)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.preview {
                    Text("Sample data").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.top, 8)
                }
                if let note = store.snapshot.actionMessage {
                    Text(note).font(.callout).foregroundStyle(PhonePalette.attention).padding(16)
                }
                ForEach(presentation.sections) { section in
                    Section {
                        ForEach(section.rows) { row in
                            VStack(spacing: 0) {
                                PhoneSessionRow(store: store, row: row, compact: store.compactRows,
                                                showStatus: section.status == nil, at: now)
                                Divider().padding(.horizontal, 16)
                            }
                            // Rebuild the row's controls when its status or review action changes.
                            .id(SessionAppearance(id: row.id, status: PhoneAgentStatus(row),
                                                  canReview: row.controls?.allowed.contains(.reviewDone) == true))
                        }
                    } header: {
                        if let title = section.title {
                            sectionHeading(title, count: section.rows.count, status: section.status)
                        }
                    }
                }
                if presentation.rows.isEmpty {
                    Text(store.displayPreferences.filter == .attention ? "No agents need attention" : "No active sessions")
                        .font(.callout).foregroundStyle(.secondary).padding(16)
                }
                if presentation.hiddenCount > 0 {
                    Text("\(presentation.hiddenCount) more on your Mac").font(.caption).foregroundStyle(.secondary).padding(16)
                }
            }
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await store.refresh(acknowledgingActionError: true) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer(agents, presentation: presentation, at: now)
        }
    }

    private func sectionHeading(_ title: String, count: Int, status: PhoneAgentStatus?) -> some View {
        HStack {
            Text("\(title) \(count)")
                .foregroundStyle(status?.color ?? .primary)
            Spacer(minLength: 8)
            if let status {
                PhoneStatusIcon(status: status).accessibilityHidden(true).frame(width: 44)
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, 16).padding(.trailing, 6)
        .padding(.top, 12).padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
    }

    private func footer(_ agents: PublishedAgents, presentation: PhoneAgentPresentation, at now: Date) -> some View {
        let offline = store.snapshot.state == .offline || (agents.offlineSourceCount ?? 0) > 0
        let stale = agents.asOf.map { now.timeIntervalSince($0) > 1800 || $0.timeIntervalSince(now) > 60 } ?? false
        let prefix = offline ? "Offline · " : (stale ? "Stale · " : "")
        let time = agents.asOf.map {
            "As of " + $0.formatted(date: Calendar.current.isDate($0, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        } ?? "Waiting for data"
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Text(prefix + time).foregroundStyle(offline || stale ? PhonePalette.attention : .secondary)
                Spacer(minLength: 0)
                if let review = store.controlCommand(.reviewAllDone), store.displayPreferences.filter != .attention {
                    Menu {
                        Button(agents.doneCount > (agents.rows + (agents.earlierRows ?? [])).filter(\.completionPending).count
                               ? "Review shown Done" : "Review all Done", systemImage: "checkmark.circle") {
                            Task { await store.perform(review) }
                        }
                    } label: {
                        Image(systemName: "checkmark.circle").frame(width: 40, height: 36)
                    }
                    .accessibilityLabel("Done actions").disabled(store.performingAction)
                }
                if presentation.earlierDoneCount > 0 {
                    Button("Earlier Done · \(presentation.earlierDoneCount) unread") { store.showEarlierDone() }
                        .buttonStyle(.plain).foregroundStyle(.primary).padding(.vertical, 8)
                }
            }
            .font(.caption)
            .frame(minHeight: 40)
            .padding(.horizontal, 16)
            .frame(maxWidth: 940)
        }
        .background(PhonePalette.paper)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(store.snapshot.paired ? "No Agent Lists" : "Connect to FleetBridge", systemImage: "desktopcomputer")
        } description: {
            Text(store.snapshot.paired
                 ? "Publish an Agent list from your Mac to see it here."
                 : "Pair this device in Settings to see your agents across machines.")
        } actions: {
            Button("Open Settings") { store.settingsVisible = true }.buttonStyle(.borderedProminent)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct SessionAppearance: Hashable {
    let id: String
    let status: PhoneAgentStatus
    let canReview: Bool
}
