import FleetBridgeCore
import UIKit
import XCTest

final class PhoneDeviceWidgetTests: XCTestCase {
    func testExplicitHostSelectionDoesNotSwitchPublishersOrHosts() throws {
        let now = Date()
        let publisher = UUID()
        let shared = DeviceWidgetMusic(hostID: "source", name: "Source", state: .ready)
        let feed = DeviceWidgetFeed(publisherID: publisher, generatedAt: now, music: [shared])
        let selection = DeviceWidgetHostID.make(publisherID: publisher, hostID: "source")
        XCTAssertEqual(DeviceWidgetHostID.music(selection, in: feed)?.name, "Source")
        let otherFeed = DeviceWidgetFeed(publisherID: UUID(), generatedAt: now, music: [shared])
        XCTAssertNil(DeviceWidgetHostID.music(selection, in: otherFeed))
        XCTAssertNil(DeviceWidgetHostID.music(DeviceWidgetHostID.make(publisherID: publisher, hostID: "other"), in: feed))
        XCTAssertNil(DeviceWidgetHostID.music(nil, in: feed))
    }

    func testMusicArtworkIsDownsampledBeforeRendering() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        let raster = try XCTUnwrap(PhoneDeviceWidgetArtwork.thumbnail(image, maxPixelSize: 180))
        XCTAssertEqual(raster.width, 180)
        XCTAssertEqual(raster.height, 90)
        XCTAssertNil(PhoneDeviceWidgetArtwork.thumbnail(Data([0, 1, 2]), maxPixelSize: 180))
    }

    func testMusicProgressUsesObservationTimeAndFreezesWhenPlaybackIsNotCurrent() throws {
        let observedAt = Date(timeIntervalSinceReferenceDate: 10_000)
        func progress(isPlaying: Bool, connection: PhoneConnectionState = .current) throws -> DevicePlaybackProgress {
            let source = DeviceWidgetMusic(hostID: "player", name: "Studio", observedAt: observedAt,
                                           state: .ready, title: "Track", isPlaying: isPlaying, position: 30, duration: 240)
            return try XCTUnwrap(PhoneDeviceWidgetPresentation.progress(for: source, connection: connection))
        }
        let playing = try progress(isPlaying: true)
        XCTAssertEqual(playing.interval?.lowerBound, observedAt.addingTimeInterval(-30))
        XCTAssertEqual(playing.interval?.upperBound, observedAt.addingTimeInterval(210))
        XCTAssertEqual(playing.elapsed(at: observedAt.addingTimeInterval(20)), 50)
        XCTAssertEqual(playing.elapsed(at: observedAt.addingTimeInterval(300)), 240)
        let paused = try progress(isPlaying: false)
        XCTAssertNil(paused.interval)
        XCTAssertEqual(paused.elapsed(at: observedAt.addingTimeInterval(20)), 30)
        XCTAssertNil(try progress(isPlaying: true, connection: .offline).interval)
    }

    func testMusicRefreshFollowsTrackBoundariesWhileSystemKeepsItsCadence() {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let active = DeviceWidgetMusic(hostID: "player", name: "Studio", observedAt: now, state: .ready,
                                       title: "Track", isPlaying: true, position: 10, duration: 360)
        let progress = PhoneDeviceWidgetPresentation.progress(for: active, connection: .current)
        let trackRefresh = PhoneDeviceWidgetPresentation.refreshDate(kind: .nowPlaying, music: active, progress: progress, at: now)
        XCTAssertGreaterThanOrEqual(trackRefresh, now.addingTimeInterval(350))
        XCTAssertLessThanOrEqual(trackRefresh, now.addingTimeInterval(370))
        let almostDone = DeviceWidgetMusic(hostID: "player", name: "Studio", observedAt: now, state: .ready,
                                           title: "Short track", isPlaying: true, position: 60, duration: 120)
        let shortProgress = PhoneDeviceWidgetPresentation.progress(for: almostDone, connection: .current)
        XCTAssertEqual(PhoneDeviceWidgetPresentation.refreshDate(kind: .nowPlaying, music: almostDone, progress: shortProgress, at: now),
                       now.addingTimeInterval(68))
        let overrun = now.addingTimeInterval(75)
        XCTAssertEqual(PhoneDeviceWidgetPresentation.refreshDate(kind: .nowPlaying, music: almostDone, progress: shortProgress, at: overrun),
                       overrun.addingTimeInterval(30))
        let paused = DeviceWidgetMusic(hostID: "player", name: "Studio", observedAt: now, state: .ready, title: "Track")
        XCTAssertEqual(PhoneDeviceWidgetPresentation.refreshDate(kind: .nowPlaying, music: paused, progress: nil, at: now),
                       now.addingTimeInterval(600))
        XCTAssertEqual(PhoneDeviceWidgetPresentation.refreshDate(kind: .system, music: nil, progress: nil, at: now),
                       now.addingTimeInterval(900))
    }

    func testControlsRequireFreshObservationAndPermission() {
        let now = Date()
        let token = UUID().uuidString.lowercased()
        let source = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: now.addingTimeInterval(-5),
                                       state: .ready, title: "Track", controlID: token)
        XCTAssertEqual(PhoneDeviceWidgetPresentation.controlID(for: source, connection: .current, at: now), token)
        XCTAssertNil(PhoneDeviceWidgetPresentation.controlID(for: source, connection: .offline, at: now))
        XCTAssertNil(PhoneDeviceWidgetPresentation.controlID(for: source, connection: .current, at: now.addingTimeInterval(900)))
        let readOnly = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: now, state: .ready, title: "Track")
        XCTAssertNil(PhoneDeviceWidgetPresentation.controlID(for: readOnly, connection: .current, at: now))
    }

    func testCachedControlsOutlastLiveCapabilityWindow() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: RecordingDeviceWidgetClient(feed: fixture.feed))
        let snapshot = try await widgets.refresh()
        let source = fixture.feed.music[0]
        let now = Date()
        XCTAssertNotNil(snapshot.playbackReceipt(for: source, action: .next, at: now.addingTimeInterval(120)))
        XCTAssertNil(PhoneDeviceWidgetPresentation.controlID(for: source, connection: .current, at: now.addingTimeInterval(120)))
        XCTAssertNil(snapshot.playbackReceipt(for: source, action: .next, at: now.addingTimeInterval(901)))
    }

    func testDeviceRefreshFromOldGenerationCannotRestoreDataOrRemoveNewPairing() async throws {
        for result in [true, false] {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let client = SuspendedDeviceWidgetClient()
            let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
            let refresh = Task { try await widgets.refresh() }
            await client.waitUntilStarted()
            try fixture.phone.unpair()
            try fixture.phone.pair(fixture.pairing)
            let outcome: Result<DeviceWidgetFeed, Error> = result ? .success(fixture.feed) : .failure(PhoneFetchError.unauthorized)
            await client.finish(outcome)
            let returned = try await refresh.value
            XCTAssertNil(returned.feed)
            XCTAssertEqual(try fixture.phone.notificationPairing(), fixture.pairing)
            XCTAssertNil(try widgets.snapshot().feed)
        }
    }

    func testConcurrentWidgetsCanUseTheFirstSuccessfulFetchAndKeepTheNewerReading() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = SuspendedDeviceWidgetClient()
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let first = Task { try await widgets.refresh() }
        await client.waitUntilStarted()
        let second = Task { try await widgets.refresh() }
        await client.waitUntilStarted(2)

        let reading = fixture.feed
        await client.finish(.success(reading))
        let firstResult = try await first.value
        XCTAssertEqual(firstResult.feed, reading)
        let older = DeviceWidgetFeed(publisherID: reading.publisherID, generatedAt: reading.generatedAt.addingTimeInterval(-1))
        await client.finish(.success(older), request: 1)
        let secondResult = try await second.value
        XCTAssertEqual(secondResult.feed, reading)
        XCTAssertEqual(try widgets.snapshot().feed, reading)
    }

    func testWidgetReloadsCanReuseTheFeedJustFetchedByExplicitRefresh() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = RecordingDeviceWidgetClient(feed: fixture.feed)
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)

        let manual = try await widgets.refresh(acknowledgingPlaybackError: true)
        let timeline = try await widgets.refresh(reusingRecentFeed: true)

        XCTAssertEqual(timeline.feed, manual.feed)
        let reads = await client.reads
        XCTAssertEqual(reads, 1)
    }

    @available(iOS 26.0, *)
    func testWidgetRefreshRegistersWithAFormerlyDisabledPreference() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let feed = PublishedWidgetFeed(publisherID: fixture.publisher, publisherName: "Test Mac",
                                       publishedAt: Date(), widgets: [])
        try fixture.phone.cache.store(feed, fetchedAt: Date())
        let deviceID = UUID()
        let prior: [String: Any] = ["enabled": false, "deviceID": deviceID.uuidString, "revision": 2]
        let stateFile = fixture.phone.cache.directory.appendingPathComponent("widget-refresh.json")
        try JSONSerialization.data(withJSONObject: prior).write(to: stateFile)
        let recorder = WidgetRefreshRegistrationRecorder()
        let refresh = PhoneWidgetRefresh(repository: fixture.phone, environment: .sandbox,
                                         send: { request, _ in await recorder.send(request) })

        await refresh.update(token: Data(repeating: 0x1a, count: 32), kinds: [.agents])
        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.deviceID, deviceID)
        XCTAssertEqual(requests.first?.options?.kinds, [.agents])
    }

    @available(iOS 26.0, *)
    func testWidgetRefreshRenewsUnregistersAndResumesAfterRepairing() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let feed = PublishedWidgetFeed(publisherID: fixture.publisher, publisherName: "Test Mac",
                                       publishedAt: Date(), widgets: [])
        try fixture.phone.cache.store(feed, fetchedAt: Date())
        let recorder = WidgetRefreshRegistrationRecorder()
        let refresh = PhoneWidgetRefresh(repository: fixture.phone, environment: .sandbox,
                                         send: { request, _ in await recorder.send(request) })
        let kinds: Set<WidgetRefreshKind> = [.agents, .nowPlaying, .system]
        let token = Data(repeating: 0x1a, count: 32)
        await refresh.update(token: token, kinds: kinds)
        await refresh.renewIfNeeded()

        XCTAssertTrue(refresh.prepareForUnpair())
        await refresh.synchronize()
        await refresh.update(token: token, kinds: kinds)
        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(Set(requests.first?.options?.kinds ?? []), kinds)
        XCTAssertEqual(requests.first?.publisherID, fixture.publisher)
        XCTAssertNil(requests.last?.options)
        XCTAssertGreaterThan(requests.last?.revision ?? 0, requests.first?.revision ?? 0)

        try fixture.phone.unpair()
        try fixture.phone.pair(fixture.pairing)
        try fixture.phone.cache.store(feed, fetchedAt: Date())
        await refresh.update(token: token, kinds: kinds)
        let repaired = await recorder.requests
        XCTAssertEqual(repaired.count, 3)
        XCTAssertEqual(repaired.last?.options?.kinds.count, kinds.count)

        await refresh.update(token: nil, kinds: [])
        await refresh.renewIfNeeded()
        let removed = await recorder.requests
        XCTAssertEqual(removed.count, 4)
        XCTAssertNil(removed.last?.options)
    }

    func testUnpairAndPairWithSameCodeClearsDeviceContent() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: RecordingDeviceWidgetClient(feed: fixture.feed))
        let loaded = try await widgets.refresh()
        let generation = try XCTUnwrap(loaded.generation)
        XCTAssertEqual(loaded.feed?.music.first?.title, "Track")

        try fixture.phone.unpair()
        XCTAssertNil(try widgets.snapshot().feed)
        XCTAssertFalse(try widgets.allowsRendering(generation: generation))

        try fixture.phone.pair(fixture.pairing)
        XCTAssertNil(try widgets.snapshot().feed)
        XCTAssertFalse(try widgets.allowsRendering(generation: generation))
    }

    func testChangedCapabilityPreventsSubmissionAndKeepsFailureVisible() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = RecordingDeviceWidgetClient(feed: fixture.feed)
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let original = try await widgets.refresh()
        let receipt = try fixture.receipt(in: original)

        let changed = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: Date(), state: .ready,
                                        title: "New track", controlID: UUID().uuidString.lowercased())
        await client.update(DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: Date(), music: [changed]))
        do {
            try await widgets.perform(receipt)
            XCTFail("Expected stale capability to prevent submission")
        } catch {}
        let submitted = await client.commands
        XCTAssertTrue(submitted.isEmpty)
        let refreshed = try await widgets.refresh()
        XCTAssertNotNil(refreshed.playbackNotice(publisherID: fixture.publisher, hostID: "local", at: Date()))
    }

    func testUnconfirmedSkipIsSubmittedOnceAndCannotBeReplayed() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = RecordingDeviceWidgetClient(feed: fixture.feed, failure: URLError(.networkConnectionLost))
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let snapshot = try await widgets.refresh()
        let receipt = try fixture.receipt(in: snapshot)
        for _ in 0..<2 {
            do {
                try await widgets.perform(receipt)
                XCTFail("Expected failure")
            } catch {}
        }
        let submitted = await client.commands
        XCTAssertEqual(submitted, [MobileMusicCommand(publisherID: fixture.publisher,
                                                      command: FleetMusicCommand(hostID: "local", controlID: fixture.controlID, action: .next))])
        XCTAssertNotNil(try widgets.snapshot().playbackNotice(publisherID: fixture.publisher, hostID: "local", at: Date()))
    }

    func testPlayCachesTheConfirmedPlayingObservationBeforeReturning() async throws {
        let fixture = try Fixture(isPlaying: false)
        defer { fixture.cleanUp() }
        let originalSource = fixture.feed.music[0]
        let originalDate = try XCTUnwrap(originalSource.observedAt)
        let pausedDate = originalDate.addingTimeInterval(1)
        let playingDate = originalDate.addingTimeInterval(2)
        let paused = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: pausedDate, state: .ready,
                                       title: "Track", artist: "Artist", isPlaying: false, controlID: fixture.controlID)
        let playing = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: playingDate, state: .ready,
                                        title: "Track", artist: "Artist", isPlaying: true, controlID: fixture.controlID)
        let client = RecordingDeviceWidgetClient(feed: fixture.feed, followUp: [
            fixture.feed,
            DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: pausedDate, music: [paused]),
            DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: playingDate, music: [playing])
        ])
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let original = try await widgets.refresh()
        let receipt = try XCTUnwrap(original.playbackReceipt(for: originalSource, action: .play, at: Date()))

        try await widgets.perform(receipt)

        let snapshot = try widgets.snapshot()
        let shown = try XCTUnwrap(snapshot.feed?.music.first)
        XCTAssertTrue(shown.isPlaying)
        XCTAssertEqual(shown.observedAt, playingDate)
        XCTAssertNotNil(snapshot.playbackReceipt(for: shown, action: .pause, at: Date()))
        let commands = await client.commands
        XCTAssertEqual(commands, [receipt.command])
    }

    func testPauseUsesTheReturnedPositionForTheFirstWidgetReload() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let pausedAt = Date().addingTimeInterval(1)
        let paused = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: pausedAt, state: .ready,
                                       title: "Track", artist: "Artist", isPlaying: false, controlID: fixture.controlID,
                                       position: 27.25, duration: 120)
        let response = DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: pausedAt, music: [paused])
        let client = RecordingDeviceWidgetClient(feed: fixture.feed, playbackResponse: response)
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let original = try await widgets.refresh()
        let receipt = try XCTUnwrap(original.playbackReceipt(for: fixture.feed.music[0], action: .pause, at: Date()))

        try await widgets.perform(receipt, confirmationTimeout: .zero)

        let snapshot = try await widgets.refresh(preferringRecentPlaybackFor: receipt.selection)
        let shown = try XCTUnwrap(snapshot.feed?.music.first)
        XCTAssertEqual(shown, paused)
        let progress = try XCTUnwrap(PhoneDeviceWidgetPresentation.progress(for: shown, connection: snapshot.state))
        XCTAssertEqual(progress.elapsed(at: pausedAt.addingTimeInterval(7)), 27.25)
        let reads = await client.reads
        let commands = await client.commands
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(commands, [receipt.command])
    }

    func testAConfirmedActionWaitsForANewerObservationBeforeOfferingControlsAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = RecordingDeviceWidgetClient(feed: fixture.feed)
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let original = try await widgets.refresh()
        let receipt = try fixture.receipt(in: original)
        try await widgets.perform(receipt, confirmationTimeout: .milliseconds(20))

        let consumed = try widgets.snapshot()
        XCTAssertNil(consumed.playbackReceipt(for: fixture.feed.music[0], action: .next, at: Date()))
        XCTAssertTrue(consumed.awaitingPlaybackObservation(for: fixture.feed.music[0]))

        let later = Date().addingTimeInterval(1)
        let newSource = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: later, state: .ready,
                                          title: "Track", artist: "Artist", isPlaying: true, controlID: fixture.controlID)
        await client.update(DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: later, music: [newSource]))
        let refreshed = try await widgets.refresh()
        XCTAssertNotNil(refreshed.playbackReceipt(for: newSource, action: .next, at: Date()))
        XCTAssertFalse(refreshed.awaitingPlaybackObservation(for: newSource))
        do {
            try await widgets.perform(receipt)
            XCTFail("An old receipt must stay consumed after refreshing")
        } catch {}
        let commands = await client.commands
        XCTAssertEqual(commands.count, 1)
    }

    func testUnpublishingAndRepublishingAMachineCannotRestoreAConsumedReceipt() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let client = RecordingDeviceWidgetClient(feed: fixture.feed)
        let widgets = PhoneDeviceWidgetRepository(phone: fixture.phone, client: client)
        let snapshot = try await widgets.refresh()
        let receipt = try fixture.receipt(in: snapshot)
        try await widgets.perform(receipt, confirmationTimeout: .zero)

        await client.update(DeviceWidgetFeed(publisherID: fixture.publisher, generatedAt: Date()))
        _ = try await widgets.refresh()
        await client.update(fixture.feed)
        let restored = try await widgets.refresh()
        XCTAssertNil(restored.playbackReceipt(for: fixture.feed.music[0], action: .next, at: Date()))
        do {
            try await widgets.perform(receipt)
            XCTFail("Republishing must not make the original playback command repeatable")
        } catch {}
        let commands = await client.commands
        XCTAssertEqual(commands.count, 1)
    }

    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let publisher = UUID()
        let controlID = UUID().uuidString.lowercased()
        let pairing: PhonePairing
        let phone: PhoneRepository
        let feed: DeviceWidgetFeed

        init(isPlaying: Bool = true) throws {
            pairing = try PhonePairing(endpoint: "https://hub.example.ts.net:9443/wokintosh/v1/widgets",
                                       token: String(repeating: "A", count: 43))
            phone = PhoneRepository(cache: PhoneSnapshotCache(directory: root), credentials: DeviceWidgetTestCredentials(),
                                    client: PhoneFeedClient())
            let now = Date()
            let source = DeviceWidgetMusic(hostID: "local", name: "Studio", observedAt: now, state: .ready, title: "Track",
                                           artist: "Artist", isPlaying: isPlaying, controlID: controlID)
            feed = DeviceWidgetFeed(publisherID: publisher, generatedAt: now, music: [source])
            try phone.pair(pairing)
        }

        func receipt(in snapshot: PhoneDeviceWidgetSnapshot) throws -> PhoneMusicPlaybackReceipt {
            try XCTUnwrap(snapshot.playbackReceipt(for: feed.music[0], action: .next, at: Date()))
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }
}

private final class DeviceWidgetTestCredentials: PhoneCredentialStore, @unchecked Sendable {
    private var pairing: PhonePairing?
    func load() throws -> PhonePairing? { pairing }
    func save(_ value: PhonePairing) throws { pairing = value }
    func remove() throws { pairing = nil }
}

private actor RecordingDeviceWidgetClient: PhoneDeviceWidgetFetching {
    private var feed: DeviceWidgetFeed
    private let failure: URLError?
    private var followUp: [DeviceWidgetFeed]
    private let playbackResponse: DeviceWidgetFeed?
    private(set) var reads = 0
    private(set) var commands: [MobileMusicCommand] = []

    init(feed: DeviceWidgetFeed, failure: URLError? = nil, followUp: [DeviceWidgetFeed] = [],
         playbackResponse: DeviceWidgetFeed? = nil) {
        self.feed = feed
        self.failure = failure
        self.followUp = followUp
        self.playbackResponse = playbackResponse
    }

    func update(_ feed: DeviceWidgetFeed) { self.feed = feed }
    func fetchDeviceWidgets(_ pairing: PhonePairing) async throws -> DeviceWidgetFeed {
        reads += 1
        if !commands.isEmpty, !followUp.isEmpty { feed = followUp.removeFirst() }
        return feed
    }
    func performMusic(_ command: MobileMusicCommand, pairing: PhonePairing) async throws -> DeviceWidgetFeed? {
        commands.append(command)
        if let failure { throw failure }
        return playbackResponse
    }
}

private actor SuspendedDeviceWidgetClient: PhoneDeviceWidgetFetching {
    private var responses: [CheckedContinuation<DeviceWidgetFeed, Error>?] = []
    private var started: [Int: CheckedContinuation<Void, Never>] = [:]

    func fetchDeviceWidgets(_ pairing: PhonePairing) async throws -> DeviceWidgetFeed {
        try await withCheckedThrowingContinuation { continuation in
            responses.append(continuation)
            started.removeValue(forKey: responses.count)?.resume()
        }
    }

    func performMusic(_ command: MobileMusicCommand, pairing: PhonePairing) async throws -> DeviceWidgetFeed? {
        XCTFail("A refresh should not submit a command")
        return nil
    }

    func waitUntilStarted(_ count: Int = 1) async {
        if responses.count < count { await withCheckedContinuation { started[count] = $0 } }
    }

    func finish(_ result: Result<DeviceWidgetFeed, Error>, request: Int = 0) {
        responses[request]?.resume(with: result)
        responses[request] = nil
    }
}


private actor WidgetRefreshRegistrationRecorder {
    private(set) var requests: [WidgetRefreshRegistration] = []

    func send(_ request: WidgetRefreshRegistration) -> WidgetRefreshReceipt {
        requests.append(request)
        return WidgetRefreshReceipt(registered: request.options != nil, deliveryConfigured: request.options != nil)
    }
}
