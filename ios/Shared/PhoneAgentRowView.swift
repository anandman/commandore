import SwiftUI
import FleetBridgeCore

extension PhoneAgentStatus {
    var color: Color {
        switch self {
        case .needsYou: return PhonePalette.attention
        case .blocked: return PhonePalette.blocked
        case .working: return PhonePalette.working
        case .monitoring: return PhonePalette.monitoring
        case .done: return PhonePalette.purple
        case .idle, .unknown: return PhonePalette.secondary
        }
    }
}

struct PhoneStatusIcon: View {
    let status: PhoneAgentStatus

    var body: some View {
        ZStack {
            Image(systemName: status.symbol)
            if status == .blocked {
                Image(systemName: "minus").scaleEffect(0.5)
            }
        }
        .foregroundStyle(status.color)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.title)
    }
}

struct PhoneAgentRowView: View {
    let row: PublishedAgentRow
    let compact: Bool
    let inWidget: Bool
    let offline: Bool
    let at: Date

    var body: some View {
        HStack(spacing: inWidget ? 5 : 8) {
            PhoneProviderMark(provider: row.session.provider)
                .frame(width: iconSize, height: iconSize)
                .clipShape(RoundedRectangle(cornerRadius: inWidget ? 3 : 5))
            if compact {
                title.lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                metadata.lineLimit(1)
                indicators
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    title.lineLimit(2)
                    HStack(spacing: 5) {
                        metadata.lineLimit(1)
                        indicators
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .privacySensitive()
    }

    private var iconSize: CGFloat { inWidget ? 17 : (compact ? 20 : 29) }

    private var title: some View {
        Text(row.session.title).font((inWidget || compact ? Font.subheadline : .body).weight(.semibold))
    }

    @ViewBuilder private var metadata: some View {
        let host = row.hostName
        let project = row.session.project
        if compact && !inWidget && !project.isEmpty {
            ViewThatFits(in: .horizontal) {
                Text(host + " · " + project).fixedSize(horizontal: true, vertical: false)
                Text(host)
            }
            .font(.caption.monospaced())
            .foregroundStyle(PhonePalette.secondary)
            .accessibilityLabel(host + ", " + project)
        } else {
            Text(inWidget || project.isEmpty ? host : host + " · " + project)
                .font(inWidget ? .caption2 : .caption)
                .foregroundStyle(PhonePalette.secondary)
        }
    }

    @ViewBuilder private var indicators: some View {
        if let freshnessLabel {
            Image(systemName: freshnessLabel == "Offline" ? "wifi.slash" : "clock.badge.exclamationmark")
                .font(.caption2).foregroundStyle(PhonePalette.attention).accessibilityLabel(freshnessLabel)
        }
        if row.session.hasUntestedProvider {
            Image(systemName: "flask").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Untested provider")
        }
    }

    private var freshnessLabel: String? {
        if offline || !row.connected { return "Offline" }
        return row.freshness(at: at) == .stale ? "Stale" : nil
    }
}
