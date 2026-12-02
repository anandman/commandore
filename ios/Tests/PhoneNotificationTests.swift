import XCTest
import FleetBridgeCore
import UserNotifications

@MainActor final class PhoneNotificationTests: XCTestCase {
    func testOptInRequestsAuthorizationAndFollowsSelectedListAndToken() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.retry()
        XCTAssertEqual(controller.preferences, .init())
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertEqual(fixture.permissionRequests, 0)
        XCTAssertEqual(fixture.apnsRequests, 0)

        await controller.set(.needsYou, enabled: true)
        controller.receivedDeviceToken(Data([0x01, 0xa9]))
        await controller.retry()
        let attention = try XCTUnwrap(fixture.requests.last?.options)
        XCTAssertTrue(attention.needsYou)
        XCTAssertFalse(attention.done)
        XCTAssertEqual(attention.viewID, fixture.context.viewID)
        XCTAssertEqual(attention.deviceToken, "01a9")
        XCTAssertEqual(attention.environment, .sandbox)
        XCTAssertEqual(fixture.permissionRequests, 1)

        let changedList = UUID()
        controller.setContext(.init(pairing: fixture.context.pairing, publisherID: fixture.context.publisherID, viewID: changedList))
        await controller.set(.done, enabled: true)
        controller.receivedDeviceToken(Data([0xff]))
        await controller.retry()
        let both = try XCTUnwrap(fixture.requests.last?.options)
        XCTAssertEqual(both.viewID, changedList)
        XCTAssertEqual(both.deviceToken, "ff")
        XCTAssertEqual(fixture.requests.last?.deviceID, fixture.requests.first?.deviceID)
        XCTAssertTrue(both.needsYou)
        XCTAssertTrue(both.done)
        XCTAssertEqual(fixture.permissionRequests, 1)
    }

    func testOfflineRemovalRetriesWithTheSameDeviceAfterRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        var controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.done, enabled: true)
        controller.receivedDeviceToken(Data([0xff]))
        await controller.retry()
        let registration = try XCTUnwrap(fixture.requests.last)
        XCTAssertEqual(registration.revision, 1)

        fixture.unavailable = true
        let canUnpairOffline = await controller.removeBeforeUnpair()
        XCTAssertFalse(canUnpairOffline)
        XCTAssertEqual(controller.preferences, .init())
        XCTAssertTrue(controller.hasRegistration)
        XCTAssertEqual(controller.status, .removalPending)
        XCTAssertNil(fixture.requests.last?.options)
        let failedRemoval = try XCTUnwrap(fixture.requests.last)
        XCTAssertGreaterThan(failedRemoval.revision, registration.revision)

        controller = fixture.makeController()
        controller.setContext(fixture.context)
        fixture.unavailable = false
        await controller.retry()
        let confirmedRemoval = try XCTUnwrap(fixture.requests.last)
        XCTAssertEqual(confirmedRemoval.deviceID, registration.deviceID)
        XCTAssertGreaterThan(confirmedRemoval.revision, failedRemoval.revision)
        XCTAssertNil(confirmedRemoval.options)
        XCTAssertFalse(controller.hasRegistration)
        XCTAssertEqual(controller.status, .off)
    }

    func testOptOutRemovesAnInFlightRegistration() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.suspendRegistration = true
        let controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.needsYou, enabled: true)
        controller.receivedDeviceToken(Data([0x01]))
        await fixture.waitForRegistration()

        await controller.set(.needsYou, enabled: false)
        fixture.finishRegistration()
        await controller.retry()

        XCTAssertEqual(fixture.requests.count, 2)
        XCTAssertNotNil(fixture.requests.first?.options)
        XCTAssertNil(fixture.requests.last?.options)
        XCTAssertFalse(controller.hasRegistration)
        XCTAssertEqual(controller.status, .off)
    }

    func testNarrowedPreferencesRemoveOldAlertsBeforeReceivingANewToken() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        var controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.needsYou, enabled: true)
        await controller.set(.done, enabled: true)
        controller.receivedDeviceToken(Data([0x01]))
        await controller.retry()
        XCTAssertTrue(try XCTUnwrap(fixture.requests.last?.options).needsYou)

        controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.needsYou, enabled: false)
        await controller.retry()
        XCTAssertNil(fixture.requests.last?.options)
        XCTAssertTrue(controller.preferences.done)
        XCTAssertFalse(controller.hasRegistration)

        controller.receivedDeviceToken(Data([0x02]))
        await controller.retry()
        let remaining = try XCTUnwrap(fixture.requests.last?.options)
        XCTAssertFalse(remaining.needsYou)
        XCTAssertTrue(remaining.done)
    }

    func testSuccessfulFeedRefreshRetriesOfflineRemovalForAnUnchangedList() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.done, enabled: true)
        controller.receivedDeviceToken(Data([0x01]))
        await controller.retry()
        fixture.unavailable = true
        let canUnpairOffline = await controller.removeBeforeUnpair()
        XCTAssertFalse(canUnpairOffline)

        let cache = PhoneSnapshotCache(directory: fixture.directory.appendingPathComponent("feed"))
        try cache.store(fixture.feed, fetchedAt: Date())
        try cache.markUnavailable()
        let repository = PhoneRepository(cache: cache, credentials: FixedCredentials(pairing: fixture.context.pairing),
                                         client: FixedFeed(feed: fixture.feed))
        let store = PhoneStore(repository: repository, notifications: controller)
        let removal = expectation(description: "The recovered publisher receives the pending removal")
        fixture.unavailable = false
        fixture.onRequest = { request in
            if request.options == nil { removal.fulfill() }
        }

        await store.refresh()
        await fulfillment(of: [removal], timeout: 2)
        XCTAssertEqual(store.snapshot.state, .current)
        XCTAssertFalse(controller.hasRegistration)
    }

    private struct FixedCredentials: PhoneCredentialStore {
        let pairing: PhonePairing

        func load() throws -> PhonePairing? { pairing }
        func save(_ value: PhonePairing) throws { throw PhoneStorageError.keychain }
        func remove() throws { throw PhoneStorageError.keychain }
    }

    private struct FixedFeed: PhoneFetching {
        let feed: PublishedWidgetFeed

        func fetch(_ pairing: PhonePairing) async throws -> PublishedWidgetFeed { feed }
    }

    func testSystemPermissionDenialDoesNotRegisterOrSaveAnOptIn() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.grantPermission = false
        let controller = fixture.makeController()
        controller.setContext(fixture.context)
        await controller.set(.done, enabled: true)
        XCTAssertEqual(controller.status, .systemPermissionRequired)
        XCTAssertEqual(controller.preferences, .init())
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertEqual(fixture.apnsRequests, 0)
    }

    @MainActor private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let feed = PhoneFixtures.feed()
        let context: PhoneNotifications.Context
        var requests: [AgentNotificationRegistration] = []
        var unavailable = false
        var onRequest: ((AgentNotificationRegistration) -> Void)?
        var grantPermission = true
        var authorization: UNAuthorizationStatus = .notDetermined
        var permissionRequests = 0
        var apnsRequests = 0
        var suspendRegistration = false
        private var registrationStarted: CheckedContinuation<Void, Never>?
        private var blockedRegistration: CheckedContinuation<Void, Never>?

        init() throws {
            let pairing = try PhonePairing(endpoint: "https://publisher.ts.net:9443/feed", token: String(repeating: "a", count: 43))
            context = .init(pairing: pairing, publisherID: feed.publisherID, viewID: feed.widgets.first?.id)
        }

        func makeController() -> PhoneNotifications {
            PhoneNotifications(environment: .sandbox, stateURL: directory.appendingPathComponent("notifications.json"),
                               authorization: { self.authorization }, requestPermission: {
                self.permissionRequests += 1
                self.authorization = self.grantPermission ? .authorized : .denied
                return self.grantPermission
            }, registerForAPNs: { self.apnsRequests += 1 }, update: { request, _ in
                self.requests.append(request)
                self.onRequest?(request)
                if self.suspendRegistration, request.options != nil {
                    await withCheckedContinuation { continuation in
                        self.blockedRegistration = continuation
                        self.registrationStarted?.resume()
                        self.registrationStarted = nil
                    }
                }
                if self.unavailable { throw PhoneFetchError.unavailable }
                return AgentNotificationReceipt(registered: request.options != nil, deliveryConfigured: true)
            })
        }

        func waitForRegistration() async {
            guard blockedRegistration == nil else { return }
            await withCheckedContinuation { registrationStarted = $0 }
        }

        func finishRegistration() {
            suspendRegistration = false
            blockedRegistration?.resume()
            blockedRegistration = nil
        }

        func cleanUp() { try? FileManager.default.removeItem(at: directory) }
    }
}
