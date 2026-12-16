import Foundation
import FleetBridgeCore

struct PhoneGiteaSnapshot: Sendable {
    enum Status: Equatable { case waiting, current, offline, updateRequired, unpaired }

    let generation: UUID?
    let feed: GiteaIssueFeed?
    let status: Status
    static let empty = Self(generation: nil, feed: nil, status: .unpaired)

    var notice: String? {
        if feed?.state == .disabled { return "Gitea boards aren’t enrolled on FleetBridge." }
        if status == .offline || feed?.state == .offline { return "Gitea offline" }
        switch status {
        case .unpaired: return "Pair and refresh Commandore."
        case .waiting: return "Waiting for Gitea issues."
        case .updateRequired: return "Update FleetBridge to see Gitea issues."
        case .current: return feed?.state == .waiting ? "Waiting for Gitea issues." : nil
        case .offline: return "Gitea offline"
        }
    }
}

struct PhoneGiteaRepository: Sendable {
    private struct Cache: Codable {
        let generation: UUID
        let requestedAt: Date
        let feed: GiteaIssueFeed
    }

    private let phone: PhoneRepository
    private let client: PhoneFeedClient
    private static let cacheLimit = GiteaIssueFeed.maximumBytes + 32 * 1024
    private var file: URL { phone.cache.directory.appendingPathComponent("gitea-issues.json") }

    init(phone: PhoneRepository, client: PhoneFeedClient = PhoneFeedClient()) {
        self.phone = phone
        self.client = client
    }

    static func live() throws -> Self { Self(phone: try PhoneRepository.live()) }

    func snapshot() throws -> PhoneGiteaSnapshot {
        try phone.withCurrentWidgetContext { context in
            let cached = cache(generation: context.generation, publisher: context.publisherID)
            if let cached {
                try phone.setWidgetDisplayAllowed(cached.feed.state != .disabled, for: .gitea, generation: context.generation)
            }
            return PhoneGiteaSnapshot(generation: context.generation, feed: cached?.feed,
                                      status: cached == nil ? .waiting : .current)
        } ?? .empty
    }

    func refresh() async throws -> PhoneGiteaSnapshot {
        guard let context = try phone.widgetRefreshContext() else { return .empty }
        let requestedAt = Date()
        let incoming: GiteaIssueFeed?
        let status: PhoneGiteaSnapshot.Status
        do {
            let feed = try await client.fetchGiteaIssues(context.pairing)
            guard feed.publisherID == context.publisherID else { throw PhoneFetchError.invalidResponse }
            incoming = feed
            status = .current
        } catch PhoneFetchError.unauthorized {
            try phone.revokeWidgetContext(generation: context.generation, publisherID: context.publisherID)
            return .empty
        } catch FleetBridgeError.unsupported {
            incoming = nil
            status = .updateRequired
        } catch {
            try Task.checkCancellation()
            incoming = nil
            status = .offline
        }
        try Task.checkCancellation()
        return try phone.withWidgetContext(generation: context.generation, publisherID: context.publisherID) {
            let previous = cache(generation: context.generation, publisher: context.publisherID)
            if let previous, previous.requestedAt > requestedAt {
                return PhoneGiteaSnapshot(generation: context.generation, feed: previous.feed, status: .current)
            }
            if let incoming {
                let entry = Cache(generation: context.generation, requestedAt: requestedAt, feed: incoming)
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let data = try encoder.encode(entry)
                guard data.count <= Self.cacheLimit else { throw PhoneFetchError.oversized }
                try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                try phone.setWidgetDisplayAllowed(incoming.state != .disabled, for: .gitea, generation: context.generation)
            } else if status == .updateRequired {
                try phone.setWidgetDisplayAllowed(false, for: .gitea, generation: context.generation)
                try? FileManager.default.removeItem(at: file)
            } else if let previous {
                try phone.setWidgetDisplayAllowed(previous.feed.state != .disabled, for: .gitea, generation: context.generation)
            }
            let feed = status == .updateRequired ? nil : incoming ?? previous?.feed
            return PhoneGiteaSnapshot(generation: context.generation, feed: feed, status: status)
        } ?? .empty
    }

    private func cache(generation: UUID, publisher: UUID) -> Cache? {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.cacheLimit,
              let data = try? Data(contentsOf: file), data.count <= Self.cacheLimit,
              let cache = try? JSONDecoder().decode(Cache.self, from: data),
              cache.generation == generation, cache.feed.publisherID == publisher else { return nil }
        return cache
    }
}

/// Disk and Keychain work stays off the UI actor.
actor PhoneGiteaLoader {
    private let repository: PhoneGiteaRepository

    init(phone: PhoneRepository, client: PhoneFeedClient) { repository = PhoneGiteaRepository(phone: phone, client: client) }

    func cachedSnapshot() throws -> PhoneGiteaSnapshot { try repository.snapshot() }

    func refresh() async throws -> PhoneGiteaSnapshot { try await repository.refresh() }
}

struct PhoneGiteaLink {
    let statuses: Set<GiteaIssueStatus>
    let publisherID: UUID?
    let issueID: Int64?

    init(statuses: Set<GiteaIssueStatus>, publisherID: UUID? = nil, issueID: Int64? = nil) {
        self.statuses = statuses
        self.publisherID = publisherID
        self.issueID = issueID
    }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "commandore", parts.host == "gitea" else { return nil }
        let query = parts.queryItems ?? []
        statuses = Set(query.filter { $0.name == "status" }.compactMap { $0.value.flatMap(GiteaIssueStatus.init(rawValue:)) })
        publisherID = query.first(where: { $0.name == "publisher" })?.value.flatMap(UUID.init(uuidString:))
        issueID = query.first(where: { $0.name == "issue" })?.value.flatMap(Int64.init)
    }

    var url: URL? {
        var parts = URLComponents()
        parts.scheme = "commandore"
        parts.host = "gitea"
        var query = GiteaIssueStatus.allCases.filter(statuses.contains).map { URLQueryItem(name: "status", value: $0.rawValue) }
        if let publisherID { query.append(.init(name: "publisher", value: publisherID.uuidString)) }
        if let issueID { query.append(.init(name: "issue", value: String(issueID))) }
        parts.queryItems = query
        return parts.url
    }
}
