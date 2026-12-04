import FleetBridgeCore
import XCTest

@MainActor final class DesktopPublishedFleetTests: XCTestCase {
    func testPairingUsesPublisherListsAndRestoresSelection() async throws {
        var feed = PhoneFixtures.feed(includeControls: true)
        let first = try XCTUnwrap(feed.widgets.first)
        let second = PublishedWidget(id: UUID(), name: "Another List", agents: try XCTUnwrap(first.agents))
        feed.widgets.append(second)
        FleetResponse.data = try feed.encoded()
        FleetResponse.status = 200
        let (defaults, credentials, client) = fixture()
        let store = DesktopFleetStore(preview: false, defaults: defaults, credentials: credentials, publishedClient: client)
        let value = try pairing()
        try await store.pair(String(decoding: value.encoded(), as: UTF8.self))
        XCTAssertEqual(store.source, .published)
        XCTAssertNil(store.snapshot)
        XCTAssertEqual(credentials.saved, value)
        XCTAssertEqual(store.views.map(\.id), [first.id, second.id])
        store.selectView(second.id)

        let reopened = DesktopFleetStore(preview: false, defaults: defaults, credentials: credentials, publishedClient: client)
        await reopened.refresh()
        XCTAssertEqual(reopened.source, .published)
        XCTAssertEqual(reopened.selectedView?.id, second.id)
        XCTAssertFalse(reopened.agents(at: Date())?.rows.isEmpty ?? true)
        XCTAssertEqual(FleetResponse.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer " + value.token)
        XCTAssertNil(FleetResponse.lastRequest?.url?.query)
    }

    func testAgentActionUsesPublishedAuthorityAndRevocationClearsItsRows() async throws {
        let feed = PhoneFixtures.feed(includeControls: true)
        FleetResponse.data = try feed.encoded()
        FleetResponse.status = 200
        let (defaults, credentials, client) = fixture()
        let store = DesktopFleetStore(preview: false, defaults: defaults, credentials: credentials, publishedClient: client)
        try await store.pair(String(decoding: pairing().encoded(), as: UTF8.self))
        let row = try XCTUnwrap(store.agents(at: Date())?.rows.first { $0.completionPending })
        let command = try XCTUnwrap(store.command(.reviewDone, controls: row.controls, rowID: row.id))
        XCTAssertEqual(command.publisherID, feed.publisherID)
        await store.perform(command)
        XCTAssertEqual(FleetResponse.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(FleetResponse.lastRequest?.url?.path, "/wokintosh/v1/agent-actions")

        FleetResponse.status = 401
        await store.refresh()
        XCTAssertTrue(store.offline)
        XCTAssertNil(store.publishedFeed)
        XCTAssertNil(store.agents(at: Date()))
    }

    func testRejectedReplacementKeepsOriginalFleet() async throws {
        let feed = PhoneFixtures.feed()
        FleetResponse.data = try feed.encoded()
        FleetResponse.status = 200
        let (defaults, credentials, client) = fixture()
        let store = DesktopFleetStore(preview: false, defaults: defaults, credentials: credentials, publishedClient: client)
        let original = try pairing()
        try await store.pair(String(decoding: original.encoded(), as: UTF8.self))
        FleetResponse.status = 401
        do {
            try await store.pair(String(decoding: pairing(host: "second.example.ts.net").encoded(), as: UTF8.self))
            XCTFail("Expected invalid replacement")
        } catch let error as DesktopFleetError {
            XCTAssertEqual(error.localizedDescription, DesktopFleetError.invalidPairing.localizedDescription)
        }
        XCTAssertEqual(credentials.saved, original)
        XCTAssertEqual(store.publishedFeed?.publisherID, feed.publisherID)
    }

    func testMacWidgetReviewsThroughItsSelectedPublisherAndRejectsOtherFleets() async throws {
        let feed = PhoneFixtures.feed(includeControls: true)
        FleetResponse.data = try feed.encoded()
        FleetResponse.status = 200
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let exchange = DesktopWidgetExchange(directory: folder)
        let (defaults, credentials, client) = fixture()
        let store = DesktopFleetStore(preview: false, defaults: defaults, credentials: credentials,
                                      publishedClient: client, widgetExchange: exchange)
        try await store.pair(String(decoding: pairing().encoded(), as: UTF8.self))
        let list = try XCTUnwrap(exchange.read())
        XCTAssertEqual(list.publisherID, feed.publisherID)
        let row = try XCTUnwrap(list.rows.first(where: \.completionPending))
        let command = try XCTUnwrap(list.review(for: row, at: Date()))
        try exchange.submit(command)
        await store.processWidgetRequests()
        XCTAssertEqual(try exchange.result(for: command.id), true)
        XCTAssertEqual(FleetResponse.lastRequest?.httpMethod, "POST")

        let different = AgentControlCommand(publisherID: UUID(), widgetID: list.listID, rowID: row.id,
                                            action: .reviewDone, revision: command.revision)
        FleetResponse.lastRequest = nil
        try exchange.submit(different)
        await store.processWidgetRequests()
        XCTAssertEqual(try exchange.result(for: different.id), false)
        XCTAssertNil(FleetResponse.lastRequest)
    }

    private func fixture() -> (UserDefaults, TestFleetCredentials, PhoneFeedClient) {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FleetResponse.self]
        return (defaults, TestFleetCredentials(), PhoneFeedClient(configuration: configuration))
    }

    private func pairing(host: String = "fleet.example.ts.net") throws -> PhonePairing {
        try PhonePairing(endpoint: "https://\(host):9443/wokintosh/v1/widgets", token: String(repeating: "A", count: 43))
    }
}

final class TestFleetCredentials: DesktopFleetCredentials {
    var saved: PhonePairing?

    func load() throws -> PhonePairing? { saved }
    func save(_ pairing: PhonePairing) throws { saved = pairing }
    func remove() throws { saved = nil }
}

private final class FleetResponse: URLProtocol {
    static var data = Data()
    static var status = 200
    static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
