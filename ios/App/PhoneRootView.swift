import SwiftUI
import UIKit
import FleetBridgeCore

struct PhoneRootView: View {
    @ObservedObject var store: PhoneStore

    @State private var usesFittedTabs = false

    var body: some View {
        VStack(spacing: 0) {
            CommandoreToolbar { header }
            if usesFittedTabs {
                PhoneFittedTabBar(selection: $store.tab)
            }
            TabView(selection: $store.tab) {
                ForEach(PhoneAppTab.allCases, id: \.self) { tab in
                    content(for: tab)
                        .toolbar(usesFittedTabs ? .hidden : .automatic, for: .tabBar)
                        .tabItem { Label(tab.title, systemImage: tab.symbol) }
                        .tag(tab)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.size.width < 800
        } action: { narrow in
            usesFittedTabs = UIDevice.current.userInterfaceIdiom == .pad && narrow
        }
        .task(id: store.tabLoadKey) {
            await store.refreshSelectedTab()
        }
        .background(PhonePalette.canvas.ignoresSafeArea())
        .tint(PhonePalette.purple)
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

    @ViewBuilder private func content(for tab: PhoneAppTab) -> some View {
        switch tab {
        case .agents:
            agentsTab
        case .usage:
            PhoneUsageView(snapshot: store.visibleUsageSnapshot, refresh: { await store.refreshUsage(manual: true) })
        case .system:
            PhoneSystemTab(snapshot: store.deviceSnapshot, paired: store.snapshot.paired,
                           refresh: { await store.refreshDevices(acknowledgingPlaybackError: true) })
        case .nowPlaying:
            PhoneNowPlayingTab(snapshot: store.deviceSnapshot, paired: store.snapshot.paired,
                               performing: store.performingPlayback,
                               refresh: { await store.refreshDevices(acknowledgingPlaybackError: true) },
                               control: store.performPlayback)
        case .gitea:
            PhoneGiteaView(store: store)
        }
    }

    private var agentsTab: some View {
        VStack(spacing: 0) {
            if store.snapshot.paired, let agents = store.selectedWidget?.agents {
                CommandoreToolbar { controls }
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    agentList(agents, at: timeline.date)
                }
            } else {
                emptyState
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            PhoneRainbowMark()
                .frame(width: 31, height: 29)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text("Commandore").font(.title2.weight(.bold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if tabIsRefreshing {
                ProgressView().frame(width: 44, height: 44)
            } else {
                Button {
                    Task {
                        switch store.tab {
                        case .usage: await store.refreshUsage(manual: true)
                        case .gitea: await store.refreshGitea(manual: true)
                        case .agents: await store.refreshAgents(acknowledgingActionError: true)
                        case .system, .nowPlaying: await store.refreshDevices(acknowledgingPlaybackError: true)
                        }
                    }
                } label: {
                    CommandoreToolbarLabel(symbol: "arrow.clockwise")
                }
                .buttonStyle(.plain).accessibilityLabel("Refresh")
            }
            Button { store.settingsVisible = true } label: {
                CommandoreToolbarLabel(symbol: "gearshape")
            }
            .buttonStyle(.plain).accessibilityLabel("Settings")
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .padding(.vertical, 3)
    }

    private var tabIsRefreshing: Bool {
        switch store.tab {
        case .usage: return store.manuallyRefreshingUsage
        case .gitea: return store.manuallyRefreshingGitea
        case .agents: return store.refreshing || store.performingAction
        case .system, .nowPlaying: return store.refreshingDevices
        }
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                listPicker
                Spacer(minLength: 4)
                sortPicker
                densityPicker
            }
            VStack(alignment: .leading, spacing: 0) {
                listPicker
                HStack(spacing: 8) { sortPicker; densityPicker }
            }
        }
        .padding(.leading, 16).padding(.trailing, 12)
        .padding(.bottom, 3)
    }

    @ViewBuilder private var listPicker: some View {
        if let widgets = store.snapshot.feed?.widgets, widgets.count > 1 {
            Menu {
                Picker("Agent list", selection: $store.selectedWidgetID) {
                    ForEach(widgets) { Text($0.name).tag(Optional($0.id)) }
                }
            } label: {
                listTitle(choosable: true)
            }
            .accessibilityLabel("Agent list")
            .accessibilityValue(store.selectedWidget?.name ?? "Agents")
        } else {
            listTitle(choosable: false)
        }
    }

    private func listTitle(choosable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(store.selectedWidget?.name ?? "Agents").font(.headline).lineLimit(1)
                if choosable { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)) }
            }
            if let publisher = store.snapshot.feed?.publisherName, !publisher.isEmpty {
                Text(publisher).font(.caption.monospaced()).foregroundStyle(PhonePalette.secondary)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.primary)
        .frame(minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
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
            CommandoreToolbarLabel(
                symbol: store.displayPreferences.filter == .attention ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down",
                title: store.displayPreferences.sort.title, menu: true,
                foreground: store.displayPreferences.filter == .attention ? PhonePalette.attention : .primary
            )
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
            CommandoreToolbarLabel(symbol: store.compactRows ? "list.bullet" : "list.bullet.rectangle",
                                    title: store.compactRows ? "Compact" : "Normal", menu: true)
        }
        .accessibilityLabel("Layout")
        .accessibilityValue(store.compactRows ? "Compact" : "Normal")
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
                if let note = store.snapshot.actionMessage {
                    Text(note).font(.callout).foregroundStyle(PhonePalette.attention).padding(16)
                }
                AgentListSections(sections: presentation.sections) { row, showStatus in
                    PhoneSessionRow(store: store, row: row, compact: store.compactRows, showStatus: showStatus, at: now)
                }
                if presentation.rows.isEmpty {
                    Text(store.displayPreferences.filter == .attention ? "No agents need attention" : "No active sessions")
                        .font(.callout).foregroundStyle(.secondary).padding(16)
                }
                if presentation.hiddenCount > 0 {
                    Text("\(presentation.hiddenCount) more on your Mac").font(.caption).foregroundStyle(.secondary).padding(16)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await store.refreshAgents(acknowledgingActionError: true) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer(agents, presentation: presentation, at: now)
        }
    }

    private func footer(_ agents: PublishedAgents, presentation: PhoneAgentPresentation, at now: Date) -> some View {
        let offline = store.snapshot.state == .offline || (agents.offlineSourceCount ?? 0) > 0
        let stale = agents.asOf.map { now.timeIntervalSince($0) > 1800 || $0.timeIntervalSince(now) > 60 } ?? false
        let prefix = offline ? "Offline · " : (stale ? "Stale · " : "")
        let time = agents.asOf.map {
            "As of " + $0.formatted(date: Calendar.current.isDate($0, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        } ?? "Waiting for data"
        return VStack(spacing: 0) {
            Rectangle().fill(PhonePalette.rule).frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 8) {
                Text(prefix + time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(offline || stale ? PhonePalette.attention : PhonePalette.secondary)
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
            .frame(maxWidth: .infinity)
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

private extension PhoneAppTab {
    var title: LocalizedStringKey {
        switch self {
        case .agents: "Agents"
        case .usage: "Usage"
        case .system: "System"
        case .nowPlaying: "Now Playing"
        case .gitea: "Issues"
        }
    }

    var symbol: String {
        switch self {
        case .agents: "terminal"
        case .usage: "gauge.with.dots.needle.33percent"
        case .system: "desktopcomputer"
        case .nowPlaying: "music.note"
        case .gitea: "tray.full"
        }
    }
}

private struct PhoneFittedTabBar: View {
    @Binding var selection: PhoneAppTab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            tabs(showTitles: true)
            tabs(showTitles: false)
        }
        .padding(4)
        .background(PhonePalette.control, in: Capsule())
        .overlay { Capsule().strokeBorder(PhonePalette.rule, lineWidth: 1).allowsHitTesting(false) }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
    }

    private func tabs(showTitles: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(PhoneAppTab.allCases, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    Group {
                        if showTitles {
                            Text(tab.title).fixedSize()
                        } else {
                            Image(systemName: tab.symbol)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selection == tab ? PhonePalette.purple : .primary)
                    .padding(.horizontal, showTitles ? 14 : 6)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(selection == tab ? PhonePalette.paper : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
    }
}
