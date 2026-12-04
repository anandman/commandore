import SwiftUI

@main struct CommandoreMacApp: App {
    @StateObject private var store = DesktopFleetStore(preview: CommandLine.arguments.contains("--preview"))
    @AppStorage("showMenuBarShortcut") private var showMenuBarShortcut = false

    var body: some Scene {
        Window("Commandore", id: "fleet") {
            DesktopFleetView(store: store)
                .frame(minWidth: 400, minHeight: 350)
                .task { await store.poll() }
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
            }
            .frame(width: 540, height: 500)
        }

        MenuBarExtra("Commandore", systemImage: "waveform.path.ecg", isInserted: $showMenuBarShortcut) {
            DesktopMenu()
        }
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
                .disabled(store.source == .published)
                if store.source == .published {
                    Text("Published fleets open sessions in their provider apps.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if preference == .rex {
                    TextField("Rex client label", text: $clientLabel,
                              prompt: Text(Host.current().localizedName ?? "This Mac"))
                    Text("Enable Remote Control in Rex on this Mac. When a pane is unavailable, Commandore opens the provider app.")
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
