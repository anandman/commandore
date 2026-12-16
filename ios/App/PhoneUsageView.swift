import SwiftUI

struct PhoneUsageView: View {
    let snapshot: PhoneUsageSnapshot
    let refresh: () async -> Void

    var body: some View {
        if let feed = snapshot.feed, !feed.sources.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { clock in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 285), spacing: 12, alignment: .topLeading)], alignment: .leading, spacing: 12) {
                        ForEach(feed.selections) { selection in
                            quotaCard(selection, at: clock.date)
                        }
                        ForEach(feed.sources.filter { $0.providers.isEmpty }) { source in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(source.name).font(.headline)
                                Text(source.unavailable ? "CodexBar is unavailable" : "CodexBar reports no quota windows")
                                    .font(.subheadline).foregroundStyle(PhonePalette.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(PhonePalette.paper, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 940)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { await refresh() }
            }
        } else {
            ContentUnavailableView {
                Label(title, systemImage: "gauge.with.dots.needle.33percent")
            } description: {
                Text(detail)
            } actions: {
                if snapshot.state != .unpaired {
                    Button("Refresh") { Task { await refresh() } }
                }
            }
        }
    }

    private var title: String {
        switch snapshot.state {
        case .unpaired: return "Connect to FleetBridge"
        case .awaiting: return "Waiting for Usage"
        case .updateRequired: return "FleetBridge Update Required"
        case .offline: return "Usage Unavailable"
        case .current: return "No Usage Shared"
        }
    }

    private var detail: String {
        switch snapshot.state {
        case .unpaired: return "Pair in Settings to see subscription usage."
        case .awaiting: return "Waiting for the publishing Mac."
        case .updateRequired: return "Update FleetBridge on your publishing Mac to see CodexBar quota."
        case .offline: return "The publishing Mac couldn’t be reached."
        case .current: return "Enable CodexBar usage on a FleetBridge collector to see its limits here."
        }
    }

    private func quotaCard(_ selection: PhoneUsageFeed.Selection, at now: Date) -> some View {
        let provider = selection.provider
        let unavailable = provider.unavailable || selection.source.unavailable || snapshot.state == .offline
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                PhoneProviderMark(provider: provider.provider).frame(width: 23, height: 23).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name).font(.headline)
                    Text(selection.source.name).font(.caption).foregroundStyle(PhonePalette.secondary)
                }
                Spacer()
            }
            if provider.windows.isEmpty {
                Text("CodexBar couldn’t read this provider’s quota.")
                    .font(.subheadline).foregroundStyle(PhonePalette.secondary)
            } else {
                UsageQuotaRows(windows: provider.windows, at: now)
            }
            if let observed = provider.observation {
                let stale = unavailable || provider.stale(at: now)
                Text("\(stale ? "Stale · " : "As of ")\(observed.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(stale ? PhonePalette.attention : PhonePalette.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhonePalette.paper, in: RoundedRectangle(cornerRadius: 12))
        .privacySensitive()
    }
}
