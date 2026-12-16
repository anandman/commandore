import Foundation
import WidgetKit
import FleetBridgeCore

@available(iOS 26.0, *)
struct PhoneWidgetRefresh: Sendable {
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
        var deviceID = UUID()
        var revision: UInt64 = 0
        var options: WidgetRefreshOptions?
        var generation: UUID?
        var unpairingGeneration: UUID?
        var request: WidgetRefreshRegistration?
        var attemptedAt: Date?
        var acceptedAt: Date?
        var receipt: WidgetRefreshReceipt?

        var mayBeRegistered: Bool {
            request?.options != nil || receipt?.registered == true || (request != nil && acceptedAt == nil)
        }
    }

    private var coordinator: PhoneRepositoryCoordinator { .init(directory: repository.cache.directory) }
    private var file: URL { coordinator.directory.appendingPathComponent("widget-refresh.json") }

    /// Suppress token callbacks for this pairing before sending its final removal request.
    func prepareForUnpair() -> Bool {
        (try? coordinator.withLock {
            var state = try load()
            let generation = try coordinator.generation()
            state.unpairingGeneration = generation
            try save(state)
            return state.generation == generation && state.mayBeRegistered
        }) ?? false
    }

    func updateFromWidgetKit() async {
        guard let configurations = try? await WidgetCenter.shared.currentConfigurations() else {
            await synchronize()
            return
        }
        let kinds = Self.kinds(in: configurations)
        let token = kinds.isEmpty ? nil : await WidgetCenter.shared.currentPushInfo?.token
        await update(token: token, kinds: kinds)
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

    func update(token: Data?, kinds: Set<WidgetRefreshKind>) async {
        let options: WidgetRefreshOptions?
        if kinds.isEmpty {
            options = nil
        } else {
            guard let token else { return }
            let proposed = WidgetRefreshOptions(deviceToken: token.map { String(format: "%02x", $0) }.joined(),
                                                environment: environment, kinds: kinds)
            guard proposed.isValid else { return }
            options = proposed
        }
        do {
            try coordinator.withLock {
                var state = try load()
                if state.options != options {
                    state.options = options
                    try save(state)
                }
            }
        } catch { return }
        await synchronize()
    }

    func renewIfNeeded() async {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let due = (try? coordinator.withLock {
            let state = try load()
            let now = Date()
            if let generation = state.generation, try coordinator.generation() == generation,
               state.unpairingGeneration != generation, let options = state.options,
               let acceptedAt = state.acceptedAt, (0..<(24 * 3600)).contains(now.timeIntervalSince(acceptedAt)),
               state.request?.options == options, state.receipt?.registered == true { return false }
            return state.options != nil || state.mayBeRegistered
        }) ?? false
        if due { await synchronize() }
    }

    /// Reuse the WidgetKit token for occasional lease renewal during ordinary timeline reloads.
    func synchronize() async {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            guard let context = try repository.widgetRefreshContext(),
                  let request = try begin(publisherID: context.publisherID, generation: context.generation) else { return }
            let receipt = try await send(request, context.pairing)
            try coordinator.withLock {
                guard try coordinator.generation() == context.generation else { return }
                var state = try load()
                guard state.request == request else { return }
                state.receipt = receipt
                state.acceptedAt = Date()
                try save(state)
            }
        } catch {
            // Scheduled refresh stays available while the hub can't register a push token.
        }
    }

    private func begin(publisherID: UUID, generation: UUID) throws -> WidgetRefreshRegistration? {
        try coordinator.withLock {
            guard try coordinator.generation() == generation else { return nil }
            var state = try load()
            if state.generation != generation {
                state.generation = generation
                state.request = nil
                state.receipt = nil
                state.attemptedAt = nil
                state.acceptedAt = nil
            }
            let options = state.unpairingGeneration == generation ? nil : state.options
            guard options != nil || state.mayBeRegistered else { return nil }

            let now = Date()
            if let previous = state.request, previous.options == options, previous.publisherID == publisherID {
                if let acceptedAt = state.acceptedAt, (0..<(24 * 3600)).contains(now.timeIntervalSince(acceptedAt)),
                   state.receipt?.registered == (options != nil) { return nil }
                if let attemptedAt = state.attemptedAt, (0..<120).contains(now.timeIntervalSince(attemptedAt)) {
                    return nil
                }
            }

            state.revision = max(state.revision + 1, UInt64(now.timeIntervalSince1970 * 1000))
            let request = WidgetRefreshRegistration(publisherID: publisherID, deviceID: state.deviceID,
                                                    revision: state.revision, options: options)
            state.request = request
            state.attemptedAt = now
            state.acceptedAt = nil
            try save(state)
            return request
        }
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
        Task { await PhoneWidgetRefresh.live()?.update(token: token, kinds: kinds) }
    }
}
