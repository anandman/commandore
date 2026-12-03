import FleetBridgeCore
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        contentHandler(Self.render(request.content, loadRepository: PhoneRepository.live))
    }

    // iOS delivers the original APNs content if synchronous processing exceeds its deadline.
    static func render(
        _ content: UNNotificationContent,
        loadRepository: () throws -> PhoneRepository
    ) -> UNNotificationContent {
        guard let envelope = content.userInfo[AgentNotificationPreview.payloadKey] as? String,
              let pairing = try? loadRepository().notificationPairing(),
              let preview = try? AgentNotificationPreview.open(envelope, pairingToken: pairing.token),
              let updated = content.mutableCopy() as? UNMutableNotificationContent else {
            return content
        }
        updated.title = preview.notificationTitle
        if let status = preview.status {
            updated.body = status
        }
        return updated
    }
}
