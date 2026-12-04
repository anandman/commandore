import Combine
import FleetBridgeCore
import Foundation

@MainActor final class DesktopFleetStore: ObservableObject {
    @Published private(set) var snapshot: FleetBridgeSnapshot?
    @Published private(set) var offline = false
    @Published private(set) var refreshing = false
    @Published private(set) var performingAction = false
    @Published private(set) var preferences = PhoneAgentPreferences()
    @Published private(set) var viewID: UUID?
    @Published private(set) var compact: Bool
    @Published private(set) var openingID: String?
    @Published var message: String?

    let preview: Bool
    private let defaults: UserDefaults
    private let service = DesktopFleetService()
    private let launcher = DesktopSessionLauncher.live

    init(preview: Bool, defaults: UserDefaults = .standard) {
        self.preview = preview
        self.defaults = defaults
        viewID = defaults.string(forKey: "selectedAgentList").flatMap(UUID.init(uuidString:))
        compact = defaults.object(forKey: "compactAgentRows") as? Bool ?? true
    }

    var views: [AgentView] {
        guard let configuration = snapshot?.state.configuration else { return [] }
        let published = configuration.views.filter(\.published)
        return published.isEmpty ? configuration.views.filter { $0.id == configuration.fleetViewID } : published
    }

    var selectedView: AgentView? {
        views.first { $0.id == viewID } ?? views.first
    }

    var localCollectionProblem: String? { snapshot?.state.feeds["local"]?.error }

    var controlsBusy: Bool { preview || offline || refreshing || performingAction }

    func selectView(_ id: UUID?) {
        viewID = id
        defaults.set(id?.uuidString, forKey: "selectedAgentList")
        reloadPreferences()
    }

    func setCompact(_ compact: Bool) {
        self.compact = compact
        defaults.set(compact, forKey: "compactAgentRows")
    }

    func setPreference<Value>(_ keyPath: WritableKeyPath<PhoneAgentPreferences, Value>, to value: Value) {
        preferences[keyPath: keyPath] = value
        if let publisher = snapshot?.state.configuration.publishing.publisherID, let view = selectedView {
            preferences.save(publisher: publisher, list: view.id, in: defaults)
        }
    }

    func agents(at now: Date) -> PublishedAgents? {
        if preview { return PhoneFixtures.feed(at: now, includeControls: true).widgets.first?.agents }
        guard let snapshot, let selectedView else { return nil }
        return snapshot.agents(for: selectedView, local: true, at: now)
    }

    func refresh() async {
        guard !preview, !refreshing, !performingAction else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            let client = try await service.client()
            apply(try await client.snapshot())
        } catch is CancellationError {
            return
        } catch {
            offline = true
        }
    }

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(5)) } catch { break }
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
        guard !controlsBusy, let selectedView, selectedView.id == receipt.widgetID else { return }
        performingAction = true
        defer { performingAction = false }
        var command = receipt
        command.issuedAt = Date()
        do {
            let client = try await service.client()
            apply(try await client.perform(command, view: selectedView))
            message = nil
        } catch {
            message = error.localizedDescription
            if let client = try? await service.client(), let latest = try? await client.snapshot() {
                apply(latest)
            } else {
                offline = true
            }
        }
    }

    func open(_ row: PublishedAgentRow) async -> DesktopOpenResult {
        guard !preview, openingID == nil else { return .unavailable }
        openingID = row.id
        defer { openingID = nil }
        let preference = defaults.string(forKey: "openSessionsIn").flatMap(DesktopOpenPreference.init(rawValue:)) ?? .native
        let clientLabel = defaults.string(forKey: "rexClientLabel")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        message = nil
        let result = await launcher.open(row, prefer: preference, snapshot: offline ? nil : snapshot, clientLabel: clientLabel)
        if result == .nativeFallback { message = "Opened in the provider app. No Rex pane could be opened." }
        return result
    }

    private func command(_ action: AgentControlAction, revision: String, rowID: String?) -> AgentControlCommand? {
        guard let snapshot, let selectedView else { return nil }
        return AgentControlCommand(publisherID: snapshot.state.configuration.publishing.publisherID,
                                   widgetID: selectedView.id, rowID: rowID, action: action, revision: revision)
    }

    private func apply(_ value: FleetBridgeSnapshot) {
        let previousPublisher = snapshot?.state.configuration.publishing.publisherID
        let previousViewID = selectedView?.id
        snapshot = value
        offline = false
        if previousPublisher != value.state.configuration.publishing.publisherID || previousViewID != selectedView?.id {
            reloadPreferences()
        }
    }

    private func reloadPreferences() {
        guard let publisher = snapshot?.state.configuration.publishing.publisherID, let selectedView else { return }
        preferences = .load(publisher: publisher, list: selectedView.id, from: defaults)
    }
}
