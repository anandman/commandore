import FleetBridgeCore
import XCTest

final class PhoneTabRefreshTests: XCTestCase {
    @MainActor func testCachedTabsAppearBeforeSlowFetchAndManualRefreshJoins() async throws {
        for tab in [PhoneAppTab.usage, .gitea] {
            let fixture = try TabFixture()
            defer { fixture.cleanup() }
            let initial = fixture.enqueue()
            initial.respond(with: try fixture.payload(tab, value: 30))
            if tab == .usage { _ = try await fixture.usage.refresh() }
            else { _ = try await fixture.issues.refresh() }

            let response = fixture.enqueue()
            let store = PhoneStore(repository: fixture.phone, tabClient: fixture.client)
            store.tab = tab
            let start = ContinuousClock.now
            let auto = Task { await store.refreshSelectedTab() }
            await fulfillment(of: [response.started], timeout: 3)
            let cached = start.duration(to: .now)
            XCTAssertEqual(value(in: store, for: tab), 30)

            let tap = Task {
                if tab == .usage { await store.refreshUsage(manual: true) }
                else { await store.refreshGitea(manual: true) }
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(1))
            while !(tab == .usage ? store.manuallyRefreshingUsage : store.manuallyRefreshingGitea),
                  ContinuousClock.now < deadline { await Task.yield() }
            XCTAssertTrue(tab == .usage ? store.manuallyRefreshingUsage : store.manuallyRefreshingGitea)
            try await Task.sleep(for: .milliseconds(450))
            XCTAssertEqual(fixture.requestCount, 2)
            XCTAssertEqual(value(in: store, for: tab), 30)
            response.respond(with: try fixture.payload(tab, value: 60))
            await auto.value
            await tap.value
            XCTAssertEqual(value(in: store, for: tab), 60)
            XCTAssertFalse(store.manuallyRefreshingUsage || store.manuallyRefreshingGitea)
            print("TAB TIMING \(tab.rawValue) cache-ready \(cached), fresh \(start.duration(to: .now))")
        }
    }

    func testLatestUsageRequestWinsWhenAnOlderRequestFinishesFirst() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let first = fixture.enqueue()
        let second = fixture.enqueue()
        let older = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [first.started], timeout: 3)
        let newer = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [second.started], timeout: 3)
        first.respond(with: try fixture.payload(.usage, value: 30))
        let initial = try await older.value
        XCTAssertEqual(initial.feed?.selections.first?.provider.windows.first?.remaining, 30)
        second.respond(with: try fixture.payload(.usage, value: 60))
        let latest = try await newer.value
        XCTAssertEqual(latest.feed?.selections.first?.provider.windows.first?.remaining, 60)
        XCTAssertEqual(try fixture.usage.snapshot().feed, latest.feed)
    }

    func testLateUsage404CannotEraseNewerData() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let first = fixture.enqueue()
        let second = fixture.enqueue()
        let older = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [first.started], timeout: 3)
        let newer = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [second.started], timeout: 3)
        second.respond(with: try fixture.payload(.usage, value: 60))
        let latest = try await newer.value
        first.respond(with: Data(), status: 404)
        let late = try await older.value
        XCTAssertEqual(late, latest)
        XCTAssertEqual(try fixture.usage.snapshot(), latest)
    }

    func testNewerUsage404HidesArchivedDataEvenIfOlderRequestFinishesLast() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let first = fixture.enqueue()
        let second = fixture.enqueue()
        let older = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [first.started], timeout: 3)
        let newer = Task { try await fixture.usage.refresh() }
        await fulfillment(of: [second.started], timeout: 3)
        second.respond(with: Data(), status: 404)
        let missing = try await newer.value
        first.respond(with: try fixture.payload(.usage, value: 30))
        let late = try await older.value
        XCTAssertEqual(late.state, .updateRequired)
        XCTAssertEqual(missing, late)
        XCTAssertEqual(try fixture.usage.snapshot(), missing)
    }

    func testUnpairInvalidatesArchivedTabWidgetsAndRemovesUsageCache() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let usage = fixture.enqueue()
        usage.respond(with: try fixture.payload(.usage, value: 30))
        let cached = try await fixture.usage.refresh()
        let issues = fixture.enqueue()
        issues.respond(with: try fixture.payload(.gitea, value: 30))
        _ = try await fixture.issues.refresh()
        let generation = try XCTUnwrap(cached.generation)
        let coordinator = PhoneRepositoryCoordinator(directory: fixture.phone.cache.directory)
        XCTAssertTrue(coordinator.widgetDisplayAllowed(for: .usage, generation: generation))
        XCTAssertTrue(coordinator.widgetDisplayAllowed(for: .gitea, generation: generation))
        try fixture.phone.unpair()
        XCTAssertFalse(coordinator.widgetDisplayAllowed(for: .usage, generation: generation))
        XCTAssertFalse(coordinator.widgetDisplayAllowed(for: .gitea, generation: generation))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.phone.cache.directory.appendingPathComponent("usage.json").path))
    }

    func testPublisherReplacementInvalidatesWidgetDisplayGeneration() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let reply = fixture.enqueue()
        reply.respond(with: try fixture.payload(.usage, value: 30))
        let cached = try await fixture.usage.refresh()
        let oldGeneration = try XCTUnwrap(cached.generation)
        let replacement = PublishedWidgetFeed(publisherID: UUID(), publisherName: "Replacement", publishedAt: .now, widgets: [])
        let reader = PhoneRepository(cache: fixture.phone.cache, credentials: fixture.phone.credentials,
                                     client: TabAgentFeed(feed: replacement))
        let current = try await reader.refresh()
        XCTAssertEqual(current.feed?.publisherID, replacement.publisherID)
        XCTAssertNotEqual(current.generation, oldGeneration)
        XCTAssertNil(try fixture.usage.snapshot().feed)
        let coordinator = PhoneRepositoryCoordinator(directory: fixture.phone.cache.directory)
        XCTAssertFalse(coordinator.widgetDisplayAllowed(for: .usage, generation: oldGeneration))
    }

    func testMissingCredentialInvalidatesAnArchivedUsageEntry() async throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        let response = fixture.enqueue()
        response.respond(with: try fixture.payload(.usage, value: 30))
        let cached = try await fixture.usage.refresh()
        let generation = try XCTUnwrap(cached.generation)
        try fixture.phone.credentials.remove()
        XCTAssertFalse(try fixture.phone.snapshot().paired)
        let coordinator = PhoneRepositoryCoordinator(directory: fixture.phone.cache.directory)
        XCTAssertFalse(coordinator.widgetDisplayAllowed(for: .usage, generation: generation))
    }

    func testTabContextReadsPublisherMetadataAndSupportsOlderCacheFiles() throws {
        let fixture = try TabFixture()
        defer { fixture.cleanup() }
        XCTAssertEqual(fixture.phone.cache.status().publisherID, fixture.publisher)
        try fixture.phone.cache.markUnavailable()
        XCTAssertEqual(fixture.phone.cache.status().publisherID, fixture.publisher)
        let connection = fixture.phone.cache.directory.appendingPathComponent("connection.json")
        try Data("{\"state\":\"offline\"}".utf8).write(to: connection)
        XCTAssertNil(fixture.phone.cache.status().publisherID)
        XCTAssertEqual(try fixture.phone.widgetRefreshContext()?.publisherID, fixture.publisher)
    }

    @MainActor private func value(in store: PhoneStore, for tab: PhoneAppTab) -> Int? {
        if tab == .usage {
            return store.visibleUsageSnapshot.feed?.selections.first?.provider.windows.first?.remaining.map(Int.init)
        }
        return store.visibleGiteaSnapshot.feed?.issues.first?.number
    }
}

private final class TabFixture: @unchecked Sendable {
    let phone: PhoneRepository
    let client: PhoneFeedClient
    let publisher = UUID()
    let host: String
    private let lock = NSLock()
    private var pending: [TabResponse] = []
    private var requests = 0
    var requestCount: Int { lock.withLock { requests } }
    var usage: PhoneUsageRepository { PhoneUsageRepository(phone: phone, client: client) }
    var issues: PhoneGiteaRepository { PhoneGiteaRepository(phone: phone, client: client) }

    init() throws {
        host = "fixture-\(UUID().uuidString.lowercased()).example.ts.net"
        let pairing = try PhonePairing(endpoint: "https://\(host):9443/wokintosh/v1/widgets", token: String(repeating: "A", count: 43))
        let feed = PublishedWidgetFeed(publisherID: publisher, publisherName: "Fixture", publishedAt: .now, widgets: [])
        let cache = PhoneSnapshotCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try cache.store(feed, fetchedAt: .now)
        phone = PhoneRepository(cache: cache, credentials: TabCredentials(pairing), client: TabAgentFeed(feed: feed))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TabURLProtocol.self]
        client = PhoneFeedClient(configuration: configuration)
        TabURLProtocol.add(self, host: host)
    }

    func enqueue() -> TabResponse {
        let response = TabResponse()
        lock.withLock { pending.append(response) }
        return response
    }

    func nextResponse() -> TabResponse? {
        lock.withLock {
            requests += 1
            return pending.isEmpty ? nil : pending.removeFirst()
        }
    }

    func payload(_ tab: PhoneAppTab, value: Int) throws -> Data {
        if tab == .usage {
            let window = UsageFeed.Provider.Window(kind: "session", label: "5-hour", remaining: Double(value), resetsAt: nil)
            let provider = UsageFeed.Provider(provider: "claude", name: "Claude", observedAt: Date.now.timeIntervalSince1970,
                                              windows: [window], unavailable: false)
            return try JSONEncoder().encode(UsageFeed(publisherID: publisher, sources: [
                .init(id: "fixture", name: "Fixture", unavailable: false, providers: [provider])
            ]))
        }
        let url = URL(string: "https://example.ts.net/team/fixture/issues/\(value)")!
        let issue = GiteaIssue(id: Int64(value), number: value, project: "Fixture", title: "Fixture issue \(value)",
                               status: .needsAnand, updatedAt: .now, url: url)
        return try JSONEncoder().encode(GiteaIssueFeed(publisherID: publisher, state: .current, observedAt: .now, issues: [issue]))
    }

    func cleanup() {
        TabURLProtocol.remove(host: host)
        try? FileManager.default.removeItem(at: phone.cache.directory)
    }
}

private final class TabCredentials: PhoneCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var pairing: PhonePairing?
    init(_ pairing: PhonePairing) { self.pairing = pairing }
    func load() throws -> PhonePairing? { lock.withLock { pairing } }
    func save(_ value: PhonePairing) throws { lock.withLock { pairing = value } }
    func remove() throws { lock.withLock { pairing = nil } }
}

private struct TabAgentFeed: PhoneFetching {
    let feed: PublishedWidgetFeed
    func fetch(_ pairing: PhonePairing) async throws -> PublishedWidgetFeed { feed }
}

private final class TabResponse: @unchecked Sendable {
    let started = XCTestExpectation(description: "HTTP request started")
    private let lock = NSLock()
    private var reply: ((Data, Int) -> Void)?
    private var queued: (Data, Int)?

    func attach(_ send: @escaping (Data, Int) -> Void) {
        let pending = lock.withLock {
            reply = send
            return queued
        }
        started.fulfill()
        if let pending { send(pending.0, pending.1) }
    }

    func respond(with data: Data, status: Int = 200) {
        let send = lock.withLock {
            queued = (data, status)
            return reply
        }
        send?(data, status)
    }
}

private final class TabURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var fixtures: [String: TabFixture] = [:]

    static func add(_ fixture: TabFixture, host: String) { lock.withLock { fixtures[host] = fixture } }
    static func remove(host: String) { _ = lock.withLock { fixtures.removeValue(forKey: host) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let fixture = Self.lock.withLock({ Self.fixtures[host] }), let response = fixture.nextResponse() else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        response.attach { [weak self] data, status in
            guard let self, let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                       headerFields: ["Content-Length": "\(data.count)"]) else { return }
            self.client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}
