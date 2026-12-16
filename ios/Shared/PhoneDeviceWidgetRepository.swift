import FleetBridgeCore
import Foundation

protocol PhoneDeviceWidgetFetching: Sendable {
    func fetchDeviceWidgets(_ pairing: PhonePairing) async throws -> DeviceWidgetFeed
    func performMusic(_ command: MobileMusicCommand, pairing: PhonePairing) async throws -> DeviceWidgetFeed?
}

extension PhoneFeedClient: PhoneDeviceWidgetFetching {}

/// Widget buttons contain an observation and a capability. The pairing stays in Keychain.
struct PhoneMusicPlaybackReceipt: Codable, Sendable {
    static let maximumAge: TimeInterval = 900

    let generation: UUID
    let publisherID: UUID
    let hostID: String
    let controlID: String
    let observedAt: Date
    let action: NowPlayingAction

    var selection: String { DeviceWidgetHostID.make(publisherID: publisherID, hostID: hostID) }

    var command: MobileMusicCommand {
        MobileMusicCommand(publisherID: publisherID,
                           command: FleetMusicCommand(hostID: hostID, controlID: controlID, action: action))
    }

    func isFresh(at now: Date) -> Bool {
        (-30...Self.maximumAge).contains(now.timeIntervalSince(observedAt))
    }
}

enum PhonePlaybackNotice: String, Codable, Sendable {
    case changed, unavailable, unconfirmed
}

private struct PlaybackRecord: Codable, Sendable {
    var attemptedObservation: Date?
    var receiptReceivedAt: Date?
    var notice: PhonePlaybackNotice?
    var noticeUntil: Date?
}

private struct PlaybackLease: Codable, Sendable {
    let id: UUID
    let deadline: Date
}

struct PhoneDeviceWidgetSnapshot: Sendable {
    let generation: UUID?
    let state: PhoneConnectionState
    let feed: DeviceWidgetFeed?
    fileprivate var playback: [String: PlaybackRecord] = [:]
    fileprivate var activePlayback = false
    var revokedPairing = false

    static let empty = Self(generation: nil, state: .unpaired, feed: nil)

    func playbackReceipt(for source: DeviceWidgetMusic, action: NowPlayingAction, at now: Date) -> PhoneMusicPlaybackReceipt? {
        guard !activePlayback, state == .current, source.state == .ready, let generation, let publisherID = feed?.publisherID,
              let observedAt = source.observedAt, PhoneDeviceWidgetPresentation.canPerform(action, on: source),
              let controlID = source.controlID, FleetMusicCommand.validControlID(controlID) else { return nil }
        let selection = DeviceWidgetHostID.make(publisherID: publisherID, hostID: source.hostID)
        guard (playback[selection]?.attemptedObservation ?? .distantPast) < observedAt else { return nil }
        let receipt = PhoneMusicPlaybackReceipt(generation: generation, publisherID: publisherID, hostID: source.hostID,
                                                controlID: controlID, observedAt: observedAt, action: action)
        return receipt.isFresh(at: now) ? receipt : nil
    }

    func awaitingPlaybackObservation(for source: DeviceWidgetMusic) -> Bool {
        guard let publisherID = feed?.publisherID, let observedAt = source.observedAt else { return false }
        let selection = DeviceWidgetHostID.make(publisherID: publisherID, hostID: source.hostID)
        return (playback[selection]?.attemptedObservation ?? .distantPast) >= observedAt
    }

    func playbackNotice(publisherID: UUID, hostID: String, at now: Date) -> PhonePlaybackNotice? {
        let selection = DeviceWidgetHostID.make(publisherID: publisherID, hostID: hostID)
        guard let record = playback[selection], (record.noticeUntil ?? .distantPast) > now else { return nil }
        return record.notice
    }
}

/// Coordinates content with Agent pairing. Device requests, data and playback state use their own file.
struct PhoneDeviceWidgetRepository: Sendable {
    let phone: PhoneRepository
    let client: any PhoneDeviceWidgetFetching

    static func live() throws -> Self {
        Self(phone: try PhoneRepository.live(), client: PhoneFeedClient())
    }

    private struct PairingContext: Equatable {
        let pairing: PhonePairing
        let generation: UUID
    }

    private struct RefreshRequest {
        let context: PairingContext
        let id: UUID
        let startedAt: Date
        let playbackID: UUID?
    }

    private var coordinator: PhoneRepositoryCoordinator { PhoneRepositoryCoordinator(directory: phone.cache.directory) }

    func snapshot() throws -> PhoneDeviceWidgetSnapshot {
        try coordinator.withLock { try snapshotLocked() }
    }

    func allowsRendering(generation: UUID) throws -> Bool {
        try coordinator.withLock { try contextLocked()?.generation == generation }
    }

    func refresh(acknowledgingPlaybackError: Bool = false, reusingRecentFeed: Bool = false,
                 preferringRecentPlaybackFor selection: String? = nil) async throws -> PhoneDeviceWidgetSnapshot {
        let start: RefreshRequest? = try coordinator.withLock {
            guard let context = try contextLocked() else { return nil }
            var cache = loadLocked(generation: context.generation)
            let now = Date()
            guard cache.pendingPlayback(at: now) == nil else { return nil }
            if !cache.offline {
                if let selection, let receivedAt = cache.playback[selection]?.receiptReceivedAt,
                   (0..<5).contains(now.timeIntervalSince(receivedAt)) { return nil }
                if reusingRecentFeed, let fetchedAt = cache.fetchedAt,
                   (0..<5).contains(now.timeIntervalSince(fetchedAt)) { return nil }
            }
            let request = RefreshRequest(context: context, id: UUID(), startedAt: now, playbackID: cache.playbackID)
            cache.requestID = request.id
            try saveLocked(cache)
            return request
        }
        guard let request = start else { return try snapshot() }

        let result: Result<DeviceWidgetFeed, Error>
        do { result = .success(try await client.fetchDeviceWidgets(request.context.pairing)) }
        catch { result = .failure(error) }

        return try coordinator.withLock {
            guard try contextLocked() == request.context else { return try snapshotLocked() }
            var cache = loadLocked(generation: request.context.generation)
            guard cache.playbackID == request.playbackID, cache.pendingPlayback(at: Date()) == nil else {
                return cache.snapshot()
            }
            switch result {
            case .success(let feed):
                // Each widget can use a successful fetch even while another widget is still loading.
                if let current = cache.feed {
                    if current.publisherID != feed.publisherID {
                        guard cache.requestID == request.id else { return cache.snapshot() }
                    } else if current.generatedAt > feed.generatedAt {
                        return cache.snapshot()
                    }
                }
                cache.apply(feed)
                cache.fetchedAt = Date()
                if acknowledgingPlaybackError { cache.clearNotices() }
            case .failure(is CancellationError): return cache.snapshot()
            case .failure(PhoneFetchError.unauthorized):
                guard cache.requestID == request.id else { return cache.snapshot() }
                try revokeLocked()
                return PhoneDeviceWidgetSnapshot(generation: nil, state: .authorizationRequired, feed: nil, revokedPairing: true)
            case .failure:
                guard cache.requestID == request.id, (cache.fetchedAt ?? .distantPast) <= request.startedAt else {
                    return cache.snapshot()
                }
                cache.offline = true
            }
            try saveLocked(cache)
            return cache.snapshot()
        }
    }

    func perform(_ receipt: PhoneMusicPlaybackReceipt, confirmationTimeout: Duration = .seconds(12)) async throws {
        let id = UUID()
        let context = try coordinator.withLock {
            let now = Date()
            guard let context = try contextLocked(), context.generation == receipt.generation else { throw FleetMusicError.changed }
            var cache = loadLocked(generation: context.generation)
            guard cache.pendingPlayback(at: now) == nil else { throw FleetMusicError.busy }
            guard receipt.command.command.isValid, receipt.isFresh(at: now), !cache.offline,
                  let source = DeviceWidgetHostID.music(receipt.selection, in: cache.feed),
                  source.state == .ready, source.controlID == receipt.controlID,
                  (cache.playback[receipt.selection]?.attemptedObservation ?? .distantPast) < receipt.observedAt else {
                if DeviceWidgetHostID.music(receipt.selection, in: cache.feed) != nil {
                    cache.recordNotice(.changed, for: receipt.selection, at: now)
                    try saveLocked(cache)
                }
                throw FleetMusicError.changed
            }
            cache.lease = PlaybackLease(id: id, deadline: now.addingTimeInterval(60))
            cache.requestID = nil
            cache.playbackID = id
            cache.fetchedAt = nil
            try saveLocked(cache)
            return context
        }

        var verified = false
        let confirmedFeed: DeviceWidgetFeed?
        var receivedObservation = false
        do {
            let feed = try await client.fetchDeviceWidgets(context.pairing)
            let observedAt = try coordinator.withLock {
                try Task.checkCancellation()
                var cache = try actionCacheLocked(context: context, id: id)
                cache.apply(feed)
                let now = Date()
                guard let source = DeviceWidgetHostID.music(receipt.selection, in: feed),
                      let observedAt = source.observedAt, observedAt >= receipt.observedAt,
                      PhoneDeviceWidgetPresentation.controlID(for: source, connection: .current, at: now) == receipt.controlID,
                      PhoneDeviceWidgetPresentation.canPerform(receipt.action, on: source) else {
                    try saveLocked(cache)
                    throw FleetMusicError.changed
                }
                // Consume the observation before sending. A lost response must not replay a skip.
                var record = cache.playback[receipt.selection] ?? PlaybackRecord()
                record.attemptedObservation = observedAt
                record.receiptReceivedAt = nil
                cache.playback[receipt.selection] = record
                try saveLocked(cache)
                return observedAt
            }
            verified = true
            let response = try await client.performMusic(receipt.command, pairing: context.pairing)
            if let response, let reading = DeviceWidgetHostID.music(receipt.selection, in: response),
               reading.state == .ready, let sampledAt = reading.observedAt, sampledAt > observedAt,
               confirmsPlayback(receipt.action, source: reading) {
                confirmedFeed = DeviceWidgetFeed(publisherID: feed.publisherID, generatedAt: response.generatedAt,
                                                 music: feed.music.map { $0.hostID == reading.hostID ? reading : $0 },
                                                 systems: feed.systems)
                receivedObservation = true
            } else {
                confirmedFeed = try await confirmPlayback(receipt, after: observedAt, pairing: context.pairing,
                                                          timeout: confirmationTimeout)
            }
        } catch {
            try coordinator.withLock {
                var cache = try actionCacheLocked(context: context, id: id)
                if error as? PhoneFetchError == .unauthorized {
                    try revokeLocked()
                    return
                }
                if !verified && !(error is FleetMusicError) { cache.offline = true }
                let notice: PhonePlaybackNotice
                switch error {
                case FleetMusicError.changed, FleetMusicError.disabled: notice = .changed
                default: notice = verified ? .unconfirmed : .unavailable
                }
                if DeviceWidgetHostID.music(receipt.selection, in: cache.feed) != nil {
                    cache.recordNotice(notice, for: receipt.selection, at: Date())
                }
                cache.lease = nil
                try saveLocked(cache)
            }
            throw error
        }

        try coordinator.withLock {
            var cache = try actionCacheLocked(context: context, id: id)
            cache.lease = nil
            if let confirmedFeed { cache.apply(confirmedFeed) }
            if receivedObservation { cache.playback[receipt.selection, default: PlaybackRecord()].receiptReceivedAt = Date() }
            cache.recordNotice(nil, for: receipt.selection, at: Date())
            try saveLocked(cache)
        }
    }

    private func confirmPlayback(_ receipt: PhoneMusicPlaybackReceipt, after observedAt: Date,
                                 pairing: PhonePairing, timeout: Duration) async throws -> DeviceWidgetFeed? {
        guard timeout > .zero else { return nil }

        // The command was accepted. Only read the feed while the player publishes its next observation.
        return try await withThrowingTaskGroup(of: DeviceWidgetFeed?.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    do {
                        let feed = try await client.fetchDeviceWidgets(pairing)
                        // If sharing changed, use the authoritative feed to remove the old controls.
                        guard let source = DeviceWidgetHostID.music(receipt.selection, in: feed),
                              source.state == .ready else { return feed }
                        if let nextObservation = source.observedAt, nextObservation > observedAt,
                           confirmsPlayback(receipt.action, source: source) {
                            return feed
                        }
                    } catch PhoneFetchError.unauthorized {
                        throw PhoneFetchError.unauthorized
                    } catch {
                        // A missed read does not change the result of the submitted command.
                    }
                    guard (try? await Task.sleep(for: .seconds(1))) != nil else { return nil }
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
    }

    private func confirmsPlayback(_ action: NowPlayingAction, source: DeviceWidgetMusic) -> Bool {
        switch action {
        case .play: return source.isPlaying
        case .pause: return !source.isPlaying
        case .previous, .next: return true
        }
    }

    private func actionCacheLocked(context: PairingContext, id: UUID) throws -> Cache {
        guard try contextLocked() == context else { throw FleetMusicError.changed }
        let cache = loadLocked(generation: context.generation)
        guard cache.lease?.id == id else { throw FleetMusicError.unconfirmed }
        return cache
    }

    private func contextLocked() throws -> PairingContext? {
        guard phone.cache.status().state != .authorizationRequired, let pairing = try phone.credentials.load() else { return nil }
        return PairingContext(pairing: pairing, generation: try coordinator.generation())
    }

    private func snapshotLocked() throws -> PhoneDeviceWidgetSnapshot {
        guard let context = try contextLocked() else {
            if phone.cache.status().state == .authorizationRequired {
                return PhoneDeviceWidgetSnapshot(generation: nil, state: .authorizationRequired, feed: nil)
            }
            return .empty
        }
        return loadLocked(generation: context.generation).snapshot()
    }

    private func revokeLocked() throws {
        try coordinator.advanceGeneration()
        try phone.cache.requirePairing()
        try phone.credentials.remove()
    }

    private struct Cache: Codable {
        let generation: UUID
        var feed: DeviceWidgetFeed?
        var offline = false
        var requestID: UUID?
        var playbackID: UUID?
        var fetchedAt: Date?
        var lease: PlaybackLease?
        var playback: [String: PlaybackRecord] = [:]

        func pendingPlayback(at now: Date) -> PlaybackLease? {
            guard let lease, lease.deadline > now else { return nil }
            return lease
        }

        mutating func apply(_ feed: DeviceWidgetFeed) {
            self.feed = feed
            offline = false
            // Keep consumed receipts until expiry, including when a host is hidden and immediately republished.
            let now = Date()
            let cutoff = now.addingTimeInterval(-PhoneMusicPlaybackReceipt.maximumAge)
            playback = playback.filter { _, record in
                (record.attemptedObservation ?? .distantPast) >= cutoff || (record.noticeUntil ?? .distantPast) > now
            }
        }

        mutating func recordNotice(_ notice: PhonePlaybackNotice?, for selection: String, at now: Date) {
            playback[selection, default: PlaybackRecord()].notice = notice
            playback[selection, default: PlaybackRecord()].noticeUntil = notice.map { _ in now.addingTimeInterval(300) }
        }

        mutating func clearNotices() {
            playback = playback.mapValues { PlaybackRecord(attemptedObservation: $0.attemptedObservation) }
        }

        func snapshot() -> PhoneDeviceWidgetSnapshot {
            PhoneDeviceWidgetSnapshot(generation: generation, state: offline ? .offline : .current, feed: feed,
                                      playback: playback, activePlayback: pendingPlayback(at: Date()) != nil)
        }
    }

    private static let maximumCacheBytes = DeviceWidgetFeed.maximumBytes + 32 * 1024

    private func loadLocked(generation: UUID) -> Cache {
        guard let file = try? FileHandle(forReadingFrom: coordinator.deviceWidgetCacheURL) else { return Cache(generation: generation) }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: Self.maximumCacheBytes + 1), data.count <= Self.maximumCacheBytes,
              let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.generation == generation else {
            return Cache(generation: generation)
        }
        return cache
    }

    private func saveLocked(_ cache: Cache) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(cache)
        guard data.count <= Self.maximumCacheBytes else { throw WidgetFeedError.oversized }
        let url = coordinator.deviceWidgetCacheURL
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
