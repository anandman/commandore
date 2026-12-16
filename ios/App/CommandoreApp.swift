import SwiftUI
import UIKit
import WidgetKit
import FleetBridgeCore

@main struct CommandoreApp:App {
    @UIApplicationDelegateAdaptor(PhoneNotificationDelegate.self) private var notificationDelegate
    @StateObject private var store=PhoneStore()
    @Environment(\.scenePhase) private var scenePhase
    var body:some Scene {
        WindowGroup {
            PhoneRootView(store:store)
                .onOpenURL {store.handle($0)}
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }
                    notificationDelegate.connect(store.notifications, openAlert: store.handleNotification,
                                                 openDecision: store.handleDecisionNotification)
                    store.notifications?.activate()
                    Task {
                        async let tabRefresh: Void = store.refreshSelectedTab()
                        await store.refresh()
                        await tabRefresh
                        if #available(iOS 26.0, *) { await PhoneWidgetRefresh.live()?.updateFromWidgetKit() }
                    }
                }
        }
    }
}
