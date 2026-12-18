import SwiftUI
import FleetBridgeCore

struct PhoneModal<Content:View>:View {
    let title:String
    @ViewBuilder let content:()->Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                content().frame(maxWidth: 900).padding(16).frame(maxWidth: .infinity)
            }
            .background(PhonePalette.canvas.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct PhoneSettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 16).padding(.top, 14)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhonePalette.paper, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(PhonePalette.rule, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

struct PhonePasteSheet:View {
    let onCode:(String)->Void
    @State private var text=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        PhoneModal(title:"Pair with your Mac") {
            PhoneSettingsSection(title:"Pairing code") {
                VStack(alignment:.leading,spacing:14) {
                    Text("Paste the private FleetBridge pairing code shown in Wokintosh on your Mac.").font(.body)
                    TextEditor(text:$text).font(.system(.caption,design:.monospaced)).frame(minHeight:180)
                        .scrollContentBackground(.hidden).padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("Private pairing code").privacySensitive()
                    Button {let code=text;text="";onCode(code);dismiss()} label: {Text("Pair").frame(maxWidth:.infinity)}
                        .buttonStyle(.borderedProminent).disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(16)
            }
        }.onDisappear {text=""}
    }
}
struct PhoneScanSheet:View {
    let onCode:(String)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            PhoneScannerView(onCode: onCode)
                .navigationTitle("Scan pairing code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
        }
    }
}
struct PhoneSessionDetail:View {
    @ObservedObject var store:PhoneStore
    let row:PublishedAgentRow
    var body:some View {
        PhoneModal(title:"Session") {
            PhoneSettingsSection(title:"Session details") {
                VStack(alignment:.leading,spacing:16) {
                    PhoneAgentRowView(row: row, compact: false, inWidget: false, offline: store.snapshot.state == .offline, at: Date())
                    Label(PhoneAgentStatus(row).title, systemImage: PhoneAgentStatus(row).symbol)
                        .foregroundStyle(PhoneAgentStatus(row).color)
                    Text(PhoneProviderMark.title(for: row.session.provider)).font(.subheadline.weight(.semibold)).foregroundStyle(PhonePalette.secondary)
                    if let date=row.sourceObservedAt {Text("As of \(date.formatted(date:.abbreviated,time:.shortened))").font(.caption).foregroundStyle(PhonePalette.secondary)}
                    if row.session.openURLs?.iOS?.url != nil || (store.openPreference == .rex && store.rexLinkAvailable) {
                        Button("Open session") {store.openSelectedSession()}.buttonStyle(.borderedProminent)
                        if let target=row.session.openURLs?.iOS,target.fallbackURL != nil {
                            Button(target.fallbackLabel ?? "Open backup link") {store.openSelectedSession(backup:true)}.buttonStyle(.bordered)
                        }
                        if let note=store.navigationMessage {Text(note).foregroundStyle(PhonePalette.attention)}
                        Text("Opening a session does not review its Done notice.").font(.caption).foregroundStyle(PhonePalette.secondary)
                    } else {
                        Text(row.session.unavailableMobileLinkMessage).foregroundStyle(PhonePalette.secondary)
                    }
                }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}
struct PhoneEarlierDoneView:View {
    @ObservedObject var store:PhoneStore
    let selection:PhoneWidgetRoute
    private var agents:PublishedAgents? {
        guard store.snapshot.feed?.publisherID==selection.publisherID else {return nil}
        return store.snapshot.feed?.widgets.first(where:{$0.id==selection.widgetID})?.agents
    }
    private func earlierPresentation(_ agents: PublishedAgents, preferences: PhoneAgentPreferences) -> PhoneAgentPresentation {
        PhoneAgentPresentation(agents, preferences: preferences.overriding(sort: nil, filter: .all), at: Date())
    }
    var body:some View {
        PhoneModal(title:"Earlier Done") {
            PhoneSettingsSection(title:"Unread completions") {
                VStack(alignment:.leading,spacing:0) {
                    if let agents {
                        let preferences = store.displayPreferences
                        let presentation = earlierPresentation(agents, preferences: preferences)
                        let rows = presentation.earlierRows
                        Text("Earlier Done stays unread until you review it.").font(.subheadline).padding(16)
                        if Set(rows.map(\.id)) == Set((agents.earlierRows ?? []).map(\.id)),
                           let bulk = store.controlCommand(.reviewEarlierDone) {
                            Button { Task { await store.perform(bulk) } } label: {
                                Label("Review shown Earlier Done", systemImage: "checkmark.circle")
                            }
                            .buttonStyle(.bordered).disabled(store.performingAction).padding(.horizontal, 16)
                        }
                        ForEach(rows) { row in
                            Divider().padding(.horizontal, 16)
                            PhoneSessionRow(store: store, row: row, compact: store.compactRows, showStatus: false)
                        }
                        if rows.isEmpty && presentation.earlierDoneCount == 0 {
                            Text("All caught up.").padding(16)
                        }
                        let hidden = max(0, presentation.earlierDoneCount - rows.count)
                        if hidden > 0 {
                            Text("\(hidden) more Earlier Done notices on your Mac").font(.caption).padding(16)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }
        .sheet(item:$store.selectedSession,onDismiss:store.sessionDetailsDismissed) {row in PhoneSessionSheet(store:store,row:row)}
        .alert("Commandore",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message=nil}})) {Button("OK") {store.message=nil}} message:{Text(store.message ?? "")}
    }
}
