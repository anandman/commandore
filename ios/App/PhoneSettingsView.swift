import SwiftUI
import UIKit
import FleetBridgeCore

struct PhoneSettingsView:View {
    @ObservedObject var store:PhoneStore
    @State private var confirmUnpair=false
    var body:some View {
        PhoneModal(title:"Settings") {
            VStack(spacing:15) {
                PhoneSettingsSection(title:"Connection") {
                    VStack(alignment:.leading,spacing:12) {
                        Label(store.snapshot.feed?.publisherName ?? "Your publishing Mac",systemImage:"desktopcomputer").font(.headline.weight(.semibold))
                        Text(connectionLabel).font(.subheadline).foregroundStyle(PhonePalette.secondary)
                        if let date=store.selectedWidget?.agents?.asOf {Text("As of \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption)}
                        if let widgets=store.snapshot.feed?.widgets,widgets.count>1 {
                            Picker("Agent list",selection:$store.selectedWidgetID) {ForEach(widgets){Text($0.name).tag(Optional($0.id))}}
                        }
                        if store.snapshot.paired {
                            Button("Unpair this device",role:.destructive) {confirmUnpair=true}
                                .frame(minHeight:44).tint(PhonePalette.attention)
                        } else {
                            Text("Show the FleetBridge pairing code in Wokintosh Settings → iPhone & iPad on your Mac.")
                            Button("Scan pairing code",systemImage:"qrcode.viewfinder") {store.settingsSheet = .scan}.buttonStyle(.borderedProminent)
                            Button("Paste pairing code") {store.settingsSheet = .paste}.buttonStyle(.bordered)
                        }
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                }
                if store.selectedWidget?.agents != nil {
                    PhoneSettingsSection(title: "Display") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Keep Done in main list", selection: retention) {
                                ForEach(PhoneDoneRetention.allCases) { Text($0.title).tag($0) }
                            }
                            Text("Older unread completions stay in Earlier Done. This setting applies to the selected list and its Home Screen widgets on this device.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(16)
                    }
                }
                if store.snapshot.paired,let notifications=store.notifications {
                    PhoneNotificationSettings(notifications:notifications)
                }
                PhoneSettingsSection(title:"Home Screen") {
                    VStack(alignment:.leading,spacing:12) {
                        if #available(iOS 26.0, *), store.snapshot.paired, let refresh = PhoneWidgetRefresh.live() {
                            PhoneWidgetRefreshSetting(refresh: refresh)
                        }
                        Text("Hold an empty part of your Home Screen, choose Edit → Add Widget, then search for Commandore.").font(.body)
                        Text("Add Agents, Now Playing, or System. Hold the new widget and choose Edit Widget to pick an Agent list or a machine.").font(.body)
                        Text("Choose what to publish under iPhone & iPad on your publishing Mac, then refresh Commandore to update the machine list.").font(.caption).foregroundStyle(PhonePalette.secondary)
                        Text("Keep your publishing Mac and Tailscale running. iOS decides when widgets refresh; check their As of time.").font(.caption).foregroundStyle(PhonePalette.secondary)
                    }.padding(16)
                }
                Text("Commandore Alpha").font(.caption).foregroundStyle(PhonePalette.secondary)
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
    private var retention: Binding<PhoneDoneRetention> {
        Binding(get: { store.displayPreferences.retention }, set: { value in
            var preferences = store.displayPreferences
            preferences.retention = value
            store.setDisplayPreferences(preferences)
        })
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
        PhoneSettingsSection(title: "Notifications") {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Toggle("Needs You", isOn: setting(.needsYou, enabled: notifications.preferences.needsYou))
                        .frame(minHeight: 44)
                    Toggle("Done", isOn: setting(.done, enabled: notifications.preferences.done))
                        .frame(minHeight: 44)
                }
                .font(.body)
                .tint(PhonePalette.purple)
                .disabled(notifications.environment == nil || notifications.requestingPermission || notifications.removingBeforeUnpair)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(PhonePalette.secondary)
                switch notifications.status {
                case .systemPermissionRequired:
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open Device Settings") { openURL(settingsURL) }
                            .buttonStyle(.bordered)
                    }
                case .registrationFailed, .syncPending, .removalPending, .deliveryUnavailable:
                    Button("Retry") { Task { await notifications.retry() } }
                        .buttonStyle(.bordered)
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

@available(iOS 26.0, *)
private struct PhoneWidgetRefreshSetting: View {
    let refresh: PhoneWidgetRefresh
    @State private var enabled = false
    @State private var status: PhoneWidgetRefresh.Status = .off

    var body: some View {
        Toggle("Automatic widget refresh", isOn: $enabled)
            .tint(PhonePalette.purple)
            .onChange(of: enabled) { _, value in
                guard value != refresh.enabled else { return }
                do { try refresh.setEnabled(value) }
                catch { status = .awaitingPublisher; return }
                Task { status = await refresh.updateFromWidgetKit() }
            }
            .task {
                enabled = refresh.enabled
                status = await refresh.updateFromWidgetKit()
            }
        Text(detail).font(.caption).foregroundStyle(PhonePalette.secondary)
    }

    private var detail: LocalizedStringKey {
        switch status {
        case .off, .ready: return "Refresh Agents, Now Playing, and System when shared readings change. Widget data travels over your tailnet."
        case .waitingForWidgets: return "Waiting for WidgetKit to register a Commandore Home Screen widget."
        case .awaitingPublisher: return "Waiting for widget refresh registration with FleetBridge."
        }
    }
}
