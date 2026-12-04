import SwiftUI
import FleetBridgeCore

struct AgentListSections<Row: View>: View {
    let sections: [PhoneAgentSection]
    @ViewBuilder let row: (PublishedAgentRow, Bool) -> Row

    var body: some View {
        ForEach(sections) { section in
            Section {
                ForEach(section.rows) { session in
                    VStack(spacing: 0) {
                        row(session, section.status == nil)
                        Divider().padding(.horizontal, 16)
                    }
                    .id(SessionAppearance(id: session.id, status: PhoneAgentStatus(session),
                                          canReview: session.controls?.allowed.contains(.reviewDone) == true))
                }
            } header: {
                if let title = section.title {
                    HStack {
                        Text("\(title) \(section.rows.count)")
                            .foregroundStyle(section.status?.color ?? .primary)
                        Spacer(minLength: 8)
                        if let status = section.status {
                            PhoneStatusIcon(status: status).accessibilityHidden(true).frame(width: 44)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.leading, 16).padding(.trailing, 6)
                    .padding(.top, 12).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }
}

private struct SessionAppearance: Hashable {
    let id: String
    let status: PhoneAgentStatus
    let canReview: Bool
}
