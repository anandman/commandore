import FleetBridgeCore
import FleetBridgeMacTransport
import SwiftUI

struct DesktopMachinesSettings: View {
    @ObservedObject var store: DesktopFleetStore
    @State private var name = ""
    @State private var destination = ""
    @State private var collectorPath = "~/.local/bin/wokintosh-agent"
    @State private var editingID: UUID?
    @State private var working = false
    @State private var progress: String?
    @State private var message: String?
    @State private var removing: RemoteHost?

    var body: some View {
        Form {
            if store.source == .published {
                Section("Machines") {
                    Text("Manage collectors on the Mac that publishes this fleet.")
                    Button("Switch to This Mac") { store.selectSource(.local) }
                        .disabled(!store.canSwitchFleet)
                }
            } else if let configuration = store.localConfiguration {
                Section("Machines") {
                    machineStatus("This Mac", feed: store.snapshot?.state.feeds["local"])
                    ForEach(configuration.machines) { host in
                        machineRow(host, configuration: configuration)
                    }
                }
                Section(editingID == nil ? "Add a machine" : "Edit a machine") {
                    TextField("Name", text: $name, prompt: Text("Optional"))
                    TextField("SSH destination", text: $destination, prompt: Text("SSH alias or user@host"))
                    TextField("Collector path", text: $collectorPath)
                    HStack {
                        Button(editingID == nil ? "Connect Existing" : "Verify and Save") {
                            connect(configuration, install: false)
                        }
                        Button("Install & Connect") { connect(configuration, install: true) }
                        if editingID != nil { Button("Cancel", action: clearForm) }
                    }
                    .disabled(destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("Use an SSH destination you’ve already connected to and trusted in Terminal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .disabled(working || store.preview)
            } else {
                Section("Machines") {
                    Label(store.offline ? "FleetBridge is unavailable" : "Connecting to FleetBridge…", systemImage: "desktopcomputer")
                    if store.offline { Button("Retry") { Task { await store.refresh() } } }
                }
            }
            if let progress {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.caption)
                }
            }
            if let message { Text(message).font(.caption).textSelection(.enabled) }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove this machine from the fleet?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { host in
            Button("Remove \(host.name)", role: .destructive) {
                guard let configuration = store.localConfiguration else { return }
                save(configuration) { $0.machines.removeAll { $0.id == host.id } }
            }
        }
    }

    private func machineRow(_ host: RemoteHost, configuration: FleetBridgeConfiguration) -> some View {
        HStack {
            machineStatus(host.name, feed: store.snapshot?.state.feeds[host.id.uuidString], enabled: host.enabled)
            Spacer()
            Menu {
                Button("Edit…") {
                    name = host.name
                    destination = host.destination
                    collectorPath = host.collectorPath
                    editingID = host.id
                }
                Button(host.enabled ? "Disable" : "Enable") {
                    save(configuration) {
                        if let index = $0.machines.firstIndex(where: { $0.id == host.id }) {
                            $0.machines[index].enabled.toggle()
                        }
                    }
                }
                Button("Update Collector…") {
                    run("Updating collector on \(host.name)…") {
                        try await installCollector(on: host)
                    }
                }
                Divider()
                Button("Remove…", role: .destructive) { removing = host }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Actions for \(host.name)")
            }
            .fixedSize().disabled(working || store.preview)
        }
    }

    private func machineStatus(_ name: String, feed: FeedStatus?, enabled: Bool = true) -> some View {
        VStack(alignment: .leading) {
            Text(name)
            if !enabled {
                Text("Disabled").font(.caption).foregroundStyle(.secondary)
            } else if let error = feed?.error {
                Text(error).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            } else if let version = feed?.snapshot?.collector?.version {
                Text("Collector \(version)").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Waiting for collector").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func connect(_ configuration: FleetBridgeConfiguration, install: Bool) {
        let target = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = collectorPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let command = RemoteCommand.arguments(destination: target, collectorPath: path) else {
            message = "Use an SSH alias or user@host and an absolute or ~/ collector path."
            return
        }
        if configuration.machines.contains(where: { $0.id != editingID && $0.destination == target && $0.collectorPath == path }) {
            message = "This collector is already in the fleet."
            return
        }
        var host = configuration.machines.first { $0.id == editingID }
            ?? RemoteHost(name: target, destination: target, collectorPath: path)
        host.name = title.isEmpty ? target : title
        host.destination = target
        host.collectorPath = path
        let verifiedHost = host
        run(install ? "Installing collector…" : "Checking collector over SSH…") {
            var details = "Connected to the collector on \(verifiedHost.name)."
            if install {
                details = try await installCollector(on: verifiedHost)
            } else {
                _ = try await Task.detached(priority: .utility) {
                    try Snapshot.decode(CommandRunner.run("/usr/bin/ssh", arguments: command, timeout: 15))
                }.value
            }
            var next = configuration
            if let index = next.machines.firstIndex(where: { $0.id == verifiedHost.id }) {
                next.machines[index] = verifiedHost
            } else {
                next.machines.append(verifiedHost)
            }
            try await store.configureMachines(next)
            clearForm()
            return details
        }
    }

    private func installCollector(on host: RemoteHost) async throws -> String {
        let collector = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/FleetBridge/wokintosh_agent.py")
        let result = try await Task.detached(priority: .utility) {
            try RemoteInstall.run(destination: host.destination, collectorPath: host.collectorPath,
                                  localCollectorPath: collector.path) { detail in
                Task { @MainActor in if working { progress = detail } }
            }
        }.value
        return ["Collector installed and verified on \(host.name).", result.cleanupWarning]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func save(_ configuration: FleetBridgeConfiguration, edit: (inout FleetBridgeConfiguration) -> Void) {
        var next = configuration
        edit(&next)
        let modified = next
        run("Saving machines…") {
            try await store.configureMachines(modified)
            return "Machine settings saved."
        }
    }

    private func run(_ label: String, operation: @escaping @MainActor () async throws -> String) {
        guard !working, !store.preview else { return }
        working = true
        message = nil
        progress = label
        Task {
            defer { working = false; progress = nil }
            do { message = try await store.withMachineEdit(operation) }
            catch { message = error.localizedDescription }
        }
    }

    private func clearForm() {
        name = ""
        destination = ""
        collectorPath = "~/.local/bin/wokintosh-agent"
        editingID = nil
    }
}
