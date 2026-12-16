import SwiftUI

struct UsageQuotaRows: View {
    let windows: [PhoneUsageFeed.Window]
    let at: Date
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 12) {
            ForEach(windows.indices, id: \.self) { index in
                let window = windows[index]
                VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                    HStack(spacing: 6) {
                        Text(window.label).fontWeight(.medium).lineLimit(compact ? 1 : 2)
                        Spacer(minLength: 2)
                        if let remaining = window.remaining, (0...100).contains(remaining) {
                            Text("\(remaining.formatted(.number.precision(.fractionLength(0))))% left")
                                .monospacedDigit().fixedSize()
                        }
                    }
                    .font(compact ? .caption2 : .subheadline)
                    if let remaining = window.remaining, (0...100).contains(remaining) {
                        ProgressView(value: remaining / 100)
                            .tint(remaining <= 10 ? PhonePalette.blocked : remaining <= 25 ? PhonePalette.attention : PhonePalette.purple)
                            .accessibilityHidden(true)
                    }
                    if !compact, let minutes = window.windowMinutes, !["session", "weekly"].contains(window.kind) {
                        let cadence = Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
                        Text("\(cadence) window").foregroundStyle(PhonePalette.secondary)
                    }
                    if let reset = window.reset {
                        if reset > at {
                            Text("Resets in \(reset, style: .relative)")
                                .accessibilityLabel("Resets \(reset.formatted(date: .abbreviated, time: .shortened))")
                        } else {
                            Text("Reset time passed")
                        }
                    }
                }
                .font(.caption2)
                .foregroundStyle(.primary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}


extension PhoneUsageSnapshot {
    static func example(at now: Date = .now) -> Self {
        let windows = [PhoneUsageFeed.Window(kind: "session", label: "5-hour", remaining: 74,
                                            resetsAt: now.addingTimeInterval(1680).timeIntervalSince1970),
                       .init(kind: "weekly", label: "Weekly", remaining: 49,
                             resetsAt: now.addingTimeInterval(132000).timeIntervalSince1970),
                       .init(kind: "claude-weekly-scoped-opus", label: "Opus only", remaining: 83,
                             resetsAt: now.addingTimeInterval(132000).timeIntervalSince1970)]
        let source = PhoneUsageFeed.Source(id: "example", name: "Studio", unavailable: false, providers: [
            .init(provider: "claude", name: "Claude", observedAt: now.timeIntervalSince1970, windows: windows, unavailable: false),
            .init(provider: "codex", name: "Codex", observedAt: now.timeIntervalSince1970,
                  windows: Array(windows.prefix(2)), unavailable: false)
        ])
        let feed = PhoneUsageFeed(publisherID: UUID(), sources: [source])
        return Self(generation: nil, feed: feed, state: .current)
    }
}
