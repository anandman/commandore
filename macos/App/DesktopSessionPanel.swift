import SwiftUI
import FleetBridgeCore

struct DesktopSessionPanel: View {
    enum Kind { case details, unavailable, background }

    @ObservedObject var store: DesktopFleetStore
    let row: PublishedAgentRow
    let kind: Kind
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            let agents = store.agents(at: time.date)
            let latest = ((agents?.rows ?? []) + (agents?.earlierRows ?? [])).first { $0.id == row.id }
            VStack(alignment: .leading, spacing: 12) {
                Text(row.session.title).font(.title2.bold())
                Text(row.hostName + " · " + PhoneProviderMark.title(for: row.session.provider))
                    .foregroundStyle(.secondary)

                if kind == .background {
                    if let latest {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(latest.session.background?.tasks ?? []) { task in
                                    taskView(task, row: latest, at: time.date)
                                }
                                if latest.session.background?.tasks.isEmpty != false {
                                    Text("No tracked background tasks.").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxHeight: 270)
                    } else {
                        Text("This session is no longer available.")
                    }
                } else {
                    let session = latest?.session ?? row.session
                    LabeledContent("Status", value: PhoneAgentStatus(latest ?? row).title)
                    if !session.project.isEmpty { LabeledContent("Project", value: session.project) }
                    LabeledContent("Updated", value: session.updatedAt.formatted())
                    if kind == .unavailable {
                        Text("Commandore couldn’t open this session. Check your session routing in Settings.")
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 420)
        }
    }

    private func taskView(_ task: FleetBridgeCore.BackgroundTask, row: PublishedAgentRow, at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(task.label).font(.headline)
            Text(task.status.isActive && !task.isVerified(at: now) ? "Unverified" : task.status.label)
                .font(.caption).foregroundStyle(.secondary)
            if task.status.isActive {
                Picker("Treat as", selection: Binding(
                    get: { task.role ?? .automatic },
                    set: { role in
                        guard let command = store.backgroundCommand(role, task: task, row: row) else { return }
                        Task { await store.perform(command) }
                    }
                )) {
                    ForEach(BackgroundTaskRole.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(store.controlsBusy || store.backgroundCommand(.automatic, task: task, row: row) == nil)
            }
        }
    }
}
