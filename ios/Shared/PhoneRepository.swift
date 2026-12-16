import Foundation
import FleetBridgeCore

protocol PhoneCredentialStore:Sendable {
    func load()throws->PhonePairing?
    func save(_ value:PhonePairing)throws
    func remove()throws
}
protocol PhoneFetching:Sendable {
    func fetch(_ pairing:PhonePairing)async throws->PublishedWidgetFeed
    func rexTab(for route: PhoneRoute, pairing: PhonePairing) async throws -> RexTabLink?
    func perform(_ command:AgentControlCommand,pairing:PhonePairing)async throws->PublishedWidgetFeed
}
extension PhoneFetching {
    func rexTab(for route: PhoneRoute, pairing: PhonePairing) async throws -> RexTabLink? { nil }
    func perform(_ command:AgentControlCommand,pairing:PhonePairing)async throws->PublishedWidgetFeed {throw AgentControlError.disabled}
}
extension PhoneFeedClient:PhoneFetching {}

struct PhoneSnapshot:Sendable {
    let feed:PublishedWidgetFeed?
    let state:PhoneConnectionState
    let lastFetchedAt:Date?
    let paired:Bool
    var actionMessage:String?=nil
    var generation: UUID? = nil
    static let empty=PhoneSnapshot(feed:nil,state:.unpaired,lastFetchedAt:nil,paired:false)
}

struct PhoneRepository:Sendable {
    let cache:PhoneSnapshotCache
    let credentials:any PhoneCredentialStore
    let client:any PhoneFetching
    static func appGroupIdentifier(in info:[String:Any]?)throws->String {
        guard let group=info?["CommandoreAppGroupIdentifier"] as? String,
              group.hasPrefix("group."),!group.contains("$("),group.rangeOfCharacter(from:.whitespacesAndNewlines)==nil else {throw PhoneStorageError.notConfigured}
        return group
    }
    private static func liveCacheDirectory() throws -> URL {
        let group = try appGroupIdentifier(in: Bundle.main.infoDictionary)
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw PhoneStorageError.notConfigured
        }
        return directory.appendingPathComponent("PublishedWidgets", isDirectory: true)
    }
    static func live() throws -> PhoneRepository {
        PhoneRepository(cache: PhoneSnapshotCache(directory: try liveCacheDirectory()),
                        credentials: try KeychainPhoneCredentials(), client: PhoneFeedClient())
    }
    static func widgetDisplayAllowed(for feed: PhoneWidgetCachedFeed, generation: UUID?) -> Bool {
        guard let generation, let directory = try? liveCacheDirectory() else { return false }
        return PhoneRepositoryCoordinator(directory: directory).widgetDisplayAllowed(for: feed, generation: generation)
    }
    /// Called with the pairing lock held by the cache transaction.
    func setWidgetDisplayAllowed(_ allowed: Bool, for feed: PhoneWidgetCachedFeed, generation: UUID) throws {
        try coordinator.setWidgetDisplayAllowed(allowed, for: feed, generation: generation)
    }
    private var coordinator:PhoneRepositoryCoordinator {PhoneRepositoryCoordinator(directory:cache.directory)}
    func snapshot()throws->PhoneSnapshot {
        try coordinator.withLock {try snapshotLocked()}
    }
    private func snapshotLocked()throws->PhoneSnapshot {
        let status=cache.status()
        // Revocation stays effective even if a locked Keychain prevented deleting the credential.
        guard status.state != .authorizationRequired,try credentials.load() != nil else {
            if status.publisherID != nil || cache.load() != nil {
                try coordinator.advanceGeneration()
                try cache.requirePairing()
            }
            return PhoneSnapshot(feed:nil,state:status.state == .authorizationRequired ? .authorizationRequired : .unpaired,lastFetchedAt:nil,paired:false)
        }
        let feed=cache.load()
        return PhoneSnapshot(feed: feed, state: feed == nil ? .offline : status.state, lastFetchedAt: status.lastFetchedAt,
                             paired: true, actionMessage: coordinator.actionMessage(), generation: try coordinator.generation())
    }

    /// Check only the small status and generation files unless a widget wrote a newer result.
    func current(_ candidate: PhoneSnapshot) async throws -> PhoneSnapshot {
        try coordinator.withLock {
            let status = cache.status()
            if let generation = candidate.generation, try coordinator.generation() == generation,
               status.lastFetchedAt == candidate.lastFetchedAt, status.state == candidate.state {
                return candidate
            }
            return try snapshotLocked()
        }
    }
    func notificationPairing()throws->PhonePairing? {
        try coordinator.withLock {
            guard cache.status().state != .authorizationRequired else {return nil}
            return try credentials.load()
        }
    }
    typealias WidgetContext = (pairing: PhonePairing, publisherID: UUID, generation: UUID)

    func widgetRefreshContext() throws -> WidgetContext? {
        try withCurrentWidgetContext { $0 }
    }

    func withCurrentWidgetContext<Value>(_ perform: (WidgetContext) throws -> Value) throws -> Value? {
        try coordinator.withLock {
            let status = cache.status()
            guard status.state != .authorizationRequired, let pairing = try credentials.load(),
                  let publisherID = status.publisherID ?? cache.load()?.publisherID else { return nil }
            return try perform((pairing, publisherID, coordinator.generation()))
        }
    }

    func withWidgetContext<Value>(generation: UUID, publisherID: UUID, perform: () throws -> Value) throws -> Value? {
        try coordinator.withLock {
            let status = cache.status()
            guard status.state != .authorizationRequired, try coordinator.generation() == generation,
                  try credentials.load() != nil, (status.publisherID ?? cache.load()?.publisherID) == publisherID else { return nil }
            return try perform()
        }
    }

    func revokeWidgetContext(generation: UUID, publisherID: UUID) throws {
        _ = try withWidgetContext(generation: generation, publisherID: publisherID) {
            try coordinator.advanceGeneration()
            try cache.requirePairing()
            try credentials.remove()
        }
    }

    func rexTab(for route: PhoneRoute) async throws -> RexTabLink? {
        let context = try coordinator.withLock { () -> (PhonePairing, UUID)? in
            let snapshot = try snapshotLocked()
            guard let feed = snapshot.feed, route.resolve(in: feed) != nil,
                  let pairing = try credentials.load() else { return nil }
            return (pairing, try coordinator.generation())
        }
        guard let (pairing, generation) = context else { return nil }
        let link = try await client.rexTab(for: route, pairing: pairing)
        return try coordinator.withLock {
            let snapshot = try snapshotLocked()
            guard try coordinator.generation() == generation, let feed = snapshot.feed,
                  route.resolve(in: feed) != nil else { return nil }
            return link
        }
    }

    func pair(_ pairing:PhonePairing)throws {
        try coordinator.withLock {
            try coordinator.advanceGeneration()
            try cache.requirePairing()
            try credentials.save(pairing)
            try cache.clear()
        }
    }
    func unpair()throws {
        try coordinator.withLock {
            try coordinator.advanceGeneration()
            try cache.requirePairing()
            try credentials.remove()
            try cache.clear()
        }
    }
    func refresh(acknowledgingActionError: Bool = false) async throws -> PhoneSnapshot {
        let request:(PhonePairing,UUID,UUID)?=try coordinator.withLock {
            let status = cache.status()
            guard !coordinator.actionInProgress(),status.state != .authorizationRequired,let pairing=try credentials.load() else {return nil}
            return (pairing,try coordinator.generation(),try coordinator.beginRequest())
        }
        guard let (pairing,generation,requestID)=request else {return try snapshot()}
        let result:Result<PublishedWidgetFeed,Error>
        do {result = .success(try await client.fetch(pairing))}
        catch {result = .failure(error)}
        return try coordinator.withLock {
            // The app and extension share this generation and lock. Every response outcome
            // belongs to the captured pairing, including failures and pairing with the same code.
            // A newer app/extension request also supersedes every outcome of this one.
            guard try coordinator.generation()==generation,coordinator.latestRequest()==requestID,try credentials.load()==pairing,
                  cache.status().state != .authorizationRequired else {return try snapshotLocked()}
            switch result {
            case .success(let feed):
                if let prior = cache.status().publisherID ?? cache.load()?.publisherID, prior != feed.publisherID {
                    try coordinator.advanceGeneration()
                }
                try cache.store(feed, fetchedAt: Date())
                if acknowledgingActionError { try coordinator.setActionMessage(nil) }
            case .failure(is CancellationError):break
            case .failure(PhoneFetchError.unauthorized):
                try coordinator.advanceGeneration()
                try cache.requirePairing()
                try credentials.remove()
            case .failure:try cache.markUnavailable()
            }
            return try snapshotLocked()
        }
    }
    func perform(_ command:AgentControlCommand)async throws->PhoneSnapshot {
        let request=try coordinator.withLock { ()throws->(PhonePairing,UUID,UUID) in
            guard command.isValid,cache.status().state != .authorizationRequired,let pairing=try credentials.load(),
                  let feed=cache.load(),feed.publisherID==command.publisherID,feed.widgets.contains(where:{$0.id==command.widgetID}) else {throw AgentControlError.conflict}
            let generation=try coordinator.generation()
            try coordinator.beginAction(command.id)
            do {return (pairing,generation,try coordinator.beginRequest())}
            catch {coordinator.endAction(command.id);throw error}
        }
        let outcome:Result<PublishedWidgetFeed,Error>
        do {outcome = .success(try await client.perform(command,pairing:request.0))} catch {outcome = .failure(error)}
        return try coordinator.withLock {
            defer {coordinator.endAction(command.id)}
            guard try coordinator.generation()==request.1,coordinator.latestRequest()==request.2,
                  try credentials.load()==request.0,cache.status().state != .authorizationRequired else {throw AgentControlError.unconfirmed}
            switch outcome {
            case .success(let feed):
                guard feed.publisherID==command.publisherID else {throw AgentControlError.unconfirmed}
                try cache.store(feed,fetchedAt:Date());try coordinator.setActionMessage(nil)
                return try snapshotLocked()
            case .failure(let error):
                if error as? PhoneFetchError == .unauthorized {
                    try coordinator.advanceGeneration();try cache.requirePairing();try credentials.remove();throw error
                }
                let reported=(error as? AgentControlError) ?? .unconfirmed
                try coordinator.setActionMessage(reported.localizedDescription)
                throw reported
            }
        }
    }

}

enum PhoneStorageError:Error,LocalizedError {
    case notConfigured,keychain
    var errorDescription:String? {
        switch self {
        case .notConfigured:return "Widget sharing is not available in this build. Reinstall Commandore with its app and widget sharing capabilities enabled."
        case .keychain:return "Commandore could not access its saved pairing. Unlock your device and try again."
        }
    }
}
