import FleetBridgeCore
import UserNotifications
import XCTest

@MainActor final class DesktopAgentNotificationTests: XCTestCase {
    private typealias Notifications = DesktopAgentNotifications
    private let time = Date()
    private let context = DesktopAgentNotifications.Context(source: .local, fleetID: UUID(), listID: UUID())

    func testFirstReadingAndRepeatedNeedsYouReadingStaySilent() {
        var transitions = Notifications.Transitions()
        let row = row(.needsAttention, at: 0)
        XCTAssertTrue(transitions.update(context: context, rows: [row], at: time).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [row], at: date(5)).isEmpty)
        let unchanged = self.row(.needsAttention, at: 5)
        XCTAssertTrue(transitions.update(context: context, rows: [unchanged], at: date(5)).isEmpty)
    }

    func testLiveTransitionsUseExactNameAndAlertAgainOnAnotherTurn() throws {
        var transitions = Notifications.Transitions()
        let working = row(.working, at: 0)
        XCTAssertTrue(transitions.update(context: context, rows: [working], at: time).isEmpty)
        let attention = row(.needsAttention, at: 3, activity: "Approval needed")
        let event = try XCTUnwrap(transitions.update(context: context, rows: [attention], at: date(3)).first)
        XCTAssertEqual(event.kind, .needsYou)
        XCTAssertEqual(event.title, "Payments / Ågent needs you")
        XCTAssertEqual(event.status, "Waiting for approval")
        XCTAssertEqual(event.route.rowID, attention.id)
        XCTAssertTrue(transitions.update(context: context, rows: [working], at: date(4)).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [attention], at: date(5)).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [row(.working, at: 6)], at: date(6)).isEmpty)
        let next = transitions.update(context: context, rows: [row(.needsAttention, at: 9)], at: date(9))
        XCTAssertEqual(next.map(\.kind), [.needsYou])
    }

    func testDoneUsesNewCompletionReceiptAndIgnoresOrdinaryFinishedRows() {
        var transitions = Notifications.Transitions()
        _ = transitions.update(context: context, rows: [row(.working, at: 0)], at: time)
        let done = row(.finished, at: 3, pending: true, activity: "Turn completed")
        let events = transitions.update(context: context, rows: [done], at: date(3))
        XCTAssertEqual(events.map(\.kind), [.done])
        XCTAssertEqual(events.first?.status, "Turn completed")
        XCTAssertTrue(transitions.update(context: context, rows: [done], at: date(4)).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [row(.finished, at: 6)], at: date(6)).isEmpty)
    }

    func testOfflineAndStaleReadingsReestablishTheBaselineBeforeAlerting() {
        var transitions = Notifications.Transitions()
        _ = transitions.update(context: context, rows: [row(.working, at: 0)], at: time)
        let disconnected = row(.needsAttention, at: 2, connected: false)
        XCTAssertTrue(transitions.update(context: context, rows: [disconnected], at: date(2)).isEmpty)
        let recovered = row(.needsAttention, at: 3)
        XCTAssertTrue(transitions.update(context: context, rows: [recovered], at: date(3)).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [row(.working, at: 4)], at: date(4)).isEmpty)
        let stale = row(.needsAttention, at: 5)
        XCTAssertTrue(transitions.update(context: context, rows: [stale], at: date(200)).isEmpty)
        XCTAssertTrue(transitions.update(context: context, rows: [row(.needsAttention, at: 201)], at: date(201)).isEmpty)
    }

    func testScopeChangesAndExplicitResetDiscardPreviousReadings() {
        var transitions = Notifications.Transitions()
        _ = transitions.update(context: context, rows: [row(.working, at: 0)], at: time)
        let otherList = Notifications.Context(source: .local, fleetID: context.fleetID, listID: UUID())
        XCTAssertTrue(transitions.update(context: otherList, rows: [row(.needsAttention, at: 2)], at: date(2)).isEmpty)
        _ = transitions.update(context: otherList, rows: [row(.working, at: 3)], at: date(3))
        let published = Notifications.Context(source: .published, fleetID: context.fleetID, listID: otherList.listID)
        XCTAssertTrue(transitions.update(context: published, rows: [row(.needsAttention, at: 4)], at: date(4)).isEmpty)
        _ = transitions.update(context: published, rows: [row(.working, at: 5)], at: date(5))
        transitions = .init()
        XCTAssertTrue(transitions.update(context: published, rows: [row(.needsAttention, at: 6)], at: date(6)).isEmpty)
    }

    func testKnownEmptyHostCanReportNewAttentionButOlderSessionCannot() {
        var transitions = Notifications.Transitions()
        _ = transitions.update(context: context, rows: [], sourceObservations: ["mac": time], at: time)
        let first = row(.needsAttention, at: 2, sourceAt: 3)
        let backlog = row(.needsAttention, at: -1, sourceAt: 3, id: "backlog")
        let events = transitions.update(context: context, rows: [first, backlog],
                                        sourceObservations: ["mac": date(3)], at: date(3))
        XCTAssertEqual(events.map(\.route.rowID), [first.id])
    }

    func testPreferencesAreIndependentAndRequireExplicitAuthorization() async {
        let defaults = fixtureDefaults()
        var authorization = Notifications.Permission.notDetermined
        var requests = 0
        let notifications = Notifications(defaults: defaults, authorization: { authorization }, requestPermission: {
            requests += 1
            authorization = .allowed
            return true
        }, deliver: { _ in XCTFail("Changing preferences must not send notifications") })
        await notifications.refreshPermission()
        notifications.observe(context: context, rows: [row(.needsAttention, at: 0)], at: time)
        XCTAssertEqual(requests, 0)
        XCTAssertFalse(notifications.preferences.needsYou)
        XCTAssertFalse(notifications.preferences.done)

        await notifications.set(.done, enabled: true)
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(notifications.preferences.done)
        XCTAssertFalse(notifications.preferences.needsYou)
        await notifications.set(.needsYou, enabled: true)
        XCTAssertEqual(requests, 1)
        await notifications.set(.done, enabled: false)

        let reopened = Notifications(defaults: defaults, authorization: { .allowed }, requestPermission: { false }, deliver: { _ in })
        XCTAssertTrue(reopened.preferences.needsYou)
        XCTAssertFalse(reopened.preferences.done)
    }

    func testDeniedPermissionKeepsRequestedKindOff() async {
        let notifications = Notifications(defaults: fixtureDefaults(), authorization: { .denied }, requestPermission: {
            XCTFail("macOS permission was already denied")
            return false
        }, deliver: { _ in XCTFail("Unauthorized notifications cannot be delivered") })
        await notifications.set(.needsYou, enabled: true)
        XCTAssertTrue(notifications.permissionRequired)
        XCTAssertFalse(notifications.preferences.needsYou)
    }

    func testOnlyOptedInTransitionsUseNativePayloadAndStableRoute() async {
        let delivered = expectation(description: "Needs You request is delivered")
        delivered.assertForOverFulfill = true
        let notifications = Notifications(defaults: fixtureDefaults(), authorization: { .allowed }, requestPermission: {
            XCTFail("macOS permission was already granted")
            return false
        }, deliver: { [context] request in
            XCTAssertEqual(request.content.title, "Payments / Ågent needs you")
            XCTAssertEqual(request.content.body, "Waiting for input")
            XCTAssertEqual(Notifications.Route(userInfo: request.content.userInfo)?.context, context)
            XCTAssertEqual(Notifications.Route(userInfo: request.content.userInfo)?.rowID, "3:mac5:codex7:session")
            delivered.fulfill()
        })
        await notifications.set(.needsYou, enabled: true)
        notifications.observe(context: context, rows: [row(.working, at: 0)], at: time)
        notifications.observe(context: context, rows: [row(.finished, at: 2, pending: true)], at: date(2))
        notifications.observe(context: context, rows: [row(.working, at: 3)], at: date(3))
        let attention = row(.needsAttention, at: 4, activity: "Input needed")
        notifications.observe(context: context, rows: [attention], at: date(4))
        notifications.observe(context: context, rows: [attention], at: date(4))
        await fulfillment(of: [delivered], timeout: 2)
    }

    func testPendingDeliveryCannotSendAnOlderTurnAfterTheAgentNeedsYouAgain() async throws {
        let firstAuthorizationStarted = expectation(description: "First alert is waiting for authorization")
        let latestDelivered = expectation(description: "Latest turn was delivered")
        let obsoleteDelivered = expectation(description: "Obsolete turn was delivered")
        obsoleteDelivered.isInverted = true
        var authorizationChecks = 0
        var resolveFirstAuthorization: CheckedContinuation<Notifications.Permission, Never>?
        let notifications = Notifications(defaults: fixtureDefaults(), authorization: {
            authorizationChecks += 1
            if authorizationChecks == 2 {
                return await withCheckedContinuation {
                    resolveFirstAuthorization = $0
                    firstAuthorizationStarted.fulfill()
                }
            }
            return .allowed
        }, requestPermission: { false }, deliver: { request in
            if request.content.body == "Waiting for input" { latestDelivered.fulfill() }
            else { obsoleteDelivered.fulfill() }
        })
        await notifications.set(.needsYou, enabled: true)
        notifications.observe(context: context, rows: [row(.working, at: 0)], at: time)
        notifications.observe(context: context, rows: [row(.needsAttention, at: 1, activity: "Approval needed")], at: date(1))
        await fulfillment(of: [firstAuthorizationStarted], timeout: 2)
        let resume = try XCTUnwrap(resolveFirstAuthorization)

        notifications.observe(context: context, rows: [row(.working, at: 2)], at: date(2))
        notifications.observe(context: context, rows: [row(.needsAttention, at: 3, activity: "Input needed")], at: date(3))
        await fulfillment(of: [latestDelivered], timeout: 2)
        resume.resume(returning: .allowed)
        await fulfillment(of: [obsoleteDelivered], timeout: 0.1)
    }

    private func row(_ state: AgentState, at seconds: TimeInterval, sourceAt: TimeInterval? = nil, id: String = "session",
                     connected: Bool = true, pending: Bool = false, activity: String? = nil) -> Notifications.Row {
        let session = AgentSession(id: id, provider: "codex", title: "Payments / Ågent", project: "payments",
                                   state: state, updatedAt: date(seconds), activity: activity)
        return Notifications.Row(row: SessionRow(hostID: "mac", hostName: "Mac", session: session,
                                                  connected: connected, completionPending: pending),
                                 sourceObservedAt: date(sourceAt ?? seconds))
    }

    private func date(_ seconds: TimeInterval) -> Date { time.addingTimeInterval(seconds) }

    private func fixtureDefaults() -> UserDefaults {
        let suite = "DesktopAgentNotificationTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}
