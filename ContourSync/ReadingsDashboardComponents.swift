import SwiftUI
import Charts
import ContourCore

struct LatestReadingCard: View {
    let reading: GlucoseReading?
    let edit: (GlucoseReading, AnnotationKind) -> Void
    let delete: (GlucoseReading) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Latest Reading")
                .font(.headline)

            if let reading {
                ReadingCard(
                    reading: reading,
                    edit: { kind in edit(reading, kind) },
                    delete: { delete(reading) }
                )
            } else {
                Text("No readings today. Take a measurement.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GlucoseGraphView: View {
    let readings: [GlucoseReading]
    @Binding var selectedRange: GraphRange

    private var filtered: [GlucoseReading] {
        GlucoseAnalytics.filter(readings, range: selectedRange)
    }

    private var yUpperBound: Double {
        let highest = filtered.map(\.mgdL).max() ?? 180
        return max(200, (highest + 20).rounded(.up))
    }

    private var yLowerBound: Double {
        let lowest = filtered.map(\.mgdL).min() ?? 50
        return min(40, max(0, (lowest - 10).rounded(.down)))
    }

    private var xDomain: ClosedRange<Date> {
        guard let first = filtered.first?.date, let last = filtered.last?.date else {
            let now = Date()
            return now.addingTimeInterval(-3600)...now.addingTimeInterval(3600)
        }
        let span = last.timeIntervalSince(first)
        // Add horizontal breathing room so edge points and x-axis labels never clip.
        let pad = span > 0 ? max(span * 0.06, 600) : 3600
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(GraphRange.allCases) { range in
                        let selected = selectedRange == range
                        Button {
                            selectedRange = range
                        } label: {
                            Text(range.rawValue)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? Color.accentColor : Color(.tertiarySystemFill),
                                    in: Capsule()
                                )
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 1)
            }

            if filtered.isEmpty {
                ContentUnavailableView(
                    "No readings",
                    systemImage: "chart.xyaxis.line",
                    description: Text("No readings recorded for \(selectedRange.rawValue.lowercased()).")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    // Background pastel range bands
                    RectangleMark(
                        yStart: .value("Low Start", yLowerBound),
                        yEnd: .value("Low End", GlucoseRanges.hypoglycemicUpper)
                    )
                    .foregroundStyle(GlucoseTheme.graphBandColor(for: .hypoglycemic))

                    RectangleMark(
                        yStart: .value("Normal Start", GlucoseRanges.hypoglycemicUpper),
                        yEnd: .value("Normal End", GlucoseRanges.normalUpper)
                    )
                    .foregroundStyle(GlucoseTheme.graphBandColor(for: .normal))

                    RectangleMark(
                        yStart: .value("High Normal Start", GlucoseRanges.normalUpper),
                        yEnd: .value("High Normal End", GlucoseRanges.elevatedLower)
                    )
                    .foregroundStyle(GlucoseTheme.graphBandColor(for: .highNormal))

                    RectangleMark(
                        yStart: .value("Hyper Start", GlucoseRanges.elevatedLower),
                        yEnd: .value("Hyper End", yUpperBound)
                    )
                    .foregroundStyle(GlucoseTheme.graphBandColor(for: .hyperglycemic))

                    ForEach(filtered) { reading in
                        LineMark(
                            x: .value("Date", reading.date),
                            y: .value("mg/dL", reading.mgdL)
                        )
                        .foregroundStyle(Color(red: 0.14, green: 0.22, blue: 0.30))
                        .lineStyle(StrokeStyle(lineWidth: 2))

                        PointMark(
                            x: .value("Date", reading.date),
                            y: .value("mg/dL", reading.mgdL)
                        )
                        .symbolSize(48)
                        .foregroundStyle(Color(red: 0.14, green: 0.22, blue: 0.30))
                    }
                }
                .chartXScale(domain: xDomain)
                .chartYScale(domain: yLowerBound...yUpperBound)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                if selectedRange == .daily {
                                    Text(date, format: .dateTime.hour().minute())
                                } else {
                                    Text(date, format: .dateTime.month(.abbreviated).day())
                                }
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .chartPlotStyle { plot in
                    plot.clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
            }

            HStack(spacing: 10) {
                ForEach(GlucoseGraphBand.allCases, id: \.self) { band in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(GlucoseTheme.graphBandColor(for: band))
                            .frame(width: 10, height: 10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(GlucoseTheme.graphLegendBorder(), lineWidth: 0.5)
                            )
                        Text(band.rawValue)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

struct MyAveragesCard: View {
    let readings: [GlucoseReading]
    @Binding var selectedRange: AveragesRange

    private var summary: GlucoseSummary {
        GlucoseAnalytics.summarize(GlucoseAnalytics.filter(readings, range: selectedRange))
    }

    private var averageText: String {
        guard let avg = summary.averageMgdL else { return "—" }
        return "\(Int(avg.rounded()))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("My Averages")
                    .font(.headline)
                Spacer()
                Menu {
                    ForEach(AveragesRange.allCases) { range in
                        Button {
                            selectedRange = range
                        } label: {
                            if selectedRange == range {
                                Label(range.title, systemImage: "checkmark")
                            } else {
                                Text(range.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedRange.title)
                            .font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }

            Text(selectedRange.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                let avgColumnWidth: CGFloat = 86
                let spacing: CGFloat = 12
                let barTotalWidth = max(90, geo.size.width - avgColumnWidth - spacing)
                let counts = [summary.hypoglycemicCount, summary.normalCount, summary.elevatedCount]
                let widths = GlucoseAnalytics.segmentWidths(
                    counts: counts,
                    totalWidth: Double(barTotalWidth),
                    minWidth: 30
                )

                VStack(spacing: 4) {
                    // Icon row aligned above each segment + "Average" on the right
                    HStack(spacing: spacing) {
                        HStack(spacing: 0) {
                            Image(systemName: "arrow.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(GlucoseTheme.iconColor(for: .hypoglycemic))
                                .frame(width: widths[0])
                                .accessibilityLabel("Hypoglycemic")

                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(GlucoseTheme.iconColor(for: .normal))
                                .frame(width: widths[1])
                                .accessibilityLabel("Normal")

                            Image(systemName: "arrow.up")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(GlucoseTheme.iconColor(for: .elevated))
                                .frame(width: widths[2])
                                .accessibilityLabel("Hyperglycemic")
                        }
                        .frame(width: barTotalWidth)

                        Text("Average")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: avgColumnWidth, alignment: .trailing)
                    }

                    // Horizontal 3-section bar with centered counts + "XX mg/dl" on the right
                    HStack(spacing: spacing) {
                        HStack(spacing: 0) {
                            barSegment(
                                count: summary.hypoglycemicCount,
                                zone: .hypoglycemic,
                                width: widths[0]
                            )
                            barSegment(
                                count: summary.normalCount,
                                zone: .normal,
                                width: widths[1]
                            )
                            barSegment(
                                count: summary.elevatedCount,
                                zone: .elevated,
                                width: widths[2]
                            )
                        }
                        .frame(width: barTotalWidth, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(averageText)
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("mg/dl")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: avgColumnWidth, alignment: .trailing)
                    }
                }
            }
            .frame(height: 54)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func barSegment(count: Int, zone: GlucoseZone, width: Double) -> some View {
        ZStack {
            GlucoseTheme.barColor(for: zone)
            Text("\(count)")
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(GlucoseTheme.barTextColor(for: zone))
        }
        .frame(width: width, height: 30)
    }
}
