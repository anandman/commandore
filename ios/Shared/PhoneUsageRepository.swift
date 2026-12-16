import Foundation
import FleetBridgeCore

typealias PhoneUsageFeed = UsageFeed

extension UsageFeed.Provider {
    var observation: Date? { observedAt.map(Date.init(timeIntervalSince1970:)) }

    func stale(at now: Date) -> Bool {
        guard let observation else { return true }
        return !(-60...1200).contains(now.timeIntervalSince(observation)) ||
            windows.contains { window in
                window.reset.map { $0 >= observation && $0 <= now } ?? false
            }
    }
}

extension UsageFeed.Provider.Window {
    var reset: Date? { resetsAt.map(Date.init(timeIntervalSince1970:)) }
}

extension UsageFeed {
    typealias Window = Provider.Window

    struct Selection: Identifiable, Sendable {
        let source: Source
        let provider: Provider
        let publisherID: UUID
        var id: String { "\(publisherID)/\(source.id)/\(provider.provider)" }
    }

    var selections: [Selection] {
        sources.flatMap { source in
            source.providers.map { Selection(source: source, provider: $0, publisherID: publisherID) }
        }
    }
}

struct PhoneUsageSnapshot: Equatable, Sendable {
    enum State: Equatable, Sendable { case unpaired, awaiting, current, offline, updateRequired }
    let generation: UUID?
    let feed: PhoneUsageFeed?
    let state: State
    static let unpaired = Self(generation: nil, feed: nil, state: .unpaired)
}

struct PhoneUsageRepository: Sendable {
    private struct Cache: Codable {
        let generation: UUID
        let requestedAt: Date?
        let fetchedAt: Date
        let publisherID: UUID?
        let feed: PhoneUsageFeed?

        var snapshot: PhoneUsageSnapshot {
            PhoneUsageSnapshot(generation: generation, feed: feed, state: feed == nil ? .updateRequired : .current)
        }
    }

    private let phone: PhoneRepository
    private let client: PhoneFeedClient
    private static let cacheLimit = UsageFeed.maximumBytes + 32 * 1024
    private var file: URL { phone.cache.directory.appendingPathComponent("usage.json") }

    init(phone: PhoneRepository, client: PhoneFeedClient = PhoneFeedClient()) {
        self.phone = phone
        self.client = client
    }

    static func live() throws -> Self { Self(phone: try PhoneRepository.live()) }

    func snapshot() throws -> PhoneUsageSnapshot {
        try phone.withCurrentWidgetContext { context in
            guard let cached = cached(for: context.generation, publisherID: context.publisherID) else {
                return PhoneUsageSnapshot(generation: context.generation, feed: nil, state: .awaiting)
            }
            try phone.setWidgetDisplayAllowed(cached.feed != nil, for: .usage, generation: context.generation)
            return cached.snapshot
        } ?? .unpaired
    }

    func refresh(reusingRecentFeed: Bool = false) async throws -> PhoneUsageSnapshot {
        guard let context = try phone.widgetRefreshContext() else { return .unpaired }
        if reusingRecentFeed,
           let recent = try phone.withWidgetContext(generation: context.generation, publisherID: context.publisherID, perform: {
               () -> PhoneUsageSnapshot? in
               guard let cached = cached(for: context.generation, publisherID: context.publisherID), cached.feed != nil,
                     (0..<30).contains(-cached.fetchedAt.timeIntervalSinceNow) else { return nil }
               try phone.setWidgetDisplayAllowed(true, for: .usage, generation: context.generation)
               return cached.snapshot
           }), let recent {
            return recent
        }
        let started = Date()
        let result: (PhoneUsageFeed?, PhoneUsageSnapshot.State)
        do {
            let feed = try await client.fetchUsage(context.pairing)
            guard feed.publisherID == context.publisherID else { throw PhoneFetchError.invalidResponse }
            result = (feed, .current)
        } catch PhoneFetchError.unauthorized {
            try Task.checkCancellation()
            try phone.revokeWidgetContext(generation: context.generation, publisherID: context.publisherID)
            return .unpaired
        } catch FleetBridgeError.unsupported {
            result = (nil, .updateRequired)
        } catch {
            try Task.checkCancellation()
            result = (nil, .offline)
        }
        try Task.checkCancellation()

        return try phone.withWidgetContext(generation: context.generation, publisherID: context.publisherID) {
            let previous = cached(for: context.generation, publisherID: context.publisherID)
            if let previous, let previousStart = previous.requestedAt, previousStart > started {
                return previous.snapshot
            }
            if result.0 != nil || result.1 == .updateRequired {
                let cache = Cache(generation: context.generation, requestedAt: started, fetchedAt: .now,
                                  publisherID: context.publisherID, feed: result.0)
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let data = try encoder.encode(cache)
                guard data.count <= Self.cacheLimit else { throw PhoneFetchError.oversized }
                try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                try phone.setWidgetDisplayAllowed(result.0 != nil, for: .usage, generation: context.generation)
                return cache.snapshot
            }
            if previous?.feed != nil {
                try phone.setWidgetDisplayAllowed(true, for: .usage, generation: context.generation)
            }
            return PhoneUsageSnapshot(generation: context.generation, feed: previous?.feed, state: result.1)
        } ?? .unpaired
    }

    private func cached(for generation: UUID, publisherID: UUID) -> Cache? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.cacheLimit,
              let data = try? Data(contentsOf: file), data.count <= Self.cacheLimit,
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.generation == generation, (cache.publisherID ?? cache.feed?.publisherID) == publisherID,
              cache.feed.map({ $0.version == 1 && $0.publisherID == publisherID }) ?? true else { return nil }
        return cache
    }
}

/// Cache reads acquire a cross-process file lock and use the Keychain.
actor PhoneUsageLoader {
    private let repository: PhoneUsageRepository

    init(phone: PhoneRepository, client: PhoneFeedClient) { repository = PhoneUsageRepository(phone: phone, client: client) }

    func cachedSnapshot() throws -> PhoneUsageSnapshot { try repository.snapshot() }

    func refresh() async throws -> PhoneUsageSnapshot { try await repository.refresh() }
}
