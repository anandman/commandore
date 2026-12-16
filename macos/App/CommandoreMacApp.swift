import AppKit
import FleetBridgeCore
import SwiftUI
import SystemConfiguration

@main struct CommandoreMacApp: App {
    @NSApplicationDelegateAdaptor(CommandoreDesktopDelegate.self) private var appDelegate
    @StateObject private var store: DesktopFleetStore
    @AppStorage("showMenuBarShortcut") private var showMenuBarShortcut = false

    init() {
        let preview = CommandLine.arguments.contains("--preview")
        let notifications = preview ? nil : DesktopAgentNotifications.live()
        _store = StateObject(wrappedValue: DesktopFleetStore(
            preview: preview,
            notifications: notifications,
            widgetExchange: preview ? nil : .live()
        ))
    }

    var body: some Scene {
        Window("Commandore", id: "fleet") {
            DesktopFleetView(store: store)
                .frame(minWidth: 400, minHeight: 350)
                .onAppear { store.startMonitoring() }
                .onOpenURL { url in Task { await store.handleLink(url) } }
        }
        .defaultSize(width: 620, height: 600)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Refresh Agents") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
            }
        }

        Settings {
            TabView {
                DesktopFleetSettings(store: store)
                    .tabItem { Label("Fleet", systemImage: "network") }
                DesktopMachinesSettings(store: store)
                    .tabItem { Label("Machines", systemImage: "desktopcomputer") }
                DesktopSettingsView(store: store)
                    .tabItem { Label("Agents", systemImage: "list.bullet") }
                if let notifications = store.notifications {
                    DesktopNotificationSettings(notifications: notifications)
                        .tabItem { Label("Notifications", systemImage: "bell") }
                }
            }
            .frame(width: 540, height: 500)
            .tint(PhonePalette.purple)
        }

        MenuBarExtra("Commandore", systemImage: "waveform.path.ecg", isInserted: $showMenuBarShortcut) {
            DesktopMenu()
        }
    }
}

private final class CommandoreDesktopDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct DesktopNotificationSettings: View {
    @ObservedObject var notifications: DesktopAgentNotifications

    var body: some View {
        Form {
            Section("Agent alerts") {
                Toggle("Needs You", isOn: preference(.needsYou))
                Toggle("Done", isOn: preference(.done))
                Text("Commandore shows alerts from the selected list while the app is running, even with its window closed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(notifications.requestingPermission)
            if notifications.permissionRequired {
                Text("Allow Commandore alerts in System Settings → Notifications.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = notifications.errorMessage {
                Text(error).font(.caption).foregroundStyle(PhonePalette.attention)
            }
        }
        .formStyle(.grouped)
        .task { await notifications.refreshPermission() }
    }

    private func preference(_ kind: AgentAlertKind) -> Binding<Bool> {
        Binding(
            get: { kind == .needsYou ? notifications.preferences.needsYou : notifications.preferences.done },
            set: { value in Task { await notifications.set(kind, enabled: value) } }
        )
    }
}

private struct DesktopMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open Commandore") { openWindow(id: "fleet") }
        SettingsLink()
    }
}

private struct DesktopSettingsView: View {
    private static let localName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "This Mac"
    @ObservedObject var store: DesktopFleetStore
    @AppStorage("openSessionsIn") private var preference = DesktopOpenPreference.native
    @AppStorage("rexClientLabel") private var clientLabel = ""
    @AppStorage("showMenuBarShortcut") private var showMenuBarShortcut = false

    var body: some View {
        Form {
            Section("Session routing") {
                Picker("Open sessions in", selection: $preference) {
                    Text("Native app").tag(DesktopOpenPreference.native)
                    Text("Rex when available").tag(DesktopOpenPreference.rex)
                }
                if preference == .rex {
                    TextField("Rex client label", text: $clientLabel,
                              prompt: Text(Self.localName))
                    Text("Enable Remote Control in Rex on this Mac. For a published fleet, connect Rex to the session’s machine first. When the pane is unavailable, Commandore opens the provider app.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Agent view") {
                Toggle("Show Commandore in the menu bar", isOn: $showMenuBarShortcut)
                Picker("Keep Done in main list", selection: Binding(
                    get: { store.preferences.retention },
                    set: { store.setPreference(\.retention, to: $0) }
                )) {
                    ForEach(PhoneDoneRetention.allCases) { Text($0.title).tag($0) }
                }
                .disabled(store.selectedView == nil)
            }
        }
        .formStyle(.grouped)
    }
}
