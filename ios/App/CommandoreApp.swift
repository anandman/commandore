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
                .task {
                    notificationDelegate.connect(store.notifications, openAlert: store.handleNotification)
                    store.notifications?.activate()
                    await store.refresh()
                    if #available(iOS 26.0, *) { _ = await PhoneWidgetRefresh.live()?.updateFromWidgetKit() }
                }
                .onChange(of:scenePhase) {_,phase in
                    if phase == .active {
                        store.notifications?.activate()
                        Task {
                            await store.refresh()
                            if #available(iOS 26.0, *) { _ = await PhoneWidgetRefresh.live()?.updateFromWidgetKit() }
                        }
                    }
                }
        }
    }
}
