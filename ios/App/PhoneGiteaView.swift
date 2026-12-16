import FleetBridgeCore
import SwiftUI

struct PhoneGiteaView: View {
    @ObservedObject var store: PhoneStore

    var body: some View {
        let snapshot = store.visibleGiteaSnapshot
        let issues = snapshot.feed?.matching(store.giteaStatuses) ?? []
        List {
            Section {
                if let notice = snapshot.notice {
                    Label(notice, systemImage: "info.circle").foregroundStyle(.secondary)
                }
                if issues.isEmpty && snapshot.notice == nil {
                    Text("No matching issues").foregroundStyle(.secondary)
                }
                ForEach(issues) { issue in
                    Button { store.openGiteaIssue(issue.url) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(issue.title).font(.headline).foregroundStyle(.primary)
                            Text("\(issue.project) · #\(issue.number) · \(issue.status.rawValue)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Link("Open in Browser", destination: issue.url)
                    }
                }
            } header: {
                HStack {
                    Text("\(issues.count) issues")
                    Spacer()
                    Menu {
                        ForEach(GiteaIssueStatus.allCases, id: \.self) { status in
                            Toggle(status.rawValue, isOn: Binding(get: { store.giteaStatuses.contains(status) },
                                set: { selected in
                                    if selected { store.giteaStatuses.insert(status) }
                                    else { store.giteaStatuses.remove(status) }
                                }))
                        }
                    } label: {
                        Label("Statuses", systemImage: "line.3.horizontal.decrease")
                    }
                }
            }
        }
        .refreshable { await store.refreshGitea(manual: true) }
    }
}
