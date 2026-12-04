import Combine
import FleetBridgeCore
import Foundation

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
    private let defaults: UserDefaults
    private let service: DesktopFleetService
    private let launcher = DesktopSessionLauncher.live
    private let credentials: any DesktopFleetCredentials
    private let publishedClient: PhoneFeedClient
    private var pairing: PhonePairing?
    private var sourceGeneration = UUID()

    init(preview: Bool, defaults: UserDefaults = .standard,
         credentials: any DesktopFleetCredentials = KeychainDesktopFleetCredentials(),
         publishedClient: PhoneFeedClient = PhoneFeedClient(), service: DesktopFleetService? = nil) {
        self.preview = preview
        self.defaults = defaults
        self.credentials = credentials
        self.publishedClient = publishedClient
        self.service = service ?? DesktopFleetService()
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
    var canSwitchFleet: Bool { !preview && !performingAction && !editingMachines && !connecting }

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
            markOffline(error)
        }
    }

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(5)) } catch { break }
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

    func perform(_ receipt: AgentControlCommand) async {
        guard !controlsBusy, publisherID == receipt.publisherID, selectedView?.id == receipt.widgetID else { return }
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
        }
    }

    func open(_ row: PublishedAgentRow) async -> DesktopOpenResult {
        guard !preview, openingID == nil else { return .unavailable }
        openingID = row.id
        defer { openingID = nil }
        let preferredRoute = defaults.string(forKey: "openSessionsIn").flatMap(DesktopOpenPreference.init(rawValue:)) ?? .native
        let preference: DesktopOpenPreference = source == .local ? preferredRoute : .native
        let clientLabel = defaults.string(forKey: "rexClientLabel")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        message = nil
        let result = await launcher.open(row, prefer: preference, snapshot: offline ? nil : snapshot, clientLabel: clientLabel)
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
    }

    private func apply(_ value: FleetBridgeSnapshot) {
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
    }

    private func markOffline(_ error: Error) {
        offline = true
        if error as? PhoneFetchError == .unauthorized {
            publishedFeed = nil
            connectionError = "The publishing Mac revoked this pairing. Pair again in Fleet settings."
        } else {
            connectionError = error.localizedDescription
        }
    }

    private func reloadPreferences() {
        guard let publisherID, let selectedView else { return }
        preferences = .load(publisher: publisherID, list: selectedView.id, from: defaults)
    }
}
