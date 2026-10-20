import SwiftUI

enum Palette {
    static let accent = Color.blue
    static let vlow = Color(red: 0.62, green: 0.05, blue: 0.12)
    static let low = Color.red
    static let tight = Color.green
    static let upper = Color.mint
    static let high = Color.orange
    static let vhigh = Color.purple
    static let basal = Color.teal
    static let fill = Color.gray
    static let auto = Color.blue
    static let manual = Color.indigo
    static let carbs = Color.orange

    static func band(_ name: String) -> Color {
        switch name {
        case "Below 54": return vlow
        case "54–69": return low
        case "70–140": return tight
        case "141–180": return upper
        case "181–250": return high
        default: return vhigh
        }
    }
}

func hourLabel(_ h: Int) -> String {
    let hh = ((h % 24) + 24) % 24
    if hh == 0 { return "12am" }
    if hh == 12 { return "12pm" }
    return hh < 12 ? "\(hh)am" : "\(hh - 12)pm"
}

func slotLabel(_ s: Int) -> String {
    let h = s / 2, m = s % 2 == 1 ? "30" : "00"
    let hh = h % 12 == 0 ? 12 : h % 12
    return "\(hh):\(m) \(h < 12 ? "am" : "pm")"
}

func dayLabel(_ d: Date) -> String {
    d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
}

struct ReportView: View {
    @EnvironmentObject private var store: DataStore
    @Binding var days: Int

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header

                if let report = store.report {
                    TilesView(stats: report.stats)

                    Card(title: "Time in ranges", note: "Share of all readings in each band, mg/dL.") {
                        RangesBar(ranges: report.ranges)
                    }

                    Card(title: "Daily profile",
                         note: "Every day stacked on one 24-hour clock. The line is the median; the darker band holds the middle half of readings and the lighter band 90% of them. Shaded strip is 70–180.") {
                        AGPChart(agp: report.agp)
                    }

                    Card(title: "Total daily insulin", note: tddNote(report)) {
                        TDDChart(intake: report.intake)
                    }

                    Card(title: "When lows start",
                         note: "Episodes below 70 by hour they began. Readings within 30 minutes count as one episode.") {
                        LowsChart(lows: report.lows)
                    }

                    Card(title: "Time in range by day",
                         note: "Each day split into below 70, 70–140, 141–180 and above 180.") {
                        DayTIRChart(daily: report.daily)
                    }

                    Card(title: "Total daily carbs", note: carbsNote(report)) {
                        CarbsChart(intake: report.intake, average: report.intakeAverage?.carbs)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Each day").font(.headline)
                        Text("Glucose from midnight to midnight. Blank stretches are times Nocturne received no readings, usually when Trio wasn't running.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)

                    ForEach(report.daily.reversed()) { d in
                        DayRow(summary: d, readings: report.readingsByDay[d.day] ?? [])
                    }

                    Card(title: "Gaps of an hour or more", note: "Stretches with no readings, newest first.") {
                        GapsList(gaps: report.gaps)
                    }
                } else if !store.isLoading, store.lastError == nil {
                    Text("No data yet.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .refreshable { await store.load(days: days) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Window", selection: $days) {
                ForEach([3, 7, 14, 30, 90], id: \.self) { Text("\($0)d").tag($0) }
            }
            .pickerStyle(.segmented)

            if let error = store.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }

            if let progress = store.progress {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(progress).font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let report = store.report {
                if let take = report.takeaway {
                    Text(take).font(.title3.weight(.medium))
                }
                if let note = report.spanNote {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if let updated = store.lastUpdated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tddNote(_ r: Report) -> String {
        var s = "Units a day as the pod delivers them: Trio's temp basals counted in whole 0.05 U pulses, scheduled basal when no Trio temp was running (mostly when Trio stopped looping), Trio's automatic boluses, and boluses you gave."
        if let a = r.intakeAverage {
            s += String(format: " Full days average %.1f U, of which %.1f U is scheduled basal with no Trio temp.", a.tdd, a.fill)
        }
        return s + " Today's bar is so far."
    }

    private func carbsNote(_ r: Report) -> String {
        var s = "Grams entered in Trio each day."
        if let a = r.intakeAverage { s += " Full days average \(a.carbs) g." }
        return s + " Today's bar is so far."
    }
}

struct Card<Content: View>: View {
    let title: String
    let note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct TilesView: View {
    let stats: Stats?

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            tile("In range, 70–180", stats.map { pct($0.tir) }, "Target over 70%")
            tile("Tight range, 70–140", stats.map { pct($0.tight) }, "Share of readings")
            tile("Below 70", stats.map { pct($0.below70) }, "Below 54: \(stats.map { pct($0.below54) } ?? "—")")
            tile("Average glucose", stats.map { "\($0.mean) mg/dL" }, "GMI \(stats.map { String(format: "%.1f%%", $0.gmi) } ?? "—")")
            tile("Estimated A1C", stats.map { String(format: "%.1f%%", $0.ea1c) }, "ADA formula from average glucose")
            tile("Variability (CV)", stats.map { pct($0.cv) }, "Stable is 36% or less")
            tile("Readings received", stats.map { pct($0.coverage) }, "Of expected 5-minute readings")
        }
    }

    private func tile(_ label: String, _ value: String?, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "—")
                .font(.system(.title2, design: .serif).weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct GapsList: View {
    let gaps: [Gap]

    private func length(_ m: Int) -> String {
        m >= 90 ? "\(m / 60) h \(String(format: "%02d", m % 60)) min" : "\(m) min"
    }

    private func stamp(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }

    var body: some View {
        if gaps.isEmpty {
            Text("No gaps of an hour or more in this window.").font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 0) {
                ForEach(gaps) { g in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stamp(g.start))
                            Text("to \(stamp(g.end))").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(length(g.minutes)).monospacedDigit()
                    }
                    .font(.footnote)
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }
}
