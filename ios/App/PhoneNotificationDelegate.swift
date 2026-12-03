import FleetBridgeCore
import UIKit
import UserNotifications

@MainActor final class PhoneNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var notifications: PhoneNotifications?
    private var openAlert: ((String?) -> Void)?
    private var openedBeforeConnecting = false
    private var sealedAlertBeforeConnecting: String?
    private var deviceTokenBeforeConnecting: Data?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func connect(_ notifications: PhoneNotifications?, openAlert: @escaping (String?) -> Void) {
        self.notifications = notifications
        self.openAlert = openAlert
        if let deviceToken = deviceTokenBeforeConnecting {
            notifications?.receivedDeviceToken(deviceToken)
            deviceTokenBeforeConnecting = nil
        }
        if openedBeforeConnecting {
            openedBeforeConnecting = false
            openAlert(sealedAlertBeforeConnecting)
            sealedAlertBeforeConnecting = nil
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        if let notifications { notifications.receivedDeviceToken(deviceToken) }
        else { deviceTokenBeforeConnecting = deviceToken }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        deviceTokenBeforeConnecting = nil
        notifications?.failedToRegisterWithAPNs()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let sealed = response.notification.request.content.userInfo[AgentNotificationPreview.payloadKey] as? String
        if let openAlert { openAlert(sealed) }
        else {
            openedBeforeConnecting = true
            sealedAlertBeforeConnecting = sealed
        }
    }
}
