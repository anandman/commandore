import SwiftUI
import FleetBridgeCore

struct AgentListSections<Row: View>: View {
    let sections: [PhoneAgentSection]
    @ViewBuilder let row: (PublishedAgentRow, Bool) -> Row

    var body: some View {
        ForEach(sections) { section in
            Section {
                ForEach(section.rows) { session in
                    let first = section.rows.first?.id == session.id
                    let last = section.rows.last?.id == session.id
                    VStack(spacing: 0) {
                        let showStatus = section.status == nil || PhoneAgentStatus(session) != section.status
                        row(session, showStatus)
                        if !last {
                            Rectangle().fill(PhonePalette.rule).frame(height: 1)
                                .padding(.horizontal, 12)
                                .accessibilityHidden(true)
                        }
                    }
                    .background(PhonePalette.paper, in: UnevenRoundedRectangle(
                        topLeadingRadius: first && section.status == nil ? 9 : 0,
                        bottomLeadingRadius: last ? 9 : 0,
                        bottomTrailingRadius: last ? 9 : 0,
                        topTrailingRadius: first && section.status == nil ? 9 : 0
                    ))
                    .padding(.bottom, last ? groupSpacing : 0)
                    .id(SessionAppearance(id: session.id, status: PhoneAgentStatus(session),
                                          canReview: session.controls?.allowed.contains(.reviewDone) == true))
                }
            } header: {
                if let status = section.status, let title = section.title {
                    sectionHeader(title, status: status, count: section.rows.count)
                }
            }
        }
    }

    private func sectionHeader(_ title: String, status: PhoneAgentStatus, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
                .accessibilityLabel("\(title), \(count)")
            Text(count.formatted()).font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(status.color)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            PhoneStatusIcon(status: status)
                .font(.subheadline.weight(.medium))
                .frame(width: 44)
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 2)
        .padding(.vertical, headerInset)
        .background {
            PhonePalette.paper.overlay(status.color.opacity(0.08))
        }
        .overlay(alignment: .leading) {
            Capsule().fill(status.color).frame(width: 3).padding(.vertical, 7)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(PhonePalette.rule).frame(height: 1).accessibilityHidden(true)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9))
        .accessibilityAddTraits(.isHeader)
    }

    private let groupSpacing: CGFloat = 8
    #if os(macOS)
    private let headerInset: CGFloat = 5
    #else
    private let headerInset: CGFloat = 6
    #endif
}

private struct SessionAppearance: Hashable {
    let id: String
    let status: PhoneAgentStatus
    let canReview: Bool
}
