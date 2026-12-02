import UIKit
import UserNotifications

@MainActor final class PhoneNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var notifications: PhoneNotifications?
    private var refresh: (() -> Void)?
    private var openedBeforeConnecting = false
    private var deviceTokenBeforeConnecting: Data?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func connect(_ notifications: PhoneNotifications?, refresh: @escaping () -> Void) {
        self.notifications = notifications
        self.refresh = refresh
        if let deviceToken = deviceTokenBeforeConnecting {
            notifications?.receivedDeviceToken(deviceToken)
            deviceTokenBeforeConnecting = nil
        }
        if openedBeforeConnecting {
            openedBeforeConnecting = false
            refresh()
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
        if let refresh { refresh() }
        else { openedBeforeConnecting = true }
    }
}
