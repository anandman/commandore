import SwiftUI
import UIKit
import WidgetKit
import os
import FleetBridgeCore

enum PhoneSettingsSheet:String,Identifiable {case scan,paste;var id:String {rawValue}}
enum PhoneSessionPanel {case details,backgroundTasks}

enum PhoneSessionOpenPreference: String {
    case native
    case rex

    static let defaultsKey = "openAgentSessionsIn"
}

enum PhoneAppTab: String, CaseIterable, Hashable { case agents, usage, system, nowPlaying, gitea }

struct PhoneTabLoadKey: Equatable {
    let tab: PhoneAppTab
    let generation: UUID?
    let publisher: UUID?
}

@MainActor final class PhoneStore:ObservableObject {
    private static let lastTabKey = "lastCommandoreTab"
    private let tabDefaults: UserDefaults?
    @Published var tab: PhoneAppTab = .agents {
        didSet {
            if tab != oldValue { tabDefaults?.set(tab.rawValue, forKey: Self.lastTabKey) }
        }
    }

    var tabLoadKey: PhoneTabLoadKey {
        PhoneTabLoadKey(tab: tab, generation: snapshot.generation, publisher: snapshot.feed?.publisherID)
    }
    @Published var giteaStatuses: Set<GiteaIssueStatus> = [.needsAnand]
    @Published private var giteaSnapshot = PhoneGiteaSnapshot.empty
    @Published private(set) var manuallyRefreshingGitea = false
    private var giteaLastRefreshed: Date?
    private let giteaLoader: PhoneGiteaLoader?
    private var tabRefreshes: [PhoneAppTab: Task<Void, Never>] = [:]
    private static let tabSignposter = OSSignposter(subsystem: "dev.commandore.mobile", category: "TabLoading")
    @Published private(set) var usageSnapshot: PhoneUsageSnapshot = .unpaired
    @Published private(set) var manuallyRefreshingUsage = false
    private var usageLastRefreshed: Date?
    private let usageLoader: PhoneUsageLoader?
    @Published private(set) var deviceSnapshot: PhoneDeviceWidgetSnapshot = .empty
    @Published private(set) var performingPlayback = false
    @Published private(set) var snapshot=PhoneSnapshot.empty
    @Published var selectedWidgetID:UUID? {
        didSet {
            guard oldValue != selectedWidgetID else { return }
            UserDefaults.standard.set(selectedWidgetID?.uuidString,forKey:"selectedPublishedWidget")
            loadDisplayPreferences()
            updateNotificationContext()
        }
    }
    @Published var selectedSession:PublishedAgentRow? {
        didSet {if selectedSession==nil {selectedRoute=nil;navigationMessage=nil;if oldValue != nil {pendingNavigation=nil}}}
    }
    @Published private(set) var navigationMessage:String?
    @Published private(set) var sessionPanel=PhoneSessionPanel.details
    @Published private(set) var displayPreferences = PhoneAgentPreferences()
    @Published var compactRows = true {
        didSet { if !preview { UserDefaults.standard.set(compactRows, forKey: "compactAgentRows") } }
    }
    @Published var openPreference: PhoneSessionOpenPreference {
        didSet {
            if !preview { UserDefaults.standard.set(openPreference.rawValue, forKey: PhoneSessionOpenPreference.defaultsKey) }
        }
    }
    @Published var settingsVisible=false
    @Published var settingsSheet:PhoneSettingsSheet?
    private enum IncomingDestination {
        case widget(PhoneWidgetRoute), session(PhoneRoute), notification(AgentNotificationRoute), dashboard
        case gitea(PhoneGiteaLink), decision(URL)
    }
    private var waitingForAlert: AgentNotificationRoute?
    private var deferredDestination:IncomingDestination?
    private enum ModalDismissal {case settingsChild,settings,session,earlier}
    private var waitingForDismissal:ModalDismissal?
    @Published var earlierSelection:PhoneWidgetRoute?
    @Published private(set) var performingAction=false
    private var selectedRoute:PhoneRoute?
    private struct NavigationAttempt {let id=UUID();let route:PhoneRoute}
    private var pendingNavigation:NavigationAttempt?
    private typealias RefreshRequest = (acknowledgesError: Bool, task: Task<Void, Never>)
    private var agentRefresh: RefreshRequest?
    private var deviceRefresh: RefreshRequest?
    private var refreshEpoch = UUID()
    private let agentWidgetKind = "dev.commandore.mobile.agents"
    @Published var message:String?
    @Published private(set) var refreshing=false
    @Published private(set) var refreshingDevices = false
    private let repository:PhoneRepository?
    private let deviceWidgets: PhoneDeviceWidgetRepository?
    typealias LaunchCompletion = @MainActor @Sendable (Bool)->Void
    typealias SessionLauncher = @MainActor (URL,@escaping LaunchCompletion)->Void
    private let launch:SessionLauncher
    private let canOpenRex: () -> Bool
    var rexLinkAvailable: Bool { canOpenRex() }
    let preview:Bool
    let notifications:PhoneNotifications?
    private var unpairing=false
    convenience init() {
        #if DEBUG
        let preview=ProcessInfo.processInfo.arguments.contains("--sample-data")
        #else
        let preview=false
        #endif
        do {
            #if DEBUG
            let repository=try preview ? PhoneFixtures.repository() : PhoneRepository.live()
            #else
            let repository=try PhoneRepository.live()
            #endif
            self.init(repository:repository,preview:preview,notifications:preview ? nil : .live(),
                      deviceWidgets:preview ? nil : PhoneDeviceWidgetRepository(phone:repository,client:PhoneFeedClient()),
                      tabDefaults: preview ? nil : .standard,
                      canOpenRex: {
                          guard let url = URL(string: "rex://tab") else { return false }
                          return UIApplication.shared.canOpenURL(url)
                      })
        } catch {self.init(repository:nil,preview:preview);message=error.localizedDescription}
    }
    init(repository:PhoneRepository?,preview:Bool=false,notifications:PhoneNotifications?=nil,launch:SessionLauncher?=nil,
         deviceWidgets:PhoneDeviceWidgetRepository?=nil, openPreference: PhoneSessionOpenPreference? = nil,
         tabDefaults: UserDefaults? = nil, canOpenRex: @escaping () -> Bool = { true },
         tabClient: PhoneFeedClient = PhoneFeedClient()) {
        self.preview=preview;self.repository=repository;self.notifications=notifications;self.deviceWidgets=deviceWidgets
        self.canOpenRex = canOpenRex
        self.tabDefaults = tabDefaults
        giteaLoader = repository.map { PhoneGiteaLoader(phone: $0, client: tabClient) }
        usageLoader = repository.map { PhoneUsageLoader(phone: $0, client: tabClient) }
        self.openPreference = openPreference ?? UserDefaults.standard.string(forKey: PhoneSessionOpenPreference.defaultsKey)
            .flatMap(PhoneSessionOpenPreference.init(rawValue:)) ?? .native
        self.launch=launch ?? {url,completion in UIApplication.shared.open(url,options:[:],completionHandler:completion)}
        tab = tabDefaults?.string(forKey: Self.lastTabKey).flatMap(PhoneAppTab.init(rawValue:)) ?? .agents
        do {
            let loaded=try repository?.snapshot() ?? .empty
            snapshot=loaded
        } catch {message=error.localizedDescription}
        selectedWidgetID=UserDefaults.standard.string(forKey:"selectedPublishedWidget").flatMap(UUID.init(uuidString:)) ?? snapshot.feed?.widgets.first?.id
        compactRows = UserDefaults.standard.object(forKey: "compactAgentRows") as? Bool ?? true
        if preview { usageSnapshot = .example() }
        loadDisplayPreferences()
        updateNotificationContext()
    }
    private func loadDisplayPreferences() {
        guard let publisher = snapshot.feed?.publisherID, let list = selectedWidget?.id else {
            displayPreferences = .init()
            return
        }
        displayPreferences = .load(publisher: publisher, list: list, from: PhoneAgentPreferences.sharedDefaults)
    }
    func setDisplayPreferences(_ preferences: PhoneAgentPreferences) {
        displayPreferences = preferences
        if !preview, let publisher = snapshot.feed?.publisherID, let list = selectedWidget?.id {
            preferences.save(publisher: publisher, list: list, in: PhoneAgentPreferences.sharedDefaults)
            WidgetCenter.shared.reloadTimelines(ofKind: agentWidgetKind)
        }
    }
    var selectedWidget:PublishedWidget? {
        snapshot.feed?.widgets.first(where:{$0.id==selectedWidgetID}) ?? snapshot.feed?.widgets.first
    }
    private func apply(_ value:PhoneSnapshot) {
        let previousPublisher = snapshot.feed?.publisherID
        let previousPairing = snapshot.paired
        let previousAuthorization = snapshot.state == .authorizationRequired
        let previousView = selectedWidget?.id
        let publisherChanged = previousPublisher != value.feed?.publisherID
        if snapshot.generation != value.generation || publisherChanged || previousPairing != value.paired {
            cancelTabRefreshes()
            giteaSnapshot = .empty
            usageSnapshot = .unpaired
            giteaLastRefreshed = nil
            usageLastRefreshed = nil
            if !value.paired || deviceSnapshot.generation != value.generation ||
                deviceSnapshot.feed?.publisherID != value.feed?.publisherID {
                deviceSnapshot = .empty
            }
        }
        if publisherChanged { selectedWidgetID = nil }
        snapshot = value
        if let earlier=earlierSelection,!(value.paired && value.feed?.publisherID==earlier.publisherID && value.feed?.widgets.contains(where:{$0.id==earlier.widgetID})==true) {earlierSelection=nil}
        if let pending=pendingNavigation,!(value.paired && value.feed.flatMap{pending.route.resolve(in:$0)} != nil) {pendingNavigation=nil}
        if let route=selectedRoute,value.paired,let feed=value.feed,let row=route.resolve(in:feed) {selectedSession=row}
        else {selectedSession=nil}
        if let list = value.feed?.widgets.first?.id,
           value.feed?.widgets.contains(where: { $0.id == selectedWidgetID }) != true { selectedWidgetID = list }
        if previousView != selectedWidget?.id || previousPublisher != value.feed?.publisherID {
            loadDisplayPreferences()
        }
        if previousView != selectedWidget?.id || previousPublisher != value.feed?.publisherID ||
            previousPairing != value.paired || previousAuthorization != (value.state == .authorizationRequired) {
            updateNotificationContext()
        }
        if let alert = waitingForAlert {
            waitingForAlert = nil
            if selectedSession == nil, earlierSelection == nil, !settingsVisible { _ = presentAlert(alert) }
        }
    }
    private func updateNotificationContext() {
        guard let notifications else {return}
        if snapshot.state == .authorizationRequired {notifications.resetPairing();return}
        guard snapshot.paired,let pairing=try? repository?.notificationPairing() else {
            notifications.setContext(nil)
            return
        }
        let viewID=selectedWidget.flatMap { $0.agents == nil ? nil : $0.id }
        notifications.setContext(.init(pairing:pairing,publisherID:snapshot.feed?.publisherID,viewID:viewID))
    }
    private func readLatest()throws {
        if let repository {apply(try repository.snapshot())}
    }
    func refresh(acknowledgingActionError: Bool = false) async {
        async let agents: Void = refreshAgents(acknowledgingActionError: acknowledgingActionError)
        async let devices: Void = refreshDevices(acknowledgingPlaybackError: acknowledgingActionError)
        _ = await (agents, devices)
    }

    func refreshAgents(acknowledgingActionError: Bool = false) async {
        guard !preview, let repository else { return }
        if let request = agentRefresh {
            await request.task.value
            if acknowledgingActionError, !request.acknowledgesError, snapshot.actionMessage != nil {
                await refreshAgents(acknowledgingActionError: true)
            }
            return
        }
        let epoch = refreshEpoch
        refreshing = true
        let task = Task {
            defer {
                if refreshEpoch == epoch { refreshing = false; agentRefresh = nil }
            }
            let wasOffline = snapshot.state == .offline
            do {
                let refreshed = try await repository.refresh(acknowledgingActionError: acknowledgingActionError)
                let value = try await repository.current(refreshed)
                guard refreshEpoch == epoch, !Task.isCancelled else { return }
                let pairingChanged = snapshot.paired != value.paired || snapshot.feed?.publisherID != value.feed?.publisherID
                let changed = snapshot.feed?.widgets != value.feed?.widgets || snapshot.state != value.state
                apply(value)
                message = nil
                if snapshot.state == .current { notifications?.publisherReachable(afterReconnect: wasOffline) }
                if pairingChanged { WidgetCenter.shared.reloadAllTimelines() }
                else if changed { WidgetCenter.shared.reloadTimelines(ofKind: agentWidgetKind) }
            } catch {
                let cached = await Task.detached(priority: .utility) { try? repository.snapshot() }.value
                guard refreshEpoch == epoch, !Task.isCancelled else { return }
                let previous = snapshot.paired
                apply(cached ?? .empty)
                message = error.localizedDescription
                if previous != snapshot.paired { WidgetCenter.shared.reloadAllTimelines() }
            }
        }
        agentRefresh = (acknowledgingActionError, task)
        await task.value
    }

    func refreshDevices(acknowledgingPlaybackError: Bool = false) async {
        guard !preview, let deviceWidgets else { return }
        if let request = deviceRefresh {
            await request.task.value
            if acknowledgingPlaybackError, !request.acknowledgesError {
                await refreshDevices(acknowledgingPlaybackError: true)
            }
            return
        }
        let epoch = refreshEpoch
        refreshingDevices = true
        let task = Task {
            defer {
                if refreshEpoch == epoch { refreshingDevices = false; deviceRefresh = nil }
            }
            if deviceSnapshot.feed == nil {
                let cached = await Task.detached(priority: .utility) { try? deviceWidgets.snapshot() }.value
                if refreshEpoch == epoch, snapshot.paired, cached?.feed?.publisherID == snapshot.feed?.publisherID,
                   let cached, cached.feed != nil {
                    deviceSnapshot = cached
                }
            }
            guard refreshEpoch == epoch, !Task.isCancelled,
                  let value = try? await deviceWidgets.refresh(acknowledgingPlaybackError: acknowledgingPlaybackError,
                                                               reusingRecentFeed: !acknowledgingPlaybackError),
                  refreshEpoch == epoch, !Task.isCancelled else { return }
            if value.state == .authorizationRequired {
                try? readLatest()
                WidgetCenter.shared.reloadAllTimelines()
            } else if snapshot.paired, snapshot.feed == nil || value.feed?.publisherID == snapshot.feed?.publisherID {
                applyDeviceSnapshot(value)
            }
        }
        deviceRefresh = (acknowledgingPlaybackError, task)
        await task.value
    }

    private func applyDeviceSnapshot(_ value: PhoneDeviceWidgetSnapshot) {
        let before = deviceSnapshot
        deviceSnapshot = value
        if before.state != value.state || before.feed?.systems != value.feed?.systems {
            WidgetCenter.shared.reloadTimelines(ofKind: PhoneDeviceWidgetKind.system.rawValue)
        }
        if before.state != value.state || before.feed?.music != value.feed?.music {
            WidgetCenter.shared.reloadTimelines(ofKind: PhoneDeviceWidgetKind.nowPlaying.rawValue)
        }
    }

    private func cancelRefreshes() {
        refreshEpoch = UUID()
        agentRefresh?.task.cancel()
        deviceRefresh?.task.cancel()
        agentRefresh = nil
        deviceRefresh = nil
        refreshing = false
        refreshingDevices = false
        cancelTabRefreshes()
    }

    private func cancelTabRefreshes() {
        for task in tabRefreshes.values { task.cancel() }
        tabRefreshes.removeAll()
        setManualRefresh(false, for: .usage)
        setManualRefresh(false, for: .gitea)
    }

    func performPlayback(_ receipt: PhoneMusicPlaybackReceipt) async {
        guard let deviceWidgets, !performingPlayback else { return }
        performingPlayback = true
        defer { performingPlayback = false }
        do { try await deviceWidgets.perform(receipt) }
        catch { message = error.localizedDescription }
        if let device = try? deviceWidgets.snapshot(), snapshot.paired,
           device.feed?.publisherID == snapshot.feed?.publisherID { deviceSnapshot = device }
        WidgetCenter.shared.reloadTimelines(ofKind: PhoneDeviceWidgetKind.nowPlaying.rawValue)
    }

    var visibleUsageSnapshot: PhoneUsageSnapshot {
        guard snapshot.paired, let generation = snapshot.generation else { return .unpaired }
        if preview || usageSnapshot.generation == generation { return usageSnapshot }
        return PhoneUsageSnapshot(generation: generation, feed: nil, state: .awaiting)
    }

    func refreshSelectedTab() async {
        switch tab {
        case .usage: await refreshUsage()
        case .gitea: await refreshGitea()
        case .agents, .system, .nowPlaying: break
        }
    }

    private func setManualRefresh(_ active: Bool, for tab: PhoneAppTab) {
        switch tab {
        case .usage: if manuallyRefreshingUsage != active { manuallyRefreshingUsage = active }
        case .gitea: if manuallyRefreshingGitea != active { manuallyRefreshingGitea = active }
        case .agents, .system, .nowPlaying: break
        }
    }

    private func refreshTab(_ tab: PhoneAppTab, manual: Bool, lastRefreshed: Date?, minimumInterval: TimeInterval,
                            load: @escaping (UUID) async -> Void) async {
        guard !preview, snapshot.paired, let generation = snapshot.generation,
              snapshot.feed?.publisherID != nil, !Task.isCancelled else { return }
        if let pending = tabRefreshes[tab] {
            if manual { setManualRefresh(true, for: tab) }
            await pending.value
            return
        }
        if !manual, let lastRefreshed, (0..<minimumInterval).contains(-lastRefreshed.timeIntervalSinceNow) { return }
        if manual { setManualRefresh(true, for: tab) }
        // The shared refresh survives navigation away. Pairing changes cancel and discard it.
        let task = Task {
            await load(generation)
            if !Task.isCancelled {
                tabRefreshes[tab] = nil
                setManualRefresh(false, for: tab)
            }
        }
        tabRefreshes[tab] = task
        await task.value
    }

    func refreshUsage(manual: Bool = false) async {
        guard let usageLoader else { return }
        await refreshTab(.usage, manual: manual, lastRefreshed: usageLastRefreshed, minimumInterval: 60) { generation in
            if self.usageSnapshot.generation != generation {
                let interval = Self.tabSignposter.beginInterval("Usage cache", id: Self.tabSignposter.makeSignpostID())
                let cached = try? await usageLoader.cachedSnapshot()
                if !Task.isCancelled, cached?.generation == generation, let cached { self.usageSnapshot = cached }
                Self.tabSignposter.endInterval("Usage cache", interval)
            }
            guard !Task.isCancelled else { return }
            let interval = Self.tabSignposter.beginInterval("Usage refresh", id: Self.tabSignposter.makeSignpostID())
            defer { Self.tabSignposter.endInterval("Usage refresh", interval) }
            let result = try? await usageLoader.refresh()
            guard !Task.isCancelled else { return }
            if result?.state == .unpaired {
                await self.refreshPairingAfterTabMismatch()
                return
            }
            let value = result ?? PhoneUsageSnapshot(generation: generation, feed: self.usageSnapshot.feed, state: .offline)
            guard value.generation == generation else { return }
            if self.usageSnapshot != value {
                self.usageSnapshot = value
                WidgetCenter.shared.reloadTimelines(ofKind: "dev.commandore.mobile.usage")
            }
            self.usageLastRefreshed = value.state == .current ? .now : nil
        }
    }

    private func refreshPairingAfterTabMismatch() async {
        guard let repository else { return }
        let loaded = await Task.detached(priority: .utility) { try? repository.snapshot() }.value
        guard !Task.isCancelled, let loaded else { return }
        apply(loaded)
        if !loaded.paired { WidgetCenter.shared.reloadAllTimelines() }
    }

    func pair(_ text:String) {
        guard let repository,!preview,!unpairing else {return}
        guard notifications?.hasRegistration != true else {
            message="This device still has alerts registered with its previous publishing Mac. Refresh Commandore and unpair before scanning a new code."
            return
        }
        pendingNavigation=nil;waitingForAlert=nil
        do {
            let pairing=try PhonePairing.decode(Data(text.utf8))
            cancelRefreshes()
            try repository.pair(pairing);notifications?.resetPairing();selectedSession=nil;selectedWidgetID=nil
            try readLatest();WidgetCenter.shared.reloadAllTimelines()
            Task {
                await refresh()
                if #available(iOS 26.0, *) { await PhoneWidgetRefresh.live(repository: repository)?.updateFromWidgetKit() }
            }
        } catch {
            // Even a failed pairing transaction may have revoked the previous one.
            selectedSession=nil;apply((try? repository.snapshot()) ?? .empty)
            WidgetCenter.shared.reloadAllTimelines()
            message="The pairing code could not be saved. Scan the code from Settings → iPhone & iPad on your Mac.\n\n"+error.localizedDescription
        }
    }
    func unpair() {
        guard let repository, !preview, !unpairing else { return }
        let hasAgentRegistration = notifications?.hasRegistration == true
        var hasWidgetRegistration = false
        if #available(iOS 26.0, *), !hasAgentRegistration {
            hasWidgetRegistration = PhoneWidgetRefresh.live(repository: repository)?.prepareForUnpair() == true
        }
        guard hasAgentRegistration || hasWidgetRegistration else { finishUnpair(repository); return }
        unpairing = true
        Task {
            defer { unpairing = false }
            if let notifications, notifications.hasRegistration, !(await notifications.removeBeforeUnpair()) {
                message = "Commandore is still paired. Reconnect to your publishing Mac and try Unpair again. You can turn off alerts immediately in your device’s Settings."
                return
            }
            if #available(iOS 26.0, *), let refresh = PhoneWidgetRefresh.live(repository: repository) {
                if hasAgentRegistration { _ = refresh.prepareForUnpair() }
                await refresh.synchronize()
            }
            finishUnpair(repository)
        }
    }
    private func finishUnpair(_ repository:PhoneRepository) {
        cancelRefreshes()
        pendingNavigation=nil;waitingForAlert=nil;selectedSession=nil;apply(.empty);selectedWidgetID=nil
        defer {WidgetCenter.shared.reloadAllTimelines()}
        do {
            try repository.unpair()
            notifications?.resetPairing()
        } catch {message=error.localizedDescription}
    }
    var visibleGiteaSnapshot: PhoneGiteaSnapshot {
        guard snapshot.paired, let generation = snapshot.generation else { return .empty }
        guard giteaSnapshot.generation == generation else {
            return PhoneGiteaSnapshot(generation: generation, feed: nil, status: .waiting)
        }
        return giteaSnapshot
    }

    func refreshGitea(manual: Bool = false) async {
        guard let giteaLoader else { return }
        await refreshTab(.gitea, manual: manual, lastRefreshed: giteaLastRefreshed, minimumInterval: 30) { generation in
            if self.giteaSnapshot.generation != generation {
                let interval = Self.tabSignposter.beginInterval("Issues cache", id: Self.tabSignposter.makeSignpostID())
                let cached = try? await giteaLoader.cachedSnapshot()
                if !Task.isCancelled, cached?.generation == generation, let cached { self.giteaSnapshot = cached }
                Self.tabSignposter.endInterval("Issues cache", interval)
            }
            guard !Task.isCancelled else { return }
            let interval = Self.tabSignposter.beginInterval("Issues refresh", id: Self.tabSignposter.makeSignpostID())
            defer { Self.tabSignposter.endInterval("Issues refresh", interval) }
            let result = try? await giteaLoader.refresh()
            guard !Task.isCancelled else { return }
            if result?.status == .unpaired {
                await self.refreshPairingAfterTabMismatch()
                return
            }
            let value = result ?? PhoneGiteaSnapshot(generation: generation, feed: self.giteaSnapshot.feed, status: .offline)
            guard value.generation == generation else { return }
            let changed = self.giteaSnapshot.feed?.issues != value.feed?.issues ||
                self.giteaSnapshot.feed?.state != value.feed?.state || self.giteaSnapshot.status != value.status
            self.giteaSnapshot = value
            self.giteaLastRefreshed = value.status == .current && value.feed?.state == .current ? .now : nil
            if changed { WidgetCenter.shared.reloadTimelines(ofKind: "dev.commandore.mobile.gitea") }
        }
    }

    func openGiteaIssue(_ url: URL) {
        guard let native = GiteaIssue.nativeURL(for: url) else { return }
        launch(native) { [weak self] opened in
            if !opened { self?.launch(url) { _ in } }
        }
    }

    func handleDecisionNotification(_ sealed: String) {
        guard let repository,
              let context = try? repository.widgetRefreshContext(),
              let route = try? GiteaDecisionRoute.open(sealed, pairingToken: context.pairing.token),
              route.publisherID == context.publisherID else { return }
        receive(.decision(route.url))
    }

    func handle(_ url:URL) {
        guard url.scheme=="commandore" else {return}
        switch url.host {
        case "usage": tab = .usage; return
        case "system": tab = .system; return
        case "now-playing": tab = .nowPlaying; return
        case "gitea":
            if let link = PhoneGiteaLink(url: url) { receive(.gitea(link)) }
            return
        default: break
        }
        let destination:IncomingDestination
        if url.host=="dashboard" {destination = .dashboard}
        else if let route=PhoneWidgetRoute(url:url) {destination = .widget(route)}
        else if let route=PhoneRoute(url:url) {destination = .session(route)}
        else {return}
        tab = .agents
        receive(destination)
    }
    func handleNotification(_ sealed: String?) {
        guard let sealed, let pairing = try? repository?.notificationPairing(),
              let route = try? AgentNotificationPreview.open(sealed, pairingToken: pairing.token).route else {
            Task { await refresh() }
            return
        }
        tab = .agents
        receive(.notification(route))
    }

    private func receive(_ destination: IncomingDestination) {
        pendingNavigation = nil
        waitingForAlert = nil
        deferredDestination = destination
        resumeDeferredNavigation()
    }
    func settingsSheetDismissed() {finishedDismissing(.settingsChild)}
    func settingsDismissed() {settingsSheet=nil;finishedDismissing(.settings)}
    func sessionDetailsDismissed() {finishedDismissing(.session)}
    func earlierDoneDismissed() {finishedDismissing(.earlier)}
    private func finishedDismissing(_ modal:ModalDismissal) {
        guard waitingForDismissal==modal else {return}
        waitingForDismissal=nil;resumeDeferredNavigation()
    }
    private func resumeDeferredNavigation() {
        guard deferredDestination != nil,waitingForDismissal==nil else {return}
        if selectedSession != nil {waitingForDismissal = .session;selectedSession=nil;return}
        if earlierSelection != nil {waitingForDismissal = .earlier;earlierSelection=nil;return}
        if settingsSheet != nil {waitingForDismissal = .settingsChild;settingsSheet=nil;return}
        if settingsVisible {waitingForDismissal = .settings;settingsVisible=false;return}
        guard let destination=deferredDestination else {return}
        deferredDestination=nil;navigateIncoming(destination)
    }
    private func navigateIncoming(_ destination:IncomingDestination) {
        switch destination {
        case .decision(let url):
            openGiteaIssue(url)
        case .gitea(let link):
            giteaStatuses = link.statuses
            tab = .gitea
            if let repository, let id = link.issueID, let publisher = link.publisherID,
               let cache = try? PhoneGiteaRepository(phone: repository).snapshot(), cache.feed?.publisherID == publisher,
               let issue = cache.feed?.issues.first(where: { $0.id == id }) {
                openGiteaIssue(issue.url)
            }
        case .session(let route):open(route)
        case .notification(let alert):
            do { try readLatest() } catch { message = error.localizedDescription; return }
            if !presentAlert(alert) { waitingForAlert = alert }
            Task { await refresh() }
        case .dashboard:do {try readLatest()} catch {message=error.localizedDescription}
        case .widget(let route):
            do {try readLatest()} catch {message=error.localizedDescription;return}
            guard snapshot.paired,snapshot.feed?.publisherID==route.publisherID,snapshot.feed?.widgets.contains(where:{$0.id==route.widgetID})==true else {return}
            selectedWidgetID=route.widgetID
            if route.section == .earlier {earlierSelection=route}
        }
    }
    @discardableResult private func presentAlert(_ alert: AgentNotificationRoute) -> Bool {
        guard snapshot.paired, let feed = snapshot.feed, let route = alert.resolve(in: feed),
              let row = route.resolve(in: feed) else { return false }
        selectedWidgetID = route.widgetID
        if openPreference == .rex {
            navigate(route, fromAlert: true)
        } else {
            showDetails(row, route: route)
        }
        return true
    }
    func open(_ row:PublishedAgentRow) {
        guard let publisher=snapshot.feed?.publisherID,let widget=selectedWidget else {return}
        open(PhoneRoute(publisherID:publisher,widgetID:widget.id,rowID:row.id))
    }
    func open(_ route:PhoneRoute) {
        pendingNavigation=nil;waitingForAlert=nil;selectedSession=nil
        navigate(route)
    }
    func openSelectedSession(backup:Bool=false) {
        guard let route=selectedRoute else {return}
        pendingNavigation=nil
        navigate(route,backup:backup)
    }
    private func navigate(_ route: PhoneRoute, backup: Bool = false, fromAlert: Bool = false, allowRex: Bool = true) {
        do {try readLatest()}
        catch {pendingNavigation=nil;selectedSession=nil;message=error.localizedDescription;return}
        guard snapshot.paired,let feed=snapshot.feed,let row=route.resolve(in:feed) else {
            selectedSession=nil
            message="This session is no longer in the published widget. Refresh the list on your Mac and this device.";return
        }
        selectedWidgetID=route.widgetID
        if allowRex, !backup, !preview, openPreference == .rex, rexLinkAvailable,
           snapshot.state != .offline, row.freshness(at: Date()) == .current, let repository {
            tryRex(route, fromAlert: fromAlert, repository: repository)
            return
        }
        if fromAlert {
            showDetails(row, route: route)
            return
        }
        let target=row.session.openURLs?.iOS
        guard !preview,let url=backup ? target?.fallbackURL : target?.url else {
            showDetails(row,route:route);return
        }
        let attempt=NavigationAttempt(route:route);pendingNavigation=attempt
        launch(url) { [weak self] opened in self?.finish(attempt,opened:opened,backup:backup) }
    }
    private func tryRex(_ route: PhoneRoute, fromAlert: Bool, repository: PhoneRepository) {
        let attempt = NavigationAttempt(route: route)
        pendingNavigation = attempt
        Task { [weak self] in
            let link: RexTabLink?
            do {
                link = try await repository.rexTab(for: route)
            } catch PhoneFetchError.unauthorized {
                guard let self, self.pendingNavigation?.id == attempt.id else { return }
                self.pendingNavigation = nil
                await self.refresh()
                return
            } catch {
                link = nil
            }
            guard let self, self.pendingNavigation?.id == attempt.id else { return }
            guard self.openPreference == .rex, let url = link?.url else {
                self.pendingNavigation = nil
                self.navigate(route, fromAlert: fromAlert, allowRex: false)
                return
            }
            self.launch(url) { [weak self] opened in
                guard let self, self.pendingNavigation?.id == attempt.id else { return }
                if opened {
                    self.finish(attempt, opened: true, backup: false)
                } else {
                    self.pendingNavigation = nil
                    self.navigate(route, fromAlert: fromAlert, allowRex: false)
                }
            }
        }
    }

    private func finish(_ attempt:NavigationAttempt,opened:Bool,backup:Bool) {
        guard pendingNavigation?.id==attempt.id else {return}
        if opened {pendingNavigation=nil;selectedSession=nil;return}
        do {try readLatest()}
        catch {pendingNavigation=nil;selectedSession=nil;message=error.localizedDescription;return}
        guard pendingNavigation?.id==attempt.id,let feed=snapshot.feed,let row=attempt.route.resolve(in:feed) else {return}
        pendingNavigation=nil
        showDetails(row,route:attempt.route)
        navigationMessage=backup ? "The backup link could not be opened." : "The session’s app could not be opened. You can try the backup below."
    }
    func controlCommand(_ action:AgentControlAction,rowID:String?=nil)->AgentControlCommand? {
        guard snapshot.paired,let feed=snapshot.feed,let widget=selectedWidget,let agents=widget.agents else {return nil}
        let controls:PublishedAgentControls?
        if action == .reviewAllDone {controls=agents.controls}
        else if action == .reviewEarlierDone {controls=agents.earlierControls}
        else {controls=(agents.rows+(agents.earlierRows ?? [])).first(where:{$0.id==rowID})?.controls}
        guard let controls,controls.allowed.contains(action) else {return nil}
        return AgentControlCommand(publisherID:feed.publisherID,widgetID:widget.id,rowID:rowID,action:action,revision:controls.revision)
    }
    func backgroundRoleCommand(_ role:BackgroundTaskRole,task:FleetBridgeCore.BackgroundTask,row displayed:PublishedAgentRow)->AgentControlCommand? {
        guard snapshot.paired,snapshot.state != .offline,let feed=snapshot.feed,let widget=selectedWidget,
              let row=(widget.agents?.rows ?? []).first(where:{$0.id==displayed.id}) ?? widget.agents?.earlierRows?.first(where:{$0.id==displayed.id}),
              row.connected,let controls=row.backgroundControls,controls.revision==displayed.backgroundControls?.revision,
              controls.taskIDs.contains(task.id),
              row.session.background?.tasks.first(where:{$0.id==task.id})?.startedAt==task.startedAt else {return nil}
        return AgentControlCommand(publisherID:feed.publisherID,widgetID:widget.id,rowID:row.id,action:.setBackgroundTaskRole,revision:controls.revision,taskID:task.id,taskRole:role)
    }
    func perform(_ action:AgentControlAction,rowID:String?=nil)async {
        guard let command=controlCommand(action,rowID:rowID) else {message=AgentControlError.disabled.localizedDescription;return}
        await perform(command)
    }
    func perform(_ receipt:AgentControlCommand)async {
        guard !preview,!performingAction,let repository else {return}
        var command=receipt;command.id=UUID();command.issuedAt=Date()
        performingAction=true;defer {performingAction=false}
        let epoch = refreshEpoch
        do {
            let receipt = try await repository.perform(command)
            let updated = try await repository.current(receipt)
            guard epoch == refreshEpoch else { return }
            apply(updated)
            WidgetCenter.shared.reloadTimelines(ofKind: agentWidgetKind)
        } catch {
            guard epoch == refreshEpoch else { return }
            try? readLatest()
            message = error.localizedDescription
            if snapshot.paired { WidgetCenter.shared.reloadTimelines(ofKind: agentWidgetKind) }
            else { WidgetCenter.shared.reloadAllTimelines() }
        }
    }
    func showSessionDetails(_ row:PublishedAgentRow,panel:PhoneSessionPanel = .details) {
        guard let publisher=snapshot.feed?.publisherID,let widget=selectedWidget else {return}
        let route=PhoneRoute(publisherID:publisher,widgetID:widget.id,rowID:row.id)
        pendingNavigation=nil;waitingForAlert=nil
        do {try readLatest()} catch {message=error.localizedDescription;return}
        guard snapshot.paired,let feed=snapshot.feed,let latest=route.resolve(in:feed) else {return}
        showDetails(latest,route:route,panel:panel)
    }
    func showBackgroundTasks(_ row:PublishedAgentRow) {showSessionDetails(row,panel:.backgroundTasks)}
    func showEarlierDone() {
        guard let publisher=snapshot.feed?.publisherID,let widget=selectedWidget else {return}
        earlierSelection=PhoneWidgetRoute(publisherID:publisher,widgetID:widget.id)
    }
    private func showDetails(_ row:PublishedAgentRow,route:PhoneRoute,panel:PhoneSessionPanel = .details) {
        sessionPanel=panel;selectedRoute=route;selectedSession=row;navigationMessage=nil
    }
}
