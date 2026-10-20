import Foundation

// A line-for-line port of the Glucose Patterns dashboard's calculations,
// so the app and the dashboard give the same numbers for the same data.

struct Stats: Sendable {
    let readings: Int
    let tir, tight, below70, below54, above180: Double
    let mean: Int
    let gmi, ea1c, cv, coverage: Double
}

struct Span: Sendable {
    let first: Date
    let days: Int
}

struct BandShare: Sendable, Identifiable {
    let band: String
    let pct: Double
    var id: String { band }
}

struct AGPSlot: Sendable, Identifiable {
    let slot: Int
    let p5, p25, p50, p75, p95: Double
    let readings: Int
    var id: Int { slot }
}

struct DaySummary: Sendable, Identifiable {
    let day: Date
    let readings: Int
    let mean: Int
    let low, tight, upper, high, tir: Double
    let min, max: Double
    var id: Date { day }
}

struct LowHour: Sendable, Identifiable {
    let hour: Int
    let events: Int
    let lowest: Double?
    var id: Int { hour }
}

struct Gap: Sendable, Identifiable {
    let start: Date
    let end: Date
    let minutes: Int
    var id: Date { start }
}

struct DayIntake: Sendable, Identifiable {
    let day: Date
    let basal, fill, auto, manual, total: Double
    let carbs: Int
    let partial: Bool
    var id: Date { day }
}

struct IntakeAverage: Sendable {
    let days: Int
    let tdd, fill: Double
    let carbs: Int
}

struct Report: Sendable {
    let days: Int
    let stats: Stats?
    let span: Span?
    let ranges: [BandShare]
    let agp: [AGPSlot]
    let daily: [DaySummary]
    let lows: [LowHour]
    let gaps: [Gap]
    let intake: [DayIntake]
    let intakeAverage: IntakeAverage?
    /// Clean readings grouped by local day, for the per-day charts.
    let readingsByDay: [Date: [Reading]]

    var takeaway: String? {
        guard let s = stats else { return nil }
        var text = "Last \(days) days: \(pct(s.tir)) in range and \(pct(s.tight)) between 70 and 140, with \(pct(s.below70)) below 70."
        let total = lows.reduce(0) { $0 + $1.events }
        if total > 0 {
            let night = lows.filter { $0.hour >= 2 && $0.hour < 8 }.reduce(0) { $0 + $1.events }
            let aft = lows.filter { $0.hour >= 15 && $0.hour < 19 }.reduce(0) { $0 + $1.events }
            text += " \(night + aft) of \(total) low episodes began 2–8am or 3–7pm."
        }
        return text
    }

    /// Shown when the window reaches back before the data starts.
    var spanNote: String? {
        guard let span, span.days < days - 1 else { return nil }
        return "Readings start \(span.first.formatted(.dateTime.month(.abbreviated).day())), so this view has \(span.days) days of data."
    }
}

func pct(_ x: Double) -> String { String(format: "%.1f%%", round1(x)) }
func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

enum Analytics {
    static func report(days: Int, readings raw: [Reading], treatments: [TreatmentRow],
                       profiles: [BasalProfile], now: Date = Date(),
                       calendar: Calendar = .current) -> Report {
        let r = clean(raw)
        let intake = dailyIntake(treatments: treatments, profiles: profiles, now: now, calendar: calendar)
        return Report(
            days: days,
            stats: stats(r),
            span: span(r, calendar: calendar),
            ranges: ranges(r),
            agp: agp(r, calendar: calendar),
            daily: daily(r, calendar: calendar),
            lows: lowsByHour(r, calendar: calendar),
            gaps: gaps(r),
            intake: intake,
            intakeAverage: intakeAverage(intake),
            readingsByDay: Dictionary(grouping: r, by: { calendar.startOfDay(for: $0.t) })
        )
    }

    /// Valid values, one per 5-minute slot, oldest first.
    static func clean(_ readings: [Reading]) -> [Reading] {
        var seen = Set<Int>()
        return readings
            .filter { $0.g >= 39 && $0.g <= 401 }
            .sorted { $0.t < $1.t }
            .filter { seen.insert(Int(floor($0.t.timeIntervalSince1970 / 300))).inserted }
    }

    static func share(_ v: [Double], _ f: (Double) -> Bool) -> Double {
        guard !v.isEmpty else { return 0 }
        return round1(Double(v.filter(f).count) / Double(v.count) * 100)
    }

    static func stats(_ r: [Reading]) -> Stats? {
        guard let first = r.first, let last = r.last else { return nil }
        let v = r.map(\.g), n = Double(v.count)
        let mean = v.reduce(0, +) / n
        let sd = v.count > 1 ? sqrt(v.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)) : 0
        let expected = last.t.timeIntervalSince(first.t) / 300 + 1
        return Stats(
            readings: v.count,
            tir: share(v) { $0 >= 70 && $0 <= 180 },
            tight: share(v) { $0 >= 70 && $0 <= 140 },
            below70: share(v) { $0 < 70 },
            below54: share(v) { $0 < 54 },
            above180: share(v) { $0 > 180 },
            mean: Int(mean.rounded()),
            gmi: round1(3.31 + 0.02392 * mean),
            ea1c: round1((mean + 46.7) / 28.7),
            cv: round1(sd / mean * 100),
            coverage: round1(min(1, n / expected) * 100)
        )
    }

    static func span(_ r: [Reading], calendar: Calendar) -> Span? {
        guard let first = r.first else { return nil }
        return Span(first: first.t, days: Set(r.map { calendar.startOfDay(for: $0.t) }).count)
    }

    static let bands: [(String, Double, Double)] = [
        ("Below 54", 0, 53), ("54–69", 54, 69), ("70–140", 70, 140),
        ("141–180", 141, 180), ("181–250", 181, 250), ("Above 250", 251, 999),
    ]

    static func ranges(_ r: [Reading]) -> [BandShare] {
        let v = r.map(\.g)
        guard !v.isEmpty else { return [] }
        return bands.map { band, lo, hi in BandShare(band: band, pct: share(v) { $0 >= lo && $0 <= hi }) }
    }

    /// d3.quantileSorted (R-7 linear interpolation).
    static func quantile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return .nan }
        let i = Double(sorted.count - 1) * p
        let i0 = Int(floor(i)), i1 = Swift.min(i0 + 1, sorted.count - 1)
        return sorted[i0] + (sorted[i1] - sorted[i0]) * (i - Double(i0))
    }

    static func agp(_ r: [Reading], calendar: Calendar) -> [AGPSlot] {
        let groups = Dictionary(grouping: r) { x -> Int in
            let c = calendar.dateComponents([.hour, .minute], from: x.t)
            return (c.hour ?? 0) * 2 + (c.minute ?? 0) / 30
        }
        return groups.map { slot, xs in
            let v = xs.map(\.g).sorted()
            let q = { (p: Double) in quantile(v, p).rounded() }
            return AGPSlot(slot: slot, p5: q(0.05), p25: q(0.25), p50: q(0.5), p75: q(0.75), p95: q(0.95), readings: v.count)
        }
        .sorted { $0.slot < $1.slot }
    }

    static func daily(_ r: [Reading], calendar: Calendar) -> [DaySummary] {
        Dictionary(grouping: r) { calendar.startOfDay(for: $0.t) }
            .map { day, xs in
                let v = xs.map(\.g)
                return DaySummary(
                    day: day,
                    readings: v.count,
                    mean: Int((v.reduce(0, +) / Double(v.count)).rounded()),
                    low: share(v) { $0 < 70 },
                    tight: share(v) { $0 >= 70 && $0 <= 140 },
                    upper: share(v) { $0 > 140 && $0 <= 180 },
                    high: share(v) { $0 > 180 },
                    tir: share(v) { $0 >= 70 && $0 <= 180 },
                    min: v.min() ?? 0,
                    max: v.max() ?? 0
                )
            }
            .sorted { $0.day < $1.day }
    }

    /// Episodes below 70 by the local hour they began; lows < 30 min apart are one episode.
    static func lowsByHour(_ r: [Reading], calendar: Calendar) -> [LowHour] {
        var counts = Array(repeating: 0, count: 24)
        var nadirs = Array(repeating: [Double](), count: 24)
        var last: Date?
        var cur = 0
        for x in r where x.g < 70 {
            if last == nil || x.t.timeIntervalSince(last!) > 30 * 60 {
                cur = calendar.component(.hour, from: x.t)
                counts[cur] += 1
                nadirs[cur].append(x.g)
            } else if !nadirs[cur].isEmpty {
                nadirs[cur][nadirs[cur].count - 1] = Swift.min(nadirs[cur][nadirs[cur].count - 1], x.g)
            }
            last = x.t
        }
        return (0..<24).map { LowHour(hour: $0, events: counts[$0], lowest: nadirs[$0].min()) }
    }

    /// Stretches of 60 minutes or more between consecutive readings, newest first.
    static func gaps(_ r: [Reading]) -> [Gap] {
        guard r.count > 1 else { return [] }
        var out: [Gap] = []
        for i in 1..<r.count {
            let m = Int((r[i].t.timeIntervalSince(r[i - 1].t) / 60).rounded())
            if m >= 60 { out.append(Gap(start: r[i - 1].t, end: r[i].t, minutes: m)) }
        }
        return out.sorted { $0.start > $1.start }
    }

    /// Per local day: Trio temp basal counted in whole 0.05 U pulses, scheduled basal
    /// for time no temp covered, automatic boluses (SMB), other boluses, total, carbs.
    /// Starts at the first full day.
    static func dailyIntake(treatments: [TreatmentRow], profiles: [BasalProfile],
                            now: Date, calendar: Calendar) -> [DayIntake] {
        let profs = profiles.sorted { $0.start < $1.start }
        func sched(_ t: Double) -> Double {
            guard var p = profs.first else { return 0 }
            for q in profs where q.start.timeIntervalSince1970 <= t { p = q }
            let d = Date(timeIntervalSince1970: t)
            let c = calendar.dateComponents([.hour, .minute], from: d)
            let sec = (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60
            var rate = p.segments[0].rate
            for s in p.segments where s.seconds <= sec { rate = s.rate }
            return rate
        }

        let rows = treatments.sorted { $0.t < $1.t }
        guard let firstRow = rows.first, let lastRow = rows.last else { return [] }

        let temps = rows.filter { $0.type == "Temp Basal" && $0.rate != nil }
        let pulse = 0.05
        struct Seg { let s: Double; let e: Double; let r: Double; var perMin: Double }
        var segs: [Seg] = temps.enumerated().map { i, x in
            let s = x.t.timeIntervalSince1970
            let ownEnd = s + (x.duration ?? 0) * 60
            let nextStart = i + 1 < temps.count ? temps[i + 1].t.timeIntervalSince1970 : .infinity
            return Seg(s: s, e: Swift.min(ownEnd, nextStart), r: x.rate ?? 0, perMin: 0)
        }

        let firstSOD = calendar.startOfDay(for: firstRow.t)
        let firstDay = firstSOD == firstRow.t ? firstSOD : calendar.date(byAdding: .day, value: 1, to: firstSOD)!
        let first = firstDay.timeIntervalSince1970
        let last = lastRow.t.timeIntervalSince1970
        let today = calendar.startOfDay(for: now)

        for i in segs.indices {
            let mins = Swift.max(0, ceil((Swift.min(segs[i].e, last) - segs[i].s) / 60))
            segs[i].perMin = mins > 0 ? (floor(segs[i].r * mins / 60 / pulse + 1e-9) * pulse) / mins : 0
        }

        struct Acc { var basal = 0.0, fill = 0.0, auto = 0.0, manual = 0.0, carbs = 0.0 }
        var days: [Date: Acc] = [:]

        // Walk minute by minute, switching day buckets at each local midnight.
        var j = 0
        var t = first
        var dayStart = firstDay
        var dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)!.timeIntervalSince1970
        var acc = Acc()
        while t < last {
            if t >= dayEnd {
                days[dayStart] = acc
                dayStart = calendar.startOfDay(for: Date(timeIntervalSince1970: t))
                acc = days[dayStart] ?? Acc()
                dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)!.timeIntervalSince1970
            }
            while j < segs.count && segs[j].e <= t { j += 1 }
            if j < segs.count && segs[j].s <= t {
                acc.basal += segs[j].perMin
            } else {
                acc.fill += sched(t) / 60
            }
            t += 60
        }
        if first < last { days[dayStart] = acc }

        for x in rows where x.t.timeIntervalSince1970 >= first {
            let key = calendar.startOfDay(for: x.t)
            var d = days[key] ?? Acc()
            if let u = x.insulin, u > 0, x.type != "Temp Basal" {
                if x.type == "SMB" { d.auto += u } else { d.manual += u }
            }
            if let c = x.carbs, c > 0 { d.carbs += c }
            days[key] = d
        }

        return days.map { day, d in
            DayIntake(day: day, basal: round1(d.basal), fill: round1(d.fill), auto: round1(d.auto),
                      manual: round1(d.manual), total: round1(d.basal + d.fill + d.auto + d.manual),
                      carbs: Int(d.carbs.rounded()), partial: day == today)
        }
        .sorted { $0.day < $1.day }
    }

    static func intakeAverage(_ intake: [DayIntake]) -> IntakeAverage? {
        let full = intake.filter { !$0.partial }
        guard !full.isEmpty else { return nil }
        let n = Double(full.count)
        return IntakeAverage(
            days: full.count,
            tdd: round1(full.reduce(0) { $0 + $1.total } / n),
            fill: round1(full.reduce(0) { $0 + $1.fill } / n),
            carbs: Int((Double(full.reduce(0) { $0 + $1.carbs }) / n).rounded())
        )
    }
}
