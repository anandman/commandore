import Combine
import FleetBridgeCore
import Foundation
import WidgetKit

enum DesktopFleetSource: String {
    case local, published

    var selectionKey: String { self == .local ? "selectedAgentList" : "selectedPublishedAgentList" }
}

struct DesktopAgentList: Identifiable {
    let id: UUID
    let name: String
}

@MainActor final class DesktopFleetStore: ObservableObject {
    @Published private(set) var snapshot: FleetBridgeSnapshot?
    @Published private(set) var publishedFeed: PublishedWidgetFeed?
    @Published private(set) var source: DesktopFleetSource
    @Published private(set) var pairedHost: String?
    @Published private(set) var offline = false
    @Published private(set) var connectionError: String?
    @Published private(set) var refreshing = false
    @Published private(set) var connecting = false
    @Published private(set) var editingMachines = false
    @Published private(set) var performingAction = false
    @Published private(set) var preferences = PhoneAgentPreferences()
    @Published private(set) var viewID: UUID?
    @Published private(set) var compact: Bool
    @Published private(set) var openingID: String?
    @Published var message: String?

    let preview: Bool
    let notifications: DesktopAgentNotifications?
    private let widgetExchange: DesktopWidgetExchange?
    private var monitor: Task<Void, Never>?
    private var widgetObserver: (any DispatchSourceFileSystemObject)?
    private var checkingWidgetRequests = false
    private let defaults: UserDefaults
    private let service: DesktopFleetService
    private let launcher = DesktopSessionLauncher.live
    private let credentials: any DesktopFleetCredentials
    private let publishedClient: PhoneFeedClient
    private var pairing: PhonePairing?
    private var sourceGeneration = UUID()

    init(preview: Bool, defaults: UserDefaults = .standard,
         credentials: any DesktopFleetCredentials = KeychainDesktopFleetCredentials(),
         publishedClient: PhoneFeedClient = PhoneFeedClient(), service: DesktopFleetService? = nil,
         notifications: DesktopAgentNotifications? = nil, widgetExchange: DesktopWidgetExchange? = nil) {
        self.preview = preview
        self.defaults = defaults
        self.credentials = credentials
        self.publishedClient = publishedClient
        self.service = service ?? DesktopFleetService()
        self.notifications = notifications
        self.widgetExchange = widgetExchange
        let selectedSource = defaults.string(forKey: "fleetSource").flatMap(DesktopFleetSource.init(rawValue:)) ?? .local
        source = selectedSource
        viewID = defaults.string(forKey: selectedSource.selectionKey).flatMap(UUID.init(uuidString:))
        compact = defaults.object(forKey: "compactAgentRows") as? Bool ?? true
        if !preview {
            do {
                pairing = try credentials.load()
                pairedHost = pairing?.endpointURL.host()
            } catch {
                if selectedSource == .published { connectionError = error.localizedDescription }
            }
        }
    }

    deinit {
        monitor?.cancel()
        widgetObserver?.cancel()
    }

    var views: [DesktopAgentList] {
        if source == .published {
            return publishedFeed?.widgets.compactMap { item in
                item.agents == nil ? nil : DesktopAgentList(id: item.id, name: item.name)
            } ?? []
        }
        guard let configuration = snapshot?.state.configuration else { return [] }
        let published = configuration.views.filter(\.published)
        let lists = published.isEmpty ? configuration.views.filter { $0.id == configuration.fleetViewID } : published
        return lists.map { DesktopAgentList(id: $0.id, name: $0.name) }
    }

    var selectedView: DesktopAgentList? {
        views.first { $0.id == viewID } ?? views.first
    }

    var sourceLabel: String {
        source == .local ? "This Mac" : (publishedFeed?.publisherName ?? pairedHost ?? "Published Fleet")
    }

    var localCollectionProblem: String? { snapshot?.state.feeds["local"]?.error }
    var localConfiguration: FleetBridgeConfiguration? { snapshot?.state.configuration }
    var controlsBusy: Bool { preview || offline || refreshing || performingAction || editingMachines || connecting }
    var canSwitchFleet: Bool { !preview && !performingAction && !editingMachines && !connecting && openingID == nil }

    private var publisherID: UUID? {
        source == .local ? snapshot?.state.configuration.publishing.publisherID : publishedFeed?.publisherID
    }

    private var localView: AgentView? {
        guard let selectedView else { return nil }
        return snapshot?.state.configuration.views.first { $0.id == selectedView.id }
    }

    func selectView(_ id: UUID?) {
        viewID = id
        defaults.set(id?.uuidString, forKey: source.selectionKey)
        reloadPreferences()
        notifications?.reset()
        publishWidgetSnapshot()
    }

    func selectSource(_ next: DesktopFleetSource) {
        guard canSwitchFleet, next != source else { return }
        switchSource(to: next)
        Task { await refresh() }
    }

    func pair(_ text: String) async throws {
        guard canSwitchFleet else { throw FleetBridgeError.unavailable }
        let candidate: PhonePairing
        do { candidate = try PhonePairing.decode(Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)) }
        catch { throw DesktopFleetError.invalidPairing }
        connecting = true
        defer { connecting = false }
        let feed: PublishedWidgetFeed
        do { feed = try await publishedClient.fetch(candidate) }
        catch PhoneFetchError.unauthorized { throw DesktopFleetError.invalidPairing }
        try Task.checkCancellation()
        try credentials.save(candidate)
        pairing = candidate
        pairedHost = candidate.endpointURL.host()
        switchSource(to: .published)
        apply(feed)
    }

    func forgetFleet() throws {
        guard canSwitchFleet else { return }
        try credentials.remove()
        pairing = nil
        pairedHost = nil
        if source == .published {
            switchSource(to: .local)
            Task { await refresh() }
        }
    }

    func localPairingCode() async throws -> String {
        guard source == .local, !preview else { throw DesktopFleetError.missingPairing }
        let client = try await service.client()
        guard let value = try await client.pairing() else { throw DesktopFleetError.missingPairing }
        return String(decoding: try value.encoded(), as: UTF8.self)
    }

    func setCompact(_ compact: Bool) {
        self.compact = compact
        defaults.set(compact, forKey: "compactAgentRows")
    }

    func setPreference<Value>(_ keyPath: WritableKeyPath<PhoneAgentPreferences, Value>, to value: Value) {
        preferences[keyPath: keyPath] = value
        if let publisherID, let selectedView {
            preferences.save(publisher: publisherID, list: selectedView.id, in: defaults)
        }
        publishWidgetSnapshot()
    }

    func agents(at now: Date) -> PublishedAgents? {
        if preview { return PhoneFixtures.feed(at: now, includeControls: true).widgets.first?.agents }
        if source == .published {
            return publishedFeed?.widgets.first { $0.id == selectedView?.id }?.agents
        }
        guard let snapshot, let localView else { return nil }
        return snapshot.agents(for: localView, local: true, at: now)
    }

    func refresh() async {
        guard !preview, !refreshing, !performingAction, !editingMachines, !connecting else { return }
        let generation = sourceGeneration
        refreshing = true
        defer { if generation == sourceGeneration { refreshing = false } }
        do {
            if source == .published {
                guard let pairing else { throw DesktopFleetError.missingPairing }
                let feed = try await publishedClient.fetch(pairing)
                guard generation == sourceGeneration else { return }
                apply(feed)
            } else {
                let client = try await service.client()
                let latest = try await client.snapshot()
                guard generation == sourceGeneration else { return }
                apply(latest)
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == sourceGeneration else { return }
            if source == .local { service.invalidateClient() }
            markOffline(error)
        }
    }

    func startMonitoring() {
        guard !preview, monitor == nil else { return }
        notifications?.connect { [weak self] route in
            Task { await self?.openNotification(route) }
        }
        widgetObserver = try? widgetExchange?.watchRequests { [weak self] in
            Task { await self?.processWidgetRequests() }
        }
        monitor = Task { [weak self] in
            await self?.notifications?.refreshPermission()
            while self != nil && !Task.isCancelled {
                await self?.processWidgetRequests()
                await self?.refresh()
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
            }
        }
    }

    func handleLink(_ url: URL) async {
        guard !preview, let link = DesktopAgentLink(url: url) else { return }
        await waitForFleet()
        guard link.publisherID == publisherID else { return }
        await openRow(id: link.rowID, listID: link.listID)
    }

    private func waitForFleet() async {
        if !refreshing { await refresh() }
        for _ in 0..<100 where refreshing {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private func openRow(id: String, listID: UUID) async {
        guard views.contains(where: { $0.id == listID }) else { return }
        if selectedView?.id != listID { selectView(listID) }
        guard let agents = agents(at: Date()),
              let row = (agents.rows + (agents.earlierRows ?? [])).first(where: { $0.id == id }) else { return }
        if await open(row) == .unavailable { message = "This session has no available link." }
    }

    private func openNotification(_ route: DesktopAgentNotifications.Route) async {
        await waitForFleet()
        guard let current = notificationContext, current.source == route.context.source,
              current.fleetID == route.context.fleetID else { return }
        await openRow(id: route.rowID, listID: route.context.listID)
    }

    private var notificationContext: DesktopAgentNotifications.Context? {
        guard let selectedView, let fleetID = publisherID else { return nil }
        return .init(source: source, fleetID: fleetID, listID: selectedView.id)
    }

    private func observeNotifications() {
        guard let notifications, let context = notificationContext, !offline else { return }
        let now = Date()
        if source == .local, let snapshot, let localView {
            let sources = Dictionary(grouping: snapshot.state.feeds.values.compactMap { feed in
                feed.connected ? feed.snapshot : nil
            }, by: { $0.host.id })
            let observed = sources.compactMapValues { $0.count == 1 ? $0.first?.generatedAt : nil }
            let rows = snapshot.rows(for: localView, at: now).map {
                DesktopAgentNotifications.Row(row: $0, sourceObservedAt: observed[$0.hostID])
            }
            notifications.observe(context: context, rows: rows, sourceObservations: observed, at: now)
        } else if let agents = agents(at: now) {
            let rows = (agents.rows + (agents.earlierRows ?? [])).map(DesktopAgentNotifications.Row.init(row:))
            notifications.observe(context: context, rows: rows, at: now)
        }
    }

    private func publishWidgetSnapshot() {
        guard let exchange = widgetExchange, !preview else { return }
        let old = try? exchange.read()
        let value: DesktopWidgetSnapshot?
        let now = Date()
        if let publisherID, let selectedView, let agents = agents(at: now) {
            let view = PhoneAgentPresentation(agents, preferences: preferences, at: now)
            value = DesktopWidgetSnapshot(publisherID: publisherID, listID: selectedView.id, name: selectedView.name,
                                          rows: Array(view.rows.prefix(12)), totalCount: view.totalCount,
                                          observedAt: agents.asOf, cachedAt: now,
                                          offline: offline)
        } else {
            value = nil
        }
        do {
            try exchange.write(value)
            let changed = old.map { previous in value.map { !previous.hasSamePresentation(as: $0) } ?? true } ?? (value != nil)
            if changed { WidgetCenter.shared.reloadTimelines(ofKind: DesktopWidgetExchange.kind) }
        } catch {
            // An unavailable app group must not interrupt the Fleet window.
        }
    }

    func processWidgetRequests() async {
        guard let exchange = widgetExchange, !checkingWidgetRequests, !controlsBusy else { return }
        checkingWidgetRequests = true
        defer { checkingWidgetRequests = false }
        guard let receipts = try? exchange.pending(at: Date()) else { return }
        exchange.removeExpiredResponses(at: Date())
        for receipt in receipts {
            guard Date().timeIntervalSince(receipt.issuedAt) < 12 else {
                try? exchange.complete(receipt.id, success: false)
                continue
            }
            let success = await perform(receipt)
            try? exchange.complete(receipt.id, success: success)
        }
    }

    func withMachineEdit(_ operation: @MainActor () async throws -> String) async throws -> String {
        guard source == .local, canSwitchFleet else { throw FleetBridgeError.unavailable }
        // An earlier poll must not replace the configuration saved by this edit.
        sourceGeneration = UUID()
        refreshing = false
        editingMachines = true
        defer { editingMachines = false }
        return try await operation()
    }

    func configureMachines(_ configuration: FleetBridgeConfiguration) async throws {
        guard source == .local, editingMachines else { throw FleetBridgeError.unavailable }
        let client = try await service.client()
        do {
            apply(try await client.configure(configuration, expectedRevision: configuration.revision))
        } catch {
            if let latest = try? await client.snapshot() { apply(latest) }
            throw error
        }
    }

    func command(_ action: AgentControlAction, controls: PublishedAgentControls?, rowID: String? = nil) -> AgentControlCommand? {
        guard let controls, controls.allowed.contains(action) else { return nil }
        return command(action, revision: controls.revision, rowID: rowID)
    }

    func backgroundCommand(_ role: BackgroundTaskRole, task: FleetBridgeCore.BackgroundTask,
                           row: PublishedAgentRow) -> AgentControlCommand? {
        guard row.connected, task.status.isActive, let controls = row.backgroundControls,
              controls.taskIDs.contains(task.id) else { return nil }
        var command = command(.setBackgroundTaskRole, revision: controls.revision, rowID: row.id)
        command?.taskID = task.id
        command?.taskRole = role
        return command
    }

    @discardableResult
    func perform(_ receipt: AgentControlCommand) async -> Bool {
        guard !controlsBusy, publisherID == receipt.publisherID, selectedView?.id == receipt.widgetID else { return false }
        performingAction = true
        defer { performingAction = false }
        var command = receipt
        command.issuedAt = Date()
        do {
            if source == .published, let pairing {
                let feed = try await publishedClient.perform(command, pairing: pairing)
                guard feed.publisherID == command.publisherID else { throw AgentControlError.unconfirmed }
                apply(feed)
            } else {
                guard let localView else { throw AgentControlError.disabled }
                let client = try await service.client()
                apply(try await client.perform(command, view: localView))
            }
            message = nil
            return true
        } catch {
            message = error.localizedDescription
            if source == .published {
                do {
                    guard let pairing else { throw DesktopFleetError.missingPairing }
                    apply(try await publishedClient.fetch(pairing))
                } catch { markOffline(error) }
            } else if let client = try? await service.client(), let latest = try? await client.snapshot() {
                apply(latest)
            } else {
                markOffline(error)
            }
            return false
        }
    }

    func open(_ row: PublishedAgentRow) async -> DesktopOpenResult {
        guard !preview, openingID == nil else { return .unavailable }
        openingID = row.id
        defer { openingID = nil }
        let preference = defaults.string(forKey: "openSessionsIn").flatMap(DesktopOpenPreference.init(rawValue:)) ?? .native
        let clientLabel = defaults.string(forKey: "rexClientLabel")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        message = nil
        let result = await launcher.open(row, prefer: preference, snapshot: offline ? nil : snapshot,
                                         paired: source == .published && publishedFeed != nil && !offline,
                                         clientLabel: clientLabel)
        if result == .nativeFallback { message = "Opened in the provider app. No Rex pane could be opened." }
        return result
    }

    private func command(_ action: AgentControlAction, revision: String, rowID: String?) -> AgentControlCommand? {
        guard let publisherID, let selectedView else { return nil }
        return AgentControlCommand(publisherID: publisherID, widgetID: selectedView.id,
                                   rowID: rowID, action: action, revision: revision)
    }

    private func switchSource(to next: DesktopFleetSource) {
        sourceGeneration = UUID()
        snapshot = nil
        publishedFeed = nil
        source = next
        defaults.set(next.rawValue, forKey: "fleetSource")
        viewID = defaults.string(forKey: next.selectionKey).flatMap(UUID.init(uuidString:))
        preferences = PhoneAgentPreferences()
        refreshing = false
        offline = false
        connectionError = nil
        message = nil
        notifications?.reset()
        publishWidgetSnapshot()
    }

    private func apply(_ value: FleetBridgeSnapshot) {
        if let prior = snapshot, (prior.authorityID ?? prior.epoch) != (value.authorityID ?? value.epoch) {
            notifications?.reset()
        }
        let previousPublisher = publisherID
        let previousViewID = selectedView?.id
        snapshot = value
        finishRefresh(previousPublisher: previousPublisher, previousViewID: previousViewID)
    }

    private func apply(_ value: PublishedWidgetFeed) {
        let previousPublisher = publisherID
        let previousViewID = selectedView?.id
        publishedFeed = value
        finishRefresh(previousPublisher: previousPublisher, previousViewID: previousViewID)
    }

    private func finishRefresh(previousPublisher: UUID?, previousViewID: UUID?) {
        offline = false
        connectionError = nil
        if previousPublisher != publisherID || previousViewID != selectedView?.id { reloadPreferences() }
        observeNotifications()
        publishWidgetSnapshot()
    }

    private func markOffline(_ error: Error) {
        offline = true
        if error as? PhoneFetchError == .unauthorized {
            publishedFeed = nil
            connectionError = "The publishing Mac revoked this pairing. Pair again in Fleet settings."
        } else {
            connectionError = error.localizedDescription
        }
        notifications?.reset()
        publishWidgetSnapshot()
    }

    private func reloadPreferences() {
        guard let publisherID, let selectedView else { return }
        preferences = .load(publisher: publisherID, list: selectedView.id, from: defaults)
    }
}
