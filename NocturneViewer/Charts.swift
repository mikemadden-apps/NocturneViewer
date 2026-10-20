import SwiftUI
import Charts

/// A line of detail shown under a chart when you touch it.
struct DetailLine: View {
    let text: String?
    var hint = "Touch the chart for details."

    var body: some View {
        Text(text ?? hint)
            .font(.caption)
            .foregroundStyle(text == nil ? .tertiary : .secondary)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(3)
    }
}

/// One stacked series in a bar chart.
struct Part<Row>: Identifiable {
    let name: String
    let value: KeyPath<Row, Double>
    let color: Color
    var id: String { name }
}

struct LegendItem: Identifiable {
    let name: String
    let color: Color
    var id: String { name }
}

struct Legend: View {
    let items: [LegendItem]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(item.color).frame(width: 10, height: 10)
                    Text(item.name).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

// MARK: - Time in ranges

struct RangesBar: View {
    let ranges: [BandShare]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let shown = ranges.filter { $0.pct > 0 }
                let usable = max(0, geo.size.width - CGFloat(max(0, shown.count - 1)) * 2)
                HStack(spacing: 2) {
                    ForEach(shown) { b in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Palette.band(b.band))
                            .frame(width: max(1, usable * b.pct / 100))
                    }
                }
            }
            .frame(height: 32)
            .accessibilityElement()
            .accessibilityLabel(ranges.map { "\($0.band) \(pct($0.pct))" }.joined(separator: ", "))

            Legend(items: ranges.map { LegendItem(name: "\($0.band)  \(pct($0.pct))", color: Palette.band($0.band)) })
        }
    }
}

// MARK: - Daily profile (AGP)

struct AGPChart: View {
    let agp: [AGPSlot]
    @State private var selected: Double?

    private var yMax: Double { max(250, (agp.map(\.p95).max() ?? 0) + 10) }
    private var selectedSlot: AGPSlot? {
        guard let selected else { return nil }
        let s = min(47, max(0, Int(selected)))
        return agp.first { $0.slot == s }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                RectangleMark(xStart: .value("Start", 0.0), xEnd: .value("End", 48.0),
                              yStart: .value("Low", 70.0), yEnd: .value("High", 180.0))
                    .foregroundStyle(Palette.accent.opacity(0.08))

                ForEach(agp) { d in
                    AreaMark(x: .value("Time", Double(d.slot) + 0.5),
                             yStart: .value("5th", d.p5), yEnd: .value("95th", d.p95))
                        .foregroundStyle(by: .value("Band", "5th–95th percentile"))
                }
                ForEach(agp) { d in
                    AreaMark(x: .value("Time", Double(d.slot) + 0.5),
                             yStart: .value("25th", d.p25), yEnd: .value("75th", d.p75))
                        .foregroundStyle(by: .value("Band", "25th–75th percentile"))
                }
                ForEach(agp) { d in
                    LineMark(x: .value("Time", Double(d.slot) + 0.5), y: .value("Median", d.p50))
                        .foregroundStyle(by: .value("Band", "Median"))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                RuleMark(y: .value("70", 70.0))
                    .foregroundStyle(Palette.vlow.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                if let s = selectedSlot {
                    RuleMark(x: .value("Selected", Double(s.slot) + 0.5))
                        .foregroundStyle(.secondary)
                    PointMark(x: .value("Selected", Double(s.slot) + 0.5), y: .value("Median", s.p50))
                        .foregroundStyle(Palette.accent)
                }
            }
            .chartForegroundStyleScale([
                "5th–95th percentile": Palette.accent.opacity(0.14),
                "25th–75th percentile": Palette.accent.opacity(0.3),
                "Median": Palette.accent,
            ])
            .chartLegend(position: .bottom, alignment: .leading)
            .chartXScale(domain: 0.0...48.0)
            .chartYScale(domain: 40.0...yMax)
            .chartXAxis {
                AxisMarks(values: [0.0, 12.0, 24.0, 36.0, 48.0]) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let x = v.as(Double.self) { Text(hourLabel(Int(x) / 2)) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: [54.0, 70.0, 140.0, 180.0, 250.0].filter { $0 <= yMax })
            }
            .chartXSelection(value: $selected)
            .frame(height: 280)
            .accessibilityLabel("Glucose percentiles by time of day")

            DetailLine(text: selectedSlot.map { d in
                "\(slotLabel(d.slot))–\(slotLabel((d.slot + 1) % 48)): median \(Int(d.p50)), middle half \(Int(d.p25))–\(Int(d.p75)), 90% of readings \(Int(d.p5))–\(Int(d.p95))"
            })
        }
    }
}

// MARK: - Total daily insulin

struct TDDChart: View {
    let intake: [DayIntake]
    @State private var selected: Date?

    private static let parts: [Part<DayIntake>] = [
        Part(name: "Trio basal", value: \.basal, color: Palette.basal),
        Part(name: "Scheduled basal, no Trio temp", value: \.fill, color: Palette.fill),
        Part(name: "Automatic boluses", value: \.auto, color: Palette.auto),
        Part(name: "Your boluses", value: \.manual, color: Palette.manual),
    ]

    private var selectedDay: DayIntake? {
        guard let selected else { return nil }
        let day = Calendar.current.startOfDay(for: selected)
        return intake.first { $0.day == day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if intake.isEmpty {
                Text("No treatments in this window.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(intake) { d in
                        ForEach(Self.parts) { part in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Units", d[keyPath: part.value]))
                                .foregroundStyle(by: .value("Type", part.name))
                                .opacity(d.partial ? 0.45 : (selectedDay == nil || selectedDay?.day == d.day ? 1 : 0.5))
                        }
                        if intake.count <= 14 {
                            PointMark(x: .value("Day", d.day, unit: .day), y: .value("Units", d.total))
                                .opacity(0)
                                .annotation(position: .top, spacing: 2) {
                                    Text("\(Int(d.total.rounded()))").font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                        }
                    }
                }
                .chartForegroundStyleScale(domain: Self.parts.map(\.name), range: Self.parts.map(\.color))
                .chartLegend(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine()
                        AxisValueLabel { if let u = v.as(Double.self) { Text("\(Int(u)) U") } }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .chartXSelection(value: $selected)
                .frame(height: 220)

                Legend(items: Self.parts.map { LegendItem(name: $0.name, color: $0.color) })

                DetailLine(text: selectedDay.map { d in
                    String(format: "%@%@: total %.1f U · Trio basal %.1f · scheduled %.1f · automatic %.1f · yours %.1f",
                           dayLabel(d.day), d.partial ? " (so far)" : "", d.total, d.basal, d.fill, d.auto, d.manual)
                }, hint: "Touch a bar for details.")
            }
        }
    }
}

// MARK: - When lows start

struct LowsChart: View {
    let lows: [LowHour]
    @State private var selected: String?

    private var maxEvents: Int { max(2, lows.map(\.events).max() ?? 0) }
    private var selectedHour: LowHour? {
        guard let selected else { return nil }
        return lows.first { hourLabel($0.hour) == selected }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart(lows) { d in
                BarMark(x: .value("Hour", hourLabel(d.hour)), y: .value("Episodes", d.events))
                    .foregroundStyle(Palette.vlow)
                    .cornerRadius(4)
            }
            .chartXScale(domain: lows.map { hourLabel($0.hour) })
            .chartYScale(domain: 0...maxEvents)
            .chartXAxis { AxisMarks(values: ["12am", "6am", "12pm", "6pm"]) }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: min(maxEvents, 4))) }
            .chartXSelection(value: $selected)
            .frame(height: 200)
            .overlay {
                if lows.allSatisfy({ $0.events == 0 }) {
                    Text("No lows in this window").font(.caption).foregroundStyle(.secondary)
                }
            }

            DetailLine(text: selectedHour.map { d -> String in
                guard d.events > 0 else { return "\(hourLabel(d.hour))–\(hourLabel(d.hour + 1)): no episodes" }
                return "\(hourLabel(d.hour))–\(hourLabel(d.hour + 1)): \(d.events) episode\(d.events == 1 ? "" : "s"), lowest \(Int(d.lowest ?? 0)) mg/dL"
            }, hint: "Touch a bar for details.")
        }
    }
}

// MARK: - Time in range by day

struct DayTIRChart: View {
    let daily: [DaySummary]
    @State private var selected: Date?

    private static let parts: [Part<DaySummary>] = [
        Part(name: "Below 70", value: \.low, color: Palette.low),
        Part(name: "70–140", value: \.tight, color: Palette.tight),
        Part(name: "141–180", value: \.upper, color: Palette.upper),
        Part(name: "Above 180", value: \.high, color: Palette.high),
    ]

    private var selectedDay: DaySummary? {
        guard let selected else { return nil }
        let day = Calendar.current.startOfDay(for: selected)
        return daily.first { $0.day == day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(daily) { d in
                    ForEach(Self.parts) { part in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Percent", d[keyPath: part.value]))
                            .foregroundStyle(by: .value("Range", part.name))
                            .opacity(selectedDay == nil || selectedDay?.day == d.day ? 1 : 0.5)
                    }
                }
            }
            .chartForegroundStyleScale(domain: Self.parts.map(\.name), range: Self.parts.map(\.color))
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let p = v.as(Int.self) { Text("\(p)%") } }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
            .chartXSelection(value: $selected)
            .frame(height: 200)

            Legend(items: Self.parts.map { LegendItem(name: $0.name, color: $0.color) })

            DetailLine(text: selectedDay.map { d in
                "\(dayLabel(d.day)): in range \(pct(d.tir)), below 70 \(pct(d.low)) · above 180 \(pct(d.high)), average \(d.mean) · \(d.readings) readings"
            }, hint: "Touch a bar for details.")
        }
    }
}

// MARK: - Total daily carbs

struct CarbsChart: View {
    let intake: [DayIntake]
    let average: Int?
    @State private var selected: Date?

    private var selectedDay: DayIntake? {
        guard let selected else { return nil }
        let day = Calendar.current.startOfDay(for: selected)
        return intake.first { $0.day == day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if intake.isEmpty {
                Text("No treatments in this window.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(intake) { d in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Grams", d.carbs))
                            .foregroundStyle(Palette.carbs)
                            .cornerRadius(4)
                            .opacity(d.partial ? 0.45 : 1)
                            .annotation(position: .top, spacing: 2) {
                                if intake.count <= 14 {
                                    Text("\(d.carbs)").font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                    }
                    if let average {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartYScale(domain: 0...max(50, Double(intake.map(\.carbs).max() ?? 0) * 1.15))
                .chartYAxis {
                    AxisMarks(position: .leading) { v in
                        AxisGridLine()
                        AxisValueLabel { if let g = v.as(Double.self) { Text("\(Int(g)) g") } }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) } }
                .chartXSelection(value: $selected)
                .frame(height: 200)

                DetailLine(text: selectedDay.map { "\(dayLabel($0.day))\($0.partial ? " (so far)" : ""): \($0.carbs) g carbs" },
                           hint: "Touch a bar for details.")
            }
        }
    }
}

// MARK: - Each day

struct DayRow: View {
    let summary: DaySummary
    let readings: [Reading]
    @State private var selected: Date?

    /// Split into runs so gaps longer than 15 minutes stay blank.
    private var runs: [[Reading]] {
        var out: [[Reading]] = []
        var cur: [Reading] = []
        for r in readings {
            if let last = cur.last, r.t.timeIntervalSince(last.t) > 15 * 60 {
                out.append(cur)
                cur = []
            }
            cur.append(r)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    private var dayEnd: Date { Calendar.current.date(byAdding: .day, value: 1, to: summary.day)! }

    private var selectedReading: Reading? {
        guard let selected, !readings.isEmpty else { return nil }
        let nearest = readings.min { abs($0.t.timeIntervalSince(selected)) < abs($1.t.timeIntervalSince(selected)) }
        guard let nearest, abs(nearest.t.timeIntervalSince(selected)) <= 20 * 60 else { return nil }
        return nearest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(dayLabel(summary.day)).font(.subheadline.weight(.medium))
                Spacer()
                if let r = selectedReading {
                    Text("\(r.t.formatted(date: .omitted, time: .shortened)) · \(Int(r.g)) mg/dL")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                } else {
                    Text("\(pct(summary.tir)) in range · avg \(summary.mean)")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }

            Chart {
                RectangleMark(xStart: .value("Start", summary.day), xEnd: .value("End", dayEnd),
                              yStart: .value("Low", 70.0), yEnd: .value("High", 180.0))
                    .foregroundStyle(Palette.accent.opacity(0.08))

                ForEach(Array(runs.enumerated()), id: \.offset) { i, run in
                    ForEach(run, id: \.t) { r in
                        LineMark(x: .value("Time", r.t), y: .value("Glucose", min(300, max(40, r.g))), series: .value("Run", i))
                            .foregroundStyle(Palette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                }

                ForEach(readings.filter { $0.g < 70 }, id: \.t) { r in
                    PointMark(x: .value("Time", r.t), y: .value("Glucose", max(40, r.g)))
                        .foregroundStyle(Palette.vlow)
                        .symbolSize(10)
                }

                if let r = selectedReading {
                    PointMark(x: .value("Time", r.t), y: .value("Glucose", min(300, max(40, r.g))))
                        .foregroundStyle(Palette.accent)
                        .symbolSize(40)
                }
            }
            .chartXScale(domain: summary.day...dayEnd)
            .chartYScale(domain: 40.0...300.0)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [6, 12, 18].map { Calendar.current.date(byAdding: .hour, value: $0, to: summary.day)! }) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let d = v.as(Date.self) { Text(hourLabel(Calendar.current.component(.hour, from: d))) }
                    }
                }
            }
            .chartXSelection(value: $selected)
            .frame(height: 84)
            .accessibilityLabel("Glucose on \(dayLabel(summary.day))")
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}
