import Foundation
import WidgetKit
import FleetBridgeCore

@available(iOS 26.0, *)
struct PhoneWidgetRefresh: Sendable {
    enum Status: Equatable {
        case off, waitingForWidgets, awaitingPublisher, ready
    }

    static var environment: AgentPushEnvironment? {
        switch Bundle.main.object(forInfoDictionaryKey: "CommandoreAPNSEnvironment") as? String {
        case "development": return .sandbox
        case "production": return .production
        default: return nil
        }
    }

    let repository: PhoneRepository
    let environment: AgentPushEnvironment
    let send: @Sendable (WidgetRefreshRegistration, PhonePairing) async throws -> WidgetRefreshReceipt

    static func live(repository: PhoneRepository? = nil) -> Self? {
        guard let environment, let repository = repository ?? (try? PhoneRepository.live()) else { return nil }
        let client = PhoneFeedClient()
        return Self(repository: repository, environment: environment,
                    send: { try await client.registerWidgetRefresh($0, pairing: $1) })
    }

    private struct State: Codable {
        var enabled = false
        var deviceID = UUID()
        var revision: UInt64 = 0
        var options: WidgetRefreshOptions?
        var generation: UUID?
        var request: WidgetRefreshRegistration?
        var attemptedAt: Date?
        var acceptedAt: Date?
        var receipt: WidgetRefreshReceipt?
    }

    private var coordinator: PhoneRepositoryCoordinator { .init(directory: repository.cache.directory) }
    private var file: URL { coordinator.directory.appendingPathComponent("widget-refresh.json") }

    var enabled: Bool { (try? coordinator.withLock { try load().enabled }) ?? false }

    var needsRemoval: Bool {
        (try? coordinator.withLock {
            let state = try load()
            return state.enabled || state.request?.options != nil || state.receipt?.registered == true
                || (state.request != nil && state.acceptedAt == nil)
        }) ?? false
    }

    func setEnabled(_ enabled: Bool) throws {
        try coordinator.withLock {
            var state = try load()
            guard state.enabled != enabled else { return }
            state.enabled = enabled
            try save(state)
        }
    }

    func updateFromWidgetKit() async -> Status {
        guard enabled else { return await synchronize() }
        guard let configurations = try? await WidgetCenter.shared.currentConfigurations() else {
            return await synchronize()
        }
        let info = await WidgetCenter.shared.currentPushInfo
        return await update(token: info?.token, kinds: Self.kinds(in: configurations))
    }

    static func kinds(in configurations: [WidgetInfo]) -> Set<WidgetRefreshKind> {
        Set(configurations.compactMap { widget in
            switch widget.kind {
            case "dev.commandore.mobile.agents": return .agents
            case PhoneDeviceWidgetKind.nowPlaying.rawValue: return .nowPlaying
            case PhoneDeviceWidgetKind.system.rawValue: return .system
            default: return nil
            }
        })
    }

    func update(token: Data?, kinds: Set<WidgetRefreshKind>) async -> Status {
        if !kinds.isEmpty, token == nil { return enabled ? .waitingForWidgets : await synchronize() }
        do {
            try coordinator.withLock {
                var state = try load()
                if let token, !kinds.isEmpty, state.enabled {
                    let options = WidgetRefreshOptions(deviceToken: token.map { String(format: "%02x", $0) }.joined(),
                                                       environment: environment, kinds: kinds)
                    guard options.isValid else { throw FleetBridgeError.invalid }
                    state.options = options
                } else {
                    state.options = nil
                }
                try save(state)
            }
            return await synchronize()
        } catch { return .awaitingPublisher }
    }

    func renewIfNeeded() async {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let due = (try? coordinator.withLock {
            let state = try load()
            let now = Date()
            if let generation = state.generation, try coordinator.generation() == generation,
               let acceptedAt = state.acceptedAt, (0..<(24 * 3600)).contains(now.timeIntervalSince(acceptedAt)),
               let options = state.options, state.enabled, state.request?.options == options,
               state.receipt?.deliveryConfigured == true { return false }
            return true
        }) ?? false
        if due { _ = await synchronize() }
    }

    /// Reuse the last WidgetKit token for occasional lease renewal during ordinary timeline reloads.
    func synchronize() async -> Status {
        guard FileManager.default.fileExists(atPath: file.path), needsRemoval else { return .off }
        do {
            guard let context = try repository.widgetRefreshContext() else { return enabled ? .awaitingPublisher : .off }
            let (request, status) = try begin(publisherID: context.publisherID, generation: context.generation)
            guard let request else { return status }
            let receipt = try await send(request, context.pairing)
            return try coordinator.withLock {
                guard try coordinator.generation() == context.generation else { return .off }
                var state = try load()
                guard state.request == request else { return statusFor(state) }
                state.receipt = receipt
                state.acceptedAt = Date()
                try save(state)
                return statusFor(state)
            }
        } catch { return .awaitingPublisher }
    }

    private func begin(publisherID: UUID, generation: UUID) throws -> (WidgetRefreshRegistration?, Status) {
        try coordinator.withLock {
            guard try coordinator.generation() == generation else { return (nil, .off) }
            var state = try load()
            if state.generation != generation {
                state.generation = generation
                state.request = nil
                state.receipt = nil
                state.attemptedAt = nil
                state.acceptedAt = nil
            }
            let options = state.enabled ? state.options : nil
            if options == nil, state.request?.options == nil, state.receipt?.registered != true,
               state.request == nil || state.acceptedAt != nil {
                return (nil, statusFor(state))
            }

            let now = Date()
            if let previous = state.request, previous.options == options, previous.publisherID == publisherID {
                if let acceptedAt = state.acceptedAt, (0..<(24 * 3600)).contains(now.timeIntervalSince(acceptedAt)),
                   options == nil || state.receipt?.deliveryConfigured == true { return (nil, statusFor(state)) }
                if let attemptedAt = state.attemptedAt, (0..<120).contains(now.timeIntervalSince(attemptedAt)) {
                    return (nil, statusFor(state))
                }
            }

            state.revision = max(state.revision + 1, UInt64(now.timeIntervalSince1970 * 1000))
            let request = WidgetRefreshRegistration(publisherID: publisherID, deviceID: state.deviceID,
                                                    revision: state.revision, options: options)
            state.request = request
            state.attemptedAt = now
            state.acceptedAt = nil
            try save(state)
            return (request, statusFor(state))
        }
    }

    private func statusFor(_ state: State) -> Status {
        if !state.enabled {
            return state.receipt?.registered == true ? .awaitingPublisher : .off
        }
        guard state.options != nil else { return .waitingForWidgets }
        guard state.acceptedAt != nil, state.receipt?.registered == true,
              state.receipt?.deliveryConfigured == true else { return .awaitingPublisher }
        return .ready
    }

    private func load() throws -> State {
        guard FileManager.default.fileExists(atPath: file.path) else { return State() }
        return try JSONDecoder().decode(State.self, from: Data(contentsOf: file))
    }

    private func save(_ state: State) throws {
        try JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

@available(iOS 26.0, *)
struct CommandoreWidgetPushHandler: WidgetPushHandler {
    func pushTokenDidChange(_ pushInfo: WidgetPushInfo, widgets: [WidgetInfo]) {
        let kinds = PhoneWidgetRefresh.kinds(in: widgets)
        let token = pushInfo.token
        Task { _ = await PhoneWidgetRefresh.live()?.update(token: token, kinds: kinds) }
    }
}
