import SwiftUI
import UIKit
import FleetBridgeCore

struct PhoneSettingsView:View {
    @ObservedObject var store:PhoneStore
    @State private var confirmUnpair=false
    var body:some View {
        PhoneModal(title:"Settings") {
            VStack(spacing:15) {
                PhoneRetroWindow(title:"Connection") {
                    VStack(alignment:.leading,spacing:12) {
                        Label(store.snapshot.feed?.publisherName ?? "Your publishing Mac",systemImage:"desktopcomputer").font(PhonePalette.font(18,bold:true))
                        Text(connectionLabel).font(PhonePalette.font(15)).foregroundStyle(PhonePalette.secondary)
                        if let date=store.selectedWidget?.agents?.asOf {Text("As of \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption)}
                        if let widgets=store.snapshot.feed?.widgets,widgets.count>1 {
                            Picker("Agent list",selection:$store.selectedWidgetID) {ForEach(widgets){Text($0.name).tag(Optional($0.id))}}.tint(.black)
                        }
                        if store.snapshot.paired {
                            Button("Unpair this device",role:.destructive) {confirmUnpair=true}
                                .frame(minHeight:44).tint(PhonePalette.attention)
                        } else {
                            Text("Show the FleetBridge pairing code in Wokintosh Settings → iPhone & iPad on your Mac.")
                            Button("Scan pairing code",systemImage:"qrcode.viewfinder") {store.settingsSheet = .scan}.buttonStyle(PhoneRetroButtonStyle(prominent:true))
                            Button("Paste pairing code") {store.settingsSheet = .paste}.buttonStyle(PhoneRetroButtonStyle())
                        }
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                }
                if store.snapshot.paired,let notifications=store.notifications {
                    PhoneNotificationSettings(notifications:notifications)
                }
                PhoneRetroWindow(title:"Home Screen") {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Hold an empty part of your Home Screen, choose Edit → Add Widget, then search for Commandore.").font(PhonePalette.font(16))
                        Text("Choose Agents and a size. Hold the new widget, choose Edit Widget, and select your published Agent list.").font(PhonePalette.font(16))
                        Text("Keep your publishing Mac and Tailscale running. iOS decides when widgets refresh; check their As of time.").font(PhonePalette.font(14,relativeTo:.caption)).foregroundStyle(PhonePalette.secondary)
                    }.padding(16)
                }
                Text("Commandore Alpha").font(PhonePalette.font(14,relativeTo:.caption)).foregroundStyle(PhonePalette.secondary)
            }
        }
        .sheet(item:$store.settingsSheet,onDismiss:store.settingsSheetDismissed) {sheet in
            switch sheet {
            case .scan:PhoneScanSheet {store.settingsSheet=nil;store.pair($0)}
            case .paste:PhonePasteSheet {store.pair($0)}
            }
        }
        .confirmationDialog("Unpair this device and clear its saved widget data?",isPresented:$confirmUnpair,titleVisibility:.visible) {Button("Unpair",role:.destructive) {store.unpair()}}
        .alert("Commandore",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})) {Button("OK") {store.message=nil}} message:{Text(store.message ?? "")}
    }
    private var connectionLabel:String {
        if !store.snapshot.paired {return "Not paired"}
        if store.snapshot.state == .offline {return "Offline · saved snapshot"}
        if store.selectedWidget?.agents?.offlineSourceCount ?? 0 > 0 {return "A source is offline · last known state"}
        return "Connected over your private Tailscale network"
    }
}


private struct PhoneNotificationSettings: View {
    @ObservedObject var notifications: PhoneNotifications
    @Environment(\.openURL) private var openURL

    var body: some View {
        PhoneRetroWindow(title: "Notifications") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Toggle("Needs You", isOn: setting(.needsYou, enabled: notifications.preferences.needsYou))
                        .frame(minHeight: 44)
                    Toggle("Done", isOn: setting(.done, enabled: notifications.preferences.done))
                        .frame(minHeight: 44)
                }
                .font(PhonePalette.font(16))
                .tint(PhonePalette.purple)
                .disabled(notifications.environment == nil || notifications.requestingPermission || notifications.removingBeforeUnpair)
                Text(statusText)
                    .font(PhonePalette.font(14, relativeTo: .caption))
                    .foregroundStyle(PhonePalette.secondary)
                switch notifications.status {
                case .systemPermissionRequired:
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Device Settings") { openURL(settingsURL) }
                            .buttonStyle(PhoneRetroButtonStyle())
                    }
                case .registrationFailed, .syncPending, .removalPending, .deliveryUnavailable:
                    Button("Retry") { Task { await notifications.retry() } }
                        .buttonStyle(PhoneRetroButtonStyle())
                        .disabled(notifications.removingBeforeUnpair)
                default: EmptyView()
                }
            }
            .padding(16)
        }
    }

    private func setting(_ kind: PhoneNotifications.Kind, enabled: Bool) -> Binding<Bool> {
        Binding(get: { enabled }, set: { value in Task { await notifications.set(kind, enabled: value) } })
    }

    private var statusText: String {
        switch notifications.status {
        case .off, .ready: return "Alerts follow the selected Agent list. When available, previews show the agent name and a short verified status."
        case .needsAgentList: return "Choose a published Agent list to receive alerts."
        case .systemPermissionRequired: return "Allow notifications for Commandore in your device’s Settings."
        case .registrationFailed: return "This device couldn’t register for notifications."
        case .buildUnavailable: return "Notifications require a Commandore build signed for push."
        case .saving: return "Updating notifications…"
        case .deliveryUnavailable: return "Your publishing Mac hasn’t configured notification delivery."
        case .syncPending: return "Couldn’t update alerts. Reconnect to your publishing Mac to retry."
        case .removalPending: return "Couldn’t stop alerts yet. Reconnect to your publishing Mac to retry."
        case .storageFailed: return "Couldn’t access this device’s saved notification settings."
        }
    }
}
