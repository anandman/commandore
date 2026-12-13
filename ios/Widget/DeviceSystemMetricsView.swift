import FleetBridgeCore
import SwiftUI
import WidgetKit

struct SystemWidgetMetrics: View {
    let source: DeviceWidgetSystem
    let family: WidgetFamily

    @Environment(\.widgetRenderingMode) private var renderingMode

    private var branded: Bool { renderingMode == .fullColor }
    private var secondary: Color { branded ? PhonePalette.secondary : .secondary }

    var body: some View {
        let processor = processorMetrics
        let disks = diskMetrics

        switch family {
        case .systemSmall:
            ViewThatFits(in: .vertical) {
                if disks.count >= 2 { compactRows(processor, disks: disks, limit: 2) }
                compactRows(processor, disks: disks, limit: 1)
                compactRows(processor, disks: disks, limit: 1, showsBars: false)
            }
        case .systemMedium:
            ViewThatFits(in: .vertical) {
                if disks.count >= 3 { columns(processor, disks: disks, limit: 3) }
                columns(processor, disks: disks, limit: 2)
                columns(processor, disks: disks, limit: 1)
                compactRows(processor, disks: disks, limit: 1, showsBars: false)
            }
        default:
            let count = min(disks.count, 6)
            ViewThatFits(in: .vertical) {
                metricGrid(processor, disks: disks, limit: count, roomy: true)
                metricGrid(processor, disks: disks, limit: count)
                metricGrid(processor, disks: disks, limit: min(count, 4))
                columns(processor, disks: disks, limit: min(count, 2))
                compactRows(processor, disks: disks, limit: 1, showsBars: false)
            }
        }
    }

    private var processorMetrics: [Metric] {
        let cpu = SystemMetricFraction.cpu(source.cpuPercent)
        let ram = SystemMetricFraction.used(source.memoryUsedBytes, total: source.memoryTotalBytes)
        return [
            Metric(name: "CPU", icon: "cpu", color: PhonePalette.monitoring,
                   fraction: cpu, reading: cpu.map { $0.formatted(.percent.precision(.fractionLength(0))) }),
            Metric(name: "RAM", icon: "memorychip", color: PhonePalette.purple,
                   fraction: ram, reading: ram == nil ? nil : source.memoryUsedBytes.map { "\(bytes($0)) used" },
                   capacity: ram == nil ? nil : source.memoryTotalBytes.map { bytes($0) },
                   compactReading: ram == nil ? nil : source.memoryUsedBytes.map { bytes($0, compact: true) }),
        ]
    }

    private var diskMetrics: [Metric] {
        guard !source.drives.isEmpty else {
            return [Metric(name: "Disk", icon: "internaldrive", color: PhonePalette.working, fraction: nil, reading: nil)]
        }

        var occurrences: [String: Int] = [:]
        return source.drives.map { drive in
            let trimmedName = drive.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmedName.isEmpty ? "Disk" : trimmedName
            occurrences[name, default: 0] += 1
            let count = occurrences[name, default: 1]
            let fraction = SystemMetricFraction.driveUsed(free: drive.freeBytes, total: drive.totalBytes)
            return Metric(name: count == 1 ? name : "\(name) (\(count))",
                          compactName: count == 1 && name == "Startup disk" ? "Startup" : nil,
                          icon: "internaldrive", color: PhonePalette.working, fraction: fraction,
                          reading: fraction == nil ? nil : drive.freeBytes.map { "\(bytes($0)) free" },
                          capacity: fraction == nil ? nil : drive.totalBytes.map { bytes($0) },
                          compactReading: fraction == nil ? nil : drive.freeBytes.map { bytes($0, compact: true) })
        }
    }

    private func compactRows(_ processor: [Metric], disks: [Metric], limit: Int, showsBars: Bool = true) -> some View {
        let metrics = processor + disks.prefix(limit)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(metrics.indices, id: \.self) { index in
                let metric = metrics[index]
                VStack(alignment: .leading, spacing: 2) {
                    readout(metric, compact: true)
                    if showsBars { bar(metric, height: 2) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(metric.name)
                .accessibilityValue(metric.accessibilityReading)
            }
            overflow(disks.count - limit)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func columns(_ processor: [Metric], disks: [Metric], limit: Int) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(spacing: 7) {
                ForEach(processor.indices, id: \.self) { index in
                    gauge(processor[index], compactReading: true)
                }
            }
            .frame(idealWidth: 88, maxWidth: 112)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(disks.prefix(limit).indices, id: \.self) { index in
                    gauge(disks[index])
                }
                overflow(disks.count - limit)
            }
            .frame(maxWidth: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func metricGrid(_ processor: [Metric], disks: [Metric], limit: Int, roomy: Bool = false) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: roomy ? 10 : 6) {
            GridRow {
                gridGauge(processor[0], roomy: roomy)
                gridGauge(processor[1], roomy: roomy)
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(stride(from: 0, to: limit, by: 2)), id: \.self) { index in
                GridRow {
                    gridGauge(disks[index], roomy: roomy)
                    if index + 1 < limit {
                        gridGauge(disks[index + 1], roomy: roomy)
                    }
                }
            }
            overflow(disks.count - limit)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func gridGauge(_ metric: Metric, roomy: Bool) -> some View {
        VStack(alignment: .leading, spacing: roomy ? 4 : 2) {
            HStack(spacing: 4) {
                metricIcon(metric)
                Text(metric.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(metric.reading ?? "—")
                .font((roomy ? Font.subheadline : .caption).monospacedDigit())
                .foregroundStyle(metric.reading == nil ? secondary : .primary)
                .lineLimit(1).minimumScaleFactor(0.8)
            bar(metric, height: roomy ? 6 : 4)
            if roomy, let capacity = metric.capacity {
                Text("of \(capacity) total")
                    .font(.caption2).foregroundStyle(secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.name)
        .accessibilityValue(metric.accessibilityReading)
    }

    private func gauge(_ metric: Metric, compactReading: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            readout(metric, reading: compactReading ? metric.compactReading : nil)
            bar(metric, height: 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.name)
        .accessibilityValue(metric.accessibilityReading)
    }

    private func readout(_ metric: Metric, compact: Bool = false, reading: String? = nil) -> some View {
        HStack(spacing: compact ? 3 : 4) {
            metricIcon(metric)
            Text(compact ? metric.compactName ?? metric.name : metric.name)
                .font((compact ? Font.caption2 : .caption).weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Text(reading ?? (compact ? metric.compactReading : nil) ?? metric.reading ?? "—")
                .font((compact ? Font.caption2 : .caption).monospacedDigit())
                .foregroundStyle(metric.reading == nil ? secondary : .primary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func metricIcon(_ metric: Metric) -> some View {
        Image(systemName: metric.icon)
            .font(.caption2.weight(.semibold))
            .frame(width: 12)
            .foregroundStyle(branded ? metric.color : .primary)
            .widgetAccentable()
    }

    private func bar(_ metric: Metric, height: CGFloat) -> some View {
        GeometryReader { size in
            Capsule().fill(branded ? PhonePalette.rule : Color.primary.opacity(0.14))
                .overlay(alignment: .leading) {
                    if let fraction = metric.fraction {
                        Capsule().fill(branded ? metric.color : Color.primary)
                            .frame(width: size.size.width * fraction)
                            .widgetAccentable()
                    }
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func overflow(_ count: Int) -> some View {
        if count > 0 {
            Text("+\(count) more")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(secondary)
                .lineLimit(1)
                .accessibilityLabel("\(count) more disks")
        }
    }

    private func bytes(_ value: UInt64, compact: Bool = false) -> String {
        let readable = ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .decimal)
        guard compact else { return readable }
        // Keep as few digits as possible while retaining a recognizable unit.
        let scales: [(divisor: Double, unit: String)] = [(1e12, "TB"), (1e9, "GB"), (1e6, "MB"), (1e3, "KB")]
        guard let scale = scales.first(where: { Double(value) >= $0.divisor }) else { return readable }
        let amount = Double(value) / scale.divisor
        return "\(amount.formatted(.number.precision(.fractionLength(0...(amount < 10 ? 1 : 0))))) \(scale.unit)"
    }

    private struct Metric {
        let name: String
        var compactName: String? = nil
        let icon: String
        let color: Color
        let fraction: Double?
        let reading: String?
        var capacity: String? = nil
        var compactReading: String? = nil

        var accessibilityReading: String {
            guard let reading else { return "No reading" }
            return capacity.map { "\(reading) of \($0)" } ?? reading
        }
    }
}
