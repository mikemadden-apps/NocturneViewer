import Foundation

/// Loads readings, treatments and basal profiles from Nocturne for the chosen
/// window and turns them into a `Report`. Keeps what it has already fetched,
/// so switching windows or refreshing only pulls what's new.
@MainActor
final class DataStore: ObservableObject {
    @Published private(set) var report: Report?
    @Published private(set) var isLoading = false
    @Published private(set) var progress: String?
    @Published private(set) var lastError: String?
    @Published private(set) var lastUpdated: Date?

    private var client: NocturneClient?
    private var readings: [Int64: Reading] = [:]        // keyed by timestamp (ms)
    private var treatments: [String: TreatmentRow] = [:]
    private var profiles: [BasalProfile] = []
    private var loadedFrom: Date?
    private var fetchedThrough: Date?
    private var pendingDays: Int?

    var isConfigured: Bool { client != nil }

    func reloadClient() {
        let defaults = UserDefaults.standard
        guard let url = NocturneClient.normalizedURL(defaults.string(forKey: "siteURL") ?? ""),
              let token = Keychain.read()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            client = nil
            resetCache()
            report = nil
            return
        }
        let saved = defaults.string(forKey: "authMode").flatMap(AuthMode.init(rawValue:))
        client = NocturneClient(baseURL: url, token: token, mode: saved)
        resetCache()
    }

    private func resetCache() {
        readings = [:]; treatments = [:]; profiles = []
        loadedFrom = nil; fetchedThrough = nil
    }

    func testConnection() async -> String {
        UserDefaults.standard.removeObject(forKey: "authMode")
        reloadClient()
        guard let client else { return "Enter an https address and a token first." }
        do {
            let mode = try await client.detectMode()
            UserDefaults.standard.set(mode.rawValue, forKey: "authMode")
            return "Connected (\(mode.label))."
        } catch {
            return error.localizedDescription
        }
    }

    /// Make sure the last `days` days are loaded (plus anything new), then rebuild the report.
    func load(days: Int) async {
        guard let client else { return }
        if isLoading { pendingDays = days; return }
        isLoading = true
        defer {
            isLoading = false
            progress = nil
            if let next = pendingDays {
                pendingDays = nil
                Task { await load(days: next) }
            }
        }

        let now = Date()
        let from = now.addingTimeInterval(-Double(days) * 86400)
        let to = now.addingTimeInterval(3600)

        do {
            try await client.ensureMode()
            if let mode = await client.mode {
                UserDefaults.standard.set(mode.rawValue, forKey: "authMode")
            }

            var windows: [(Date, Date)] = []
            if let loadedFrom, let fetchedThrough {
                if from < loadedFrom { windows.append((from, loadedFrom)) }
                // Re-pull a little overlap so late uploads and backfills are caught.
                windows.append((fetchedThrough.addingTimeInterval(-3 * 3600), to))
            } else {
                windows.append((from, to))
            }

            for (a, b) in windows {
                try await fetch(from: a, to: b, client: client)
            }
            loadedFrom = min(loadedFrom ?? from, from)
            fetchedThrough = now

            progress = "Loading basal schedules…"
            let profJSON = try await client.fetchJSON(path: "api/v1/profile.json",
                                                      query: [URLQueryItem(name: "count", value: "1000")])
            profiles = (profJSON.array ?? []).compactMap(BasalProfile.init(json:))

            progress = "Crunching numbers…"
            let windowReadings = readings.values.filter { $0.t >= from && $0.t <= to }
            let windowTreatments = treatments.values.filter { $0.t >= from && $0.t <= to }
            let profs = profiles
            report = await Task.detached(priority: .userInitiated) {
                Analytics.report(days: days, readings: windowReadings,
                                 treatments: windowTreatments, profiles: profs, now: now)
            }.value
            lastUpdated = now
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Pull readings in 7-day chunks and treatments in 2-day chunks, a few at a time,
    /// so no single request is big enough to be cut off.
    private func fetch(from: Date, to: Date, client: NocturneClient) async throws {
        let readingChunks = Self.chunks(from: from, to: to, days: 7)
        let treatmentChunks = Self.chunks(from: from, to: to, days: 2)
        let total = readingChunks.count + treatmentChunks.count
        var done = 0
        progress = "Loading data…"

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        enum Piece: Sendable { case readings([Reading]), treatments([TreatmentRow]) }

        try await withThrowingTaskGroup(of: Piece.self) { group in
            var jobs: [@Sendable () async throws -> Piece] = []
            for (a, b) in readingChunks {
                let q = [
                    URLQueryItem(name: "find[date][$gte]", value: String(Int64(a.timeIntervalSince1970 * 1000))),
                    URLQueryItem(name: "find[date][$lt]", value: String(Int64(b.timeIntervalSince1970 * 1000))),
                    URLQueryItem(name: "count", value: "5000"),
                ]
                jobs.append {
                    let json = try await client.fetchJSON(path: "api/v1/entries/sgv.json", query: q)
                    return .readings((json.array ?? []).compactMap(Reading.init(json:)))
                }
            }
            for (a, b) in treatmentChunks {
                let q = [
                    URLQueryItem(name: "find[created_at][$gte]", value: iso.string(from: a)),
                    URLQueryItem(name: "find[created_at][$lt]", value: iso.string(from: b)),
                    URLQueryItem(name: "count", value: "5000"),
                ]
                jobs.append {
                    let json = try await client.fetchJSON(path: "api/v1/treatments.json", query: q)
                    return .treatments((json.array ?? []).compactMap(TreatmentRow.init(json:)))
                }
            }

            var next = 0
            let parallel = 4
            while next < min(parallel, jobs.count) { group.addTask(operation: jobs[next]); next += 1 }
            while let piece = try await group.next() {
                switch piece {
                case .readings(let rs):
                    for r in rs { readings[Int64(r.t.timeIntervalSince1970 * 1000)] = r }
                case .treatments(let ts):
                    for t in ts { treatments[t.key] = t }
                }
                done += 1
                progress = "Loading data… \(Int(Double(done) / Double(max(total, 1)) * 100))%"
                if next < jobs.count { group.addTask(operation: jobs[next]); next += 1 }
            }
        }
    }

    private static func chunks(from: Date, to: Date, days: Int) -> [(Date, Date)] {
        var out: [(Date, Date)] = []
        var a = from
        while a < to {
            let b = min(a.addingTimeInterval(Double(days) * 86400), to)
            out.append((a, b))
            a = b
        }
        return out
    }
}
