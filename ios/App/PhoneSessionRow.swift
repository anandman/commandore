import SwiftUI
import FleetBridgeCore

struct PhoneSessionRow: View {
    @ObservedObject var store: PhoneStore
    let row: PublishedAgentRow
    var compact = false
    var showStatus = true
    var at = Date()

    var body: some View {
        let review = command(.reviewDone)
        let mark = command(.markBlocked)
        let clear = command(.clearManualBlocked)
        HStack(spacing: 0) {
            Button { store.open(row) } label: {
                HStack(spacing: 0) {
                    PhoneAgentRowView(row: row, compact: compact, inWidget: false, offline: store.snapshot.state == .offline, at: at)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if review == nil && (showStatus || !compact) {
                        VStack(spacing: 3) {
                            if showStatus { PhoneStatusIcon(status: PhoneAgentStatus(row)) }
                            if !compact {
                                Text(row.session.updatedAt, style: .relative)
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(minWidth: 44)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, review == nil && (showStatus || !compact) ? 6 : 16)
                .padding(.vertical, compact ? 6 : 9)
                .frame(minHeight: compact ? 34 : 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhoneSessionButtonStyle())
            if let review {
                Button { Task { await store.perform(review) } } label: {
                    Image(systemName: "checkmark.circle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PhonePalette.purple)
                        .padding(5)
                        .background(PhonePalette.purple.opacity(0.12), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel("Review Done: \(row.session.title)")
                .disabled(store.performingAction)
            }
        }
        .contextMenu {
            Button("Background Tasks…", systemImage: "list.bullet") { store.showBackgroundTasks(row) }
            if let mark {
                Button("Mark Blocked", systemImage: "octagon") { Task { await store.perform(mark) } }
                    .disabled(store.performingAction)
            }
            if let clear {
                Button("Clear Manual Blocked", systemImage: "minus.circle") { Task { await store.perform(clear) } }
                    .disabled(store.performingAction)
            }
            Button("Session details", systemImage: "info.circle") { store.showSessionDetails(row) }
        }
        .accessibilityActions {
            Button("Background Tasks") { store.showBackgroundTasks(row) }
            if let mark { Button("Mark Blocked") { Task { await store.perform(mark) } } }
            if let clear { Button("Clear Manual Blocked") { Task { await store.perform(clear) } } }
        }
    }

    private func command(_ action: AgentControlAction) -> AgentControlCommand? {
        guard let publisher = store.snapshot.feed?.publisherID, let widget = store.selectedWidget,
              let controls = row.controls, controls.allowed.contains(action) else { return nil }
        return AgentControlCommand(publisherID: publisher, widgetID: widget.id, rowID: row.id, action: action, revision: controls.revision)
    }
}
