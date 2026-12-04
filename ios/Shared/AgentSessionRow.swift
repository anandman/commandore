import SwiftUI
import FleetBridgeCore

struct AgentSessionRow: View {
    let row: PublishedAgentRow
    let compact: Bool
    let showStatus: Bool
    let offline: Bool
    let at: Date
    let performingAction: Bool
    let open: () -> Void
    let review: (() -> Void)?
    let mark: (() -> Void)?
    let clear: (() -> Void)?
    let backgroundTasks: () -> Void
    let details: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 0) {
                    PhoneAgentRowView(row: row, compact: compact, inWidget: false, offline: offline, at: at)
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
                .padding(.leading, 12)
                .padding(.trailing, review == nil && (showStatus || !compact) ? 2 : 12)
                .padding(.vertical, compact ? 4 : 8)
                .frame(minHeight: rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhoneSessionButtonStyle())
            if let review {
                Button(action: review) {
                    Image(systemName: "checkmark.circle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PhonePalette.purple)
                        .frame(width: 24, height: 24)
                        .background(PhonePalette.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        .frame(width: 44, height: rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                .accessibilityLabel("Review Done: \(row.session.title)")
                .disabled(performingAction)
            }
        }
        .contextMenu {
            Button("Background Tasks…", systemImage: "list.bullet") { backgroundTasks() }
            if let mark {
                Button("Mark Blocked", systemImage: "octagon") { mark() }
                    .disabled(performingAction)
            }
            if let clear {
                Button("Clear Manual Blocked", systemImage: "minus.circle") { clear() }
                    .disabled(performingAction)
            }
            Button("Session details", systemImage: "info.circle") { details() }
        }
        .accessibilityActions {
            Button("Background Tasks") { backgroundTasks() }
            if let mark { Button("Mark Blocked") { mark() } }
            if let clear { Button("Clear Manual Blocked") { clear() } }
        }
    }

    private var rowHeight: CGFloat {
        #if os(macOS)
        compact ? 30 : 54
        #else
        compact ? 44 : 58
        #endif
    }
}
