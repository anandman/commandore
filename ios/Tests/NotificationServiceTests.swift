import FleetBridgeCore
import UserNotifications
import XCTest

final class NotificationServiceTests: XCTestCase {
    private let token = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

    func testAuthenticatedPreviewReplacesBannerAndPreservesMetadata() throws {
        let pairing = try PhonePairing(endpoint: "https://test.tail.ts.net", token: token)
        let preview = AgentNotificationPreview(agentName: "Codex", kind: .done, status: "Completed the verification step.")
        let original = try banner(envelope: preview.seal(pairingToken: token))

        let rendered = NotificationService.render(original, loadRepository: { makeRepository(.success(pairing)) })

        XCTAssertEqual(rendered.title, preview.notificationTitle)
        XCTAssertEqual(rendered.body, "Completed the verification step.")
        XCTAssertEqual(rendered.subtitle, original.subtitle)
        XCTAssertEqual(rendered.categoryIdentifier, original.categoryIdentifier)
        XCTAssertEqual(rendered.threadIdentifier, original.threadIdentifier)
        XCTAssertEqual(rendered.badge, original.badge)
        XCTAssertEqual(rendered.sound, original.sound)
        XCTAssertEqual(rendered.userInfo as NSDictionary, original.userInfo as NSDictionary)
        XCTAssertEqual(original.title, "Agent finished")
        XCTAssertEqual(original.body, "Open Commandore to view your agents.")
    }

    func testAuthenticatedPreviewWithoutStatusKeepsGenericBody() throws {
        let pairing = try PhonePairing(endpoint: "https://test.tail.ts.net", token: token)
        let preview = AgentNotificationPreview(agentName: "Codex", kind: .done)
        let original = try banner(envelope: preview.seal(pairingToken: token))

        let rendered = NotificationService.render(original, loadRepository: { makeRepository(.success(pairing)) })

        XCTAssertEqual(rendered.title, preview.notificationTitle)
        XCTAssertEqual(rendered.body, "Open Commandore to view your agents.")
    }

    func testMissingMalformedOrUndecryptablePreviewKeepsOriginalBanner() throws {
        let pairing = try PhonePairing(endpoint: "https://test.tail.ts.net", token: token)
        let otherPairing = try PhonePairing(endpoint: pairing.endpoint, token: "BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        let envelope = try AgentNotificationPreview(agentName: "Codex", kind: .done).seal(pairingToken: token)

        let generic = banner()
        XCTAssertTrue(NotificationService.render(generic, loadRepository: {
            XCTFail("A generic notification should not access the Keychain.")
            return makeRepository(.success(pairing))
        }) === generic)
        let malformed = banner(envelope: "malformed")
        XCTAssertTrue(NotificationService.render(malformed, loadRepository: { makeRepository(.success(pairing)) }) === malformed)

        let encrypted = banner(envelope: envelope)
        XCTAssertTrue(NotificationService.render(encrypted, loadRepository: { makeRepository(.success(otherPairing)) }) === encrypted)
        XCTAssertTrue(NotificationService.render(encrypted, loadRepository: { makeRepository(.success(nil)) }) === encrypted)
        XCTAssertTrue(NotificationService.render(encrypted, loadRepository: { makeRepository(.failure(.keychain)) }) === encrypted)
    }

    func testLocallyRevokedPairingKeepsGenericBannerWhenKeychainDeletionFails() throws {
        let pairing = try PhonePairing(endpoint: "https://test.tail.ts.net", token: token)
        let repository = makeRepository(.success(pairing))
        let envelope = try AgentNotificationPreview(agentName: "Codex", kind: .done).seal(pairingToken: token)
        let original = banner(envelope: envelope)

        try repository.cache.requirePairing()
        XCTAssertThrowsError(try repository.credentials.remove())
        XCTAssertEqual(try repository.credentials.load(), pairing)

        XCTAssertTrue(NotificationService.render(original, loadRepository: { repository }) === original)
    }

    func testUnavailableSharedStorageKeepsGenericBanner() throws {
        let envelope = try AgentNotificationPreview(agentName: "Codex", kind: .done).seal(pairingToken: token)
        let original = banner(envelope: envelope)

        XCTAssertTrue(NotificationService.render(original, loadRepository: {
            throw PhoneStorageError.notConfigured
        }) === original)
    }

    private func makeRepository(_ pairing: Result<PhonePairing?, PhoneStorageError>) -> PhoneRepository {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return PhoneRepository(cache: PhoneSnapshotCache(directory: directory),
                               credentials: FixedCredentials(pairing: pairing), client: UnexpectedFetch())
    }

    private struct FixedCredentials: PhoneCredentialStore {
        let pairing: Result<PhonePairing?, PhoneStorageError>

        func load() throws -> PhonePairing? { try pairing.get() }
        func save(_ value: PhonePairing) throws { throw PhoneStorageError.keychain }
        func remove() throws { throw PhoneStorageError.keychain }
    }

    private struct UnexpectedFetch: PhoneFetching {
        func fetch(_ pairing: PhonePairing) async throws -> PublishedWidgetFeed {
            XCTFail("The notification service should only read local pairing state.")
            throw PhoneFetchError.unavailable
        }
    }

    private func banner(envelope: String? = nil) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Agent finished"
        content.body = "Open Commandore to view your agents."
        content.subtitle = "Subtitle"
        content.categoryIdentifier = "agent-update"
        content.threadIdentifier = "agent-list"
        content.badge = 3
        content.sound = .default
        content.userInfo = ["original-key": "original-value"]
        content.userInfo[AgentNotificationPreview.payloadKey] = envelope
        return content.copy() as! UNNotificationContent
    }
}
