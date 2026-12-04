import Combine
import FleetBridgeCore
import Foundation
import OSLog
import UserNotifications

@MainActor final class DesktopAgentNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    struct Preferences {
        var needsYou = false
        var done = false

        fileprivate subscript(kind: AgentAlertKind) -> Bool {
            get { kind == .needsYou ? needsYou : done }
            set {
                switch kind {
                case .needsYou: needsYou = newValue
                case .done: done = newValue
                }
            }
        }
    }

    struct Context: Equatable {
        let source: DesktopFleetSource
        let fleetID: UUID
        let listID: UUID
    }

    struct Route: Equatable {
        let context: Context
        let rowID: String

        init(context: Context, rowID: String) {
            self.context = context
            self.rowID = rowID
        }

        init?(userInfo: [AnyHashable: Any]) {
            guard let route = userInfo["commandore-agent-route"] as? [String: String],
                  let source = route["source"].flatMap(DesktopFleetSource.init(rawValue:)),
                  let fleetID = route["fleet"].flatMap(UUID.init(uuidString:)),
                  let listID = route["list"].flatMap(UUID.init(uuidString:)),
                  let rowID = route["row"], !rowID.isEmpty else { return nil }
            self.init(context: Context(source: source, fleetID: fleetID, listID: listID), rowID: rowID)
        }

        fileprivate var userInfo: [AnyHashable: Any] {
            ["commandore-agent-route": [
                "source": context.source.rawValue, "fleet": context.fleetID.uuidString,
                "list": context.listID.uuidString, "row": rowID
            ]]
        }
    }

    struct Row {
        let id: String
        fileprivate let hostID: String
        fileprivate let session: AgentSession
        fileprivate let connected: Bool
        fileprivate let completionPending: Bool
        fileprivate let sourceObservedAt: Date?

        init(row: SessionRow, sourceObservedAt: Date?) {
            id = row.id
            hostID = row.hostID
            session = row.session
            connected = row.connected
            completionPending = row.completionPending
            self.sourceObservedAt = sourceObservedAt
        }

        init(row: PublishedAgentRow) {
            id = row.id
            hostID = row.hostID
            session = row.session
            connected = row.connected
            completionPending = row.completionPending
            sourceObservedAt = row.sourceObservedAt
        }

        fileprivate var kind: AgentAlertKind? {
            if session.state == .needsAttention { return .needsYou }
            if completionPending, session.backgroundCompletionCandidate.state == .finished, session.goalBlocked != true { return .done }
            return nil
        }
    }

    struct Event {
        let kind: AgentAlertKind
        let route: Route
        let title: String
        let status: String?
        fileprivate let hostID: String
        fileprivate let updatedAt: Date

        fileprivate init(kind: AgentAlertKind, context: Context, row: Row, at now: Date) {
            self.kind = kind
            route = Route(context: context, rowID: row.id)
            hostID = row.hostID
            updatedAt = row.session.updatedAt
            let name = row.session.title.isEmpty ? "Agent" : row.session.title
            title = kind == .needsYou ? "\(name) needs you" : "\(name) finished"
            // Match the short, provider-independent statuses used by the phone notification.
            switch (kind, row.session.activity) {
            case (.needsYou, "Approval needed"): status = "Waiting for approval"
            case (.needsYou, "Input needed"): status = "Waiting for input"
            case (.needsYou, "Background agent needs input"): status = "Background agent needs input"
            case (.done, "Turn completed"): status = "Turn completed"
            case (.needsYou, _) where row.session.background?.activeTasks.contains(where: {
                $0.status == .needsAttention && $0.isVerified(at: now)
            }) == true:
                status = "Background agent needs input"
            default: status = nil
            }
        }

        fileprivate var request: UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = title
            if let status { content.body = status }
            content.sound = .default
            content.userInfo = route.userInfo
            content.threadIdentifier = "commandore-agent-alerts"
            return UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        }
    }

    struct Transitions {
        private struct Reading {
            let observedAt: Date
            let rows: [String: Row]
        }

        private(set) var context: Context?
        private var readings: [String: Reading] = [:]

        mutating func update(context: Context, rows: [Row], sourceObservations: [String: Date]? = nil,
                             at now: Date) -> [Event] {
            if self.context != context {
                self.context = context
                readings = [:]
            }

            let observations = sourceObservations ?? Dictionary(rows.compactMap { row in
                row.connected ? row.sourceObservedAt.map { (row.hostID, $0) } : nil
            }, uniquingKeysWith: max)
            let byHost = Dictionary(grouping: rows, by: \.hostID)
            var nextReadings: [String: Reading] = [:]
            var events: [Event] = []
            for (hostID, observedAt) in observations where Self.fresh(observedAt, at: now) {
                let prior = readings[hostID]
                if let prior, observedAt < prior.observedAt, Self.fresh(prior.observedAt, at: now) {
                    // An older in-flight response cannot roll back a live source.
                    nextReadings[hostID] = prior
                    continue
                }
                let hostRows = byHost[hostID] ?? []
                let indexed = Dictionary(hostRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                nextReadings[hostID] = Reading(observedAt: observedAt, rows: indexed)
                guard let prior, observedAt > prior.observedAt, Self.fresh(prior.observedAt, at: now) else { continue }
                for row in indexed.values {
                    guard let kind = row.kind, row.connected, row.sourceObservedAt == observedAt,
                          Self.fresh(row.session.updatedAt, at: now), row.session.updatedAt > prior.observedAt else { continue }
                    if let before = prior.rows[row.id] {
                        guard before.connected, before.sourceObservedAt == prior.observedAt,
                              row.session.updatedAt > before.session.updatedAt else { continue }
                        // Needs You is a state transition. A later unread Done receipt can belong to
                        // another turn that both desktop polls missed while it was running.
                        if kind == .needsYou && before.kind == .needsYou { continue }
                    }
                    events.append(Event(kind: kind, context: context, row: row, at: now))
                }
            }
            readings = nextReadings
            return events.sorted { $0.route.rowID < $1.route.rowID }
        }

        fileprivate func contains(_ event: Event, at now: Date) -> Bool {
            guard context == event.route.context, Self.fresh(event.updatedAt, at: now),
                  let reading = readings[event.hostID], Self.fresh(reading.observedAt, at: now),
                  let row = reading.rows[event.route.rowID], row.connected, row.sourceObservedAt == reading.observedAt else { return false }
            return row.kind == event.kind && row.session.updatedAt == event.updatedAt
        }

        private static func fresh(_ date: Date, at now: Date) -> Bool {
            (-60...90).contains(now.timeIntervalSince(date))
        }
    }

    enum Permission { case notDetermined, allowed, denied }

    @Published private(set) var preferences: Preferences
    @Published private(set) var permissionRequired = false
    @Published private(set) var requestingPermission = false
    @Published private(set) var errorMessage: String?

    private let defaults: UserDefaults
    private let authorization: () async -> Permission
    private let requestPermission: () async throws -> Bool
    private let deliver: (UNNotificationRequest) async throws -> Void
    private let log = Logger(subsystem: "dev.commandore.macos", category: "AgentNotifications")
    private var transitions = Transitions()
    private var deliveryEpoch = UUID()
    private var openAlert: ((Route) -> Void)?
    private var pendingRoute: Route?

    static func live(defaults: UserDefaults = .standard) -> DesktopAgentNotifications {
        let center = UNUserNotificationCenter.current()
        let notifications = DesktopAgentNotifications(defaults: defaults, authorization: {
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined: return .notDetermined
            case .authorized, .provisional: return .allowed
            default: return .denied
            }
        }, requestPermission: {
            try await center.requestAuthorization(options: [.alert, .sound])
        }, deliver: {
            try await center.add($0)
        })
        center.delegate = notifications
        return notifications
    }

    init(defaults: UserDefaults, authorization: @escaping () async -> Permission,
         requestPermission: @escaping () async throws -> Bool,
         deliver: @escaping (UNNotificationRequest) async throws -> Void) {
        self.defaults = defaults
        self.authorization = authorization
        self.requestPermission = requestPermission
        self.deliver = deliver
        preferences = Preferences(needsYou: defaults.bool(forKey: Self.key(.needsYou)),
                                  done: defaults.bool(forKey: Self.key(.done)))
        super.init()
    }

    func refreshPermission() async {
        let permission = await authorization()
        guard !requestingPermission else { return }
        updatePermission(permission)
    }

    func set(_ kind: AgentAlertKind, enabled: Bool) async {
        guard enabled != preferences[kind] else { return }
        errorMessage = nil
        if enabled {
            guard !requestingPermission else { return }
            requestingPermission = true
            defer { requestingPermission = false }
            do {
                var permission = await authorization()
                if permission == .notDetermined {
                    permission = try await requestPermission() ? .allowed : .denied
                }
                updatePermission(permission)
                guard permission == .allowed else { return }
            } catch {
                errorMessage = "Commandore couldn’t request notification permission. Try again."
                return
            }
        }
        defaults.set(enabled, forKey: Self.key(kind))
        preferences[kind] = enabled
    }

    func reset() {
        transitions = Transitions()
        deliveryEpoch = UUID()
    }

    func observe(context: Context, rows: [Row], sourceObservations: [String: Date]? = nil, at now: Date) {
        if transitions.context != context { reset() }
        let events = transitions.update(context: context, rows: rows, sourceObservations: sourceObservations, at: now)
            .filter { preferences[$0.kind] }
        guard !events.isEmpty else { return }
        let epoch = deliveryEpoch
        Task { [weak self] in await self?.deliver(events, epoch: epoch) }
    }

    func connect(openAlert: @escaping (Route) -> Void) {
        self.openAlert = openAlert
        if let pendingRoute {
            self.pendingRoute = nil
            openAlert(pendingRoute)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let route = Route(userInfo: response.notification.request.content.userInfo) else { return }
        await open(route)
    }

    private func open(_ route: Route) {
        if let openAlert { openAlert(route) }
        else { pendingRoute = route }
    }

    private func deliver(_ events: [Event], epoch: UUID) async {
        let permission = await authorization()
        guard epoch == deliveryEpoch else { return }
        if !requestingPermission { updatePermission(permission) }
        guard permission == .allowed else { return }
        for event in events {
            guard epoch == deliveryEpoch, preferences[event.kind], transitions.contains(event, at: Date()) else { continue }
            do { try await deliver(event.request) }
            catch { log.error("Agent notification delivery failed. \(error.localizedDescription, privacy: .private)") }
        }
    }

    private func updatePermission(_ permission: Permission) {
        permissionRequired = permission == .denied || (permission == .notDetermined && (preferences.needsYou || preferences.done))
    }

    private static func key(_ kind: AgentAlertKind) -> String { "agentNotifications.\(kind.rawValue)" }
}
