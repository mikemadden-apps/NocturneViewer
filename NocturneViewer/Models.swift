import Foundation

/// One CGM reading.
struct Reading: Sendable, Hashable {
    let t: Date
    let g: Double

    init(t: Date, g: Double) {
        self.t = t
        self.g = g
    }

    init?(json: JSONValue) {
        guard let g = json["sgv"]?.double,
              let t = DateParsing.date(from: json["date"]) ?? DateParsing.date(from: json["dateString"])
        else { return nil }
        self.init(t: t, g: g)
    }
}

/// One treatment, reduced to the fields the report uses.
struct TreatmentRow: Sendable {
    let key: String
    let t: Date
    let type: String?
    let insulin: Double?
    let carbs: Double?
    /// Temp basal rate in U/hr (`absolute`, else `rate`).
    let rate: Double?
    /// Minutes.
    let duration: Double?

    init?(json: JSONValue) {
        guard let t = DateParsing.date(from: json["created_at"]) else { return nil }
        self.t = t
        type = json["eventType"]?.string
        insulin = json["insulin"]?.double
        carbs = json["carbs"]?.double
        rate = json["absolute"]?.double ?? json["rate"]?.double
        duration = json["duration"]?.double
        key = json["_id"]?.string
            ?? "\(t.timeIntervalSince1970)|\(type ?? "")|\(insulin ?? -1)|\(carbs ?? -1)|\(rate ?? -1)"
    }
}

/// A saved basal schedule and when it took effect.
struct BasalProfile: Sendable {
    let start: Date
    /// (seconds after local midnight, U/hr), sorted by seconds.
    let segments: [(seconds: Int, rate: Double)]

    /// Parses one Nightscout profile document: the default profile's `basal` list.
    init?(json: JSONValue) {
        guard case .object(let store)? = json["store"] else { return nil }
        let defaultName = json["defaultProfile"]?.string
        guard let prof = defaultName.flatMap({ store[$0] }) ?? store.values.first,
              let basal = prof["basal"]?.array,
              let start = DateParsing.date(from: json["startDate"]) ?? DateParsing.date(from: json["created_at"])
        else { return nil }
        let segs: [(seconds: Int, rate: Double)] = basal.compactMap { b in
            guard let rate = b["value"]?.double else { return nil }
            let seconds = b["timeAsSeconds"]?.double ?? Self.seconds(fromHHMM: b["time"]?.string)
            guard let seconds else { return nil }
            return (Int(seconds), rate)
        }
        guard !segs.isEmpty else { return nil }
        self.start = start
        self.segments = segs.sorted { $0.seconds < $1.seconds }
    }

    private static func seconds(fromHHMM s: String?) -> Double? {
        guard let s else { return nil }
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard parts.count >= 2 else { return nil }
        return parts[0] * 3600 + parts[1] * 60
    }
}
