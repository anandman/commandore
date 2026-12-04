import SwiftUI
import FleetBridgeCore

struct PhoneSessionRow: View {
    @ObservedObject var store: PhoneStore
    let row: PublishedAgentRow
    var compact = false
    var showStatus = true
    var at = Date()

    var body: some View {
        AgentSessionRow(row: row, compact: compact, showStatus: showStatus,
                        offline: store.snapshot.state == .offline, at: at,
                        performingAction: store.performingAction,
                        open: { store.open(row) },
                        review: action(.reviewDone), mark: action(.markBlocked), clear: action(.clearManualBlocked),
                        backgroundTasks: { store.showBackgroundTasks(row) },
                        details: { store.showSessionDetails(row) })
    }

    private func action(_ action: AgentControlAction) -> (() -> Void)? {
        guard let command = command(action) else { return nil }
        return { Task { await store.perform(command) } }
    }

    private func command(_ action: AgentControlAction) -> AgentControlCommand? {
        guard let publisher = store.snapshot.feed?.publisherID, let widget = store.selectedWidget,
              let controls = row.controls, controls.allowed.contains(action) else { return nil }
        return AgentControlCommand(publisherID: publisher, widgetID: widget.id, rowID: row.id, action: action, revision: controls.revision)
    }
}
