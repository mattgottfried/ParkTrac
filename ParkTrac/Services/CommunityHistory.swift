import Foundation

/// Typical waits by hour from the ThrillTrack server's community history (`server/history.ts`):
/// every ride at every resort the app covers is recorded every 10 minutes, all day, whether or not anyone
/// has the app open. `RideProfile.waitsByHour` uses it for hours this phone has no history of
/// its own, so the Wait Forecast, Smart Planner and Tip Board get real per-ride curves.
struct CommunityHistorySummary: Codable, Equatable {
    let parkId: String
    /// 1 = Sunday … 7 = Saturday
    let weekday: Int
    /// Different days the server has recorded for this park
    let days: Int
    /// ride id → local hour ("9") → typical posted wait in minutes
    let rides: [String: [String: Int]]

    func waitsByHour(rideId: String) -> [Int: Int] {
        var out: [Int: Int] = [:]
        // Hours only a former id of this ride was recorded for fill the gaps
        for id in RideCatalog.feedIds(of: rideId) {
            for (hour, wait) in rides[id] ?? [:] {
                if let h = Int(hour), (0...23).contains(h), out[h] == nil { out[h] = wait }
            }
        }
        return out
    }
}

@MainActor
@Observable
final class CommunityHistoryService {
    static let shared = CommunityHistoryService()

    private struct Cached: Codable {
        /// Park-local day the summary is for ("2026-10-10")
        let day: String
        /// The resort's time zone — "today" is checked there, not in the phone's zone
        let timeZoneId: String
        let summary: CommunityHistorySummary
    }

    private static let defaultsKey = "communityHistory"
    private var cache: [String: Cached] = [:]
    private var inFlight: Set<String> = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([String: Cached].self, from: data) {
            cache = saved
        }
    }

    /// Today's typical waits for a ride (empty until the day's summary has loaded).
    func waitsByHour(rideId: String, parkId: String, now: Date = .now) -> [Int: Int] {
        guard let cached = cache[parkId],
              let zone = TimeZone(identifier: cached.timeZoneId),
              cached.day == WaitTimesViewModel.dayString(now, in: zone) else { return [:] }
        return cached.summary.waitsByHour(rideId: rideId)
    }

    /// Other weekdays, for planning a future day ("<parkId>|<weekday>"), this session only
    private var weekdayCache: [String: CommunityHistorySummary] = [:]

    /// Typical waits for a ride on a given weekday (1 = Sunday) — call `load(parkIds:weekday:)` first.
    func waitsByHour(rideId: String, parkId: String, weekday: Int) -> [Int: Int] {
        weekdayCache["\(parkId)|\(weekday)"]?.waitsByHour(rideId: rideId) ?? [:]
    }

    /// Fetches the parks' typical waits for a weekday (used when planning a future day).
    func load(parkIds: [String], weekday: Int) async {
        for parkId in parkIds where weekdayCache["\(parkId)|\(weekday)"] == nil {
            guard let url = ThrillTrackServer.url("v1/history", query: [
                URLQueryItem(name: "parkId", value: parkId),
                URLQueryItem(name: "weekday", value: String(weekday)),
            ]) else { continue }
            let result = try? await URLSession.shared.data(from: url)
            guard let result, (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let summary = Self.decode(result.0) else { continue }
            weekdayCache["\(parkId)|\(weekday)"] = summary
        }
    }

    /// Days of history behind today's numbers for a park (0 when none).
    func days(parkId: String) -> Int { cache[parkId]?.summary.days ?? 0 }

    /// Fetches each park's summary once per park-local day.
    func refreshIfNeeded(parkIds: [String], timeZone: TimeZone) async {
        let today = Self.dayKey(.now, timeZone: timeZone)
        var hasNew = false
        for parkId in parkIds where cache[parkId]?.day != today.day && !inFlight.contains(parkId) {
            guard let url = ThrillTrackServer.url("v1/history", query: [
                URLQueryItem(name: "parkId", value: parkId),
                URLQueryItem(name: "weekday", value: String(today.weekday)),
            ]) else { continue }
            inFlight.insert(parkId)
            defer { inFlight.remove(parkId) }
            let result = try? await URLSession.shared.data(from: url)
            guard let result, (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let summary = Self.decode(result.0) else { continue }
            cache[parkId] = Cached(day: today.day, timeZoneId: timeZone.identifier, summary: summary)
            hasNew = true
        }
        // It's a big file: write it only when something was fetched, not after every refresh
        if hasNew, let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    // MARK: Pure (unit tested)

    static func decode(_ data: Data) -> CommunityHistorySummary? {
        try? JSONDecoder().decode(CommunityHistorySummary.self, from: data)
    }

    /// Park-local day string and weekday (1 = Sunday) for `date`.
    static func dayKey(_ date: Date, timeZone: TimeZone) -> (day: String, weekday: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .weekday], from: date)
        return (day: String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0), weekday: c.weekday ?? 1)
    }
}

// MARK: - Crowd calendar from real waits

/// Each park's average posted wait per day (10 AM–6 PM), from the server's history
/// (`GET /v1/days?resort=<apiSlug>`).
struct CrowdDays: Codable, Equatable {
    struct Park: Codable, Equatable {
        let id: String
        let name: String
        /// "2026-10-10" → average wait in minutes
        let days: [String: Double]
    }

    /// Parky's crowd forecast for a day (Orlando only): resort-wide level 1–10
    struct ForecastDay: Codable, Equatable {
        struct ParkLevel: Codable, Equatable {
            let name: String
            let level: Int
        }
        let level: Double
        let low: Int?
        let high: Int?
        let parks: [ParkLevel]
        let notes: [String]
    }

    let slug: String
    let parks: [Park]
    /// "2026-12-03" → Parky's forecast (next ~30 days); nil when the server didn't send one
    var forecast: [String: ForecastDay]? = nil
}

/// How a calendar day's crowd level was worked out (pure, unit tested).
enum CrowdHistory {
    enum Source: Equatable {
        /// Recorded that day: the resort-wide average wait
        case measured(avg: Double)
        /// Upcoming: the same weekday over the last few weeks
        case recent(avg: Double, days: Int)
        /// Today or upcoming: Parky's crowd forecast (1–10)
        case forecast(CrowdDays.ForecastDay)
        /// No data: the seasonal pattern (`CrowdCalendarService`)
        case seasonal
    }

    /// Parky's 1–10 scale → the app's five levels
    static func level(fromForecast value: Double) -> CrowdLevel {
        switch value.rounded() {
        case ..<3: return .ghost
        case ..<5: return .low
        case ..<7: return .moderate
        case ..<9: return .high
        default: return .veryHigh
        }
    }

    /// Predictions from recent weeks only reach this far ahead; after that, seasonal
    static let predictionDays = 14
    static let lookbackWeeks = 4

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Resort-wide average on a day: the mean of the parks recorded that day.
    static func average(on key: String, in data: CrowdDays) -> Double? {
        let values = data.parks.compactMap { $0.days[key] }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    static func source(for date: Date, today: Date = .now, data: CrowdDays?,
                       calendar: Calendar = .current) -> Source {
        guard let data else { return .seasonal }
        let day = calendar.startOfDay(for: date)
        let start = calendar.startOfDay(for: today)
        if day >= start, let f = data.forecast?[dayKey(day, calendar: calendar)] {
            return .forecast(f)
        }
        if day <= start, let avg = average(on: dayKey(day, calendar: calendar), in: data) {
            return .measured(avg: avg)
        }
        guard day >= start,
              let ahead = calendar.dateComponents([.day], from: start, to: day).day,
              ahead <= predictionDays else { return .seasonal }
        // Same weekday, 1…4 weeks before the day (and not in the future)
        let past = (1...lookbackWeeks).compactMap { week -> Double? in
            guard let d = calendar.date(byAdding: .day, value: -7 * week, to: day), d < start else { return nil }
            return average(on: dayKey(d, calendar: calendar), in: data)
        }
        guard past.count >= 2 else { return .seasonal }
        return .recent(avg: past.reduce(0, +) / Double(past.count), days: past.count)
    }

    static func level(for date: Date, resort: ParkGroup, data: CrowdDays?, today: Date = .now,
                      calendar: Calendar = .current) -> CrowdLevel {
        switch source(for: date, today: today, data: data, calendar: calendar) {
        case .measured(let avg), .recent(let avg, _): return CrowdLevel.from(averageWait: avg)
        case .forecast(let f): return level(fromForecast: f.level)
        case .seasonal: return CrowdCalendarService.crowdLevel(for: date, resort: resort)
        }
    }

    /// "Magic Kingdom 45 · EPCOT 30" for a recorded day
    static func parkLine(on date: Date, data: CrowdDays, calendar: Calendar = .current) -> String? {
        let key = dayKey(date, calendar: calendar)
        let parts = data.parks.compactMap { park in park.days[key].map { "\(park.name) \(Int($0.rounded()))" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func rank(_ level: CrowdLevel) -> Int {
        switch level {
        case .ghost: return 0
        case .low: return 1
        case .moderate: return 2
        case .high: return 3
        case .veryHigh: return 4
        }
    }
}

/// For a trip covering more than one resort (e.g. Disney + Universal the same week), which one
/// looks least crowded today — a spontaneous-AP-visit question the Trip Planner's per-resort
/// Crowd Calendar doesn't answer on its own.
enum BestParkToday {
    /// nil when there's only one resort to begin with (nothing to compare) or no data for any of them.
    static func pick(resorts: [ParkGroup], level: (ParkGroup) -> CrowdLevel?) -> (resort: ParkGroup, level: CrowdLevel)? {
        guard resorts.count > 1 else { return nil }
        let scored = resorts.compactMap { r -> (resort: ParkGroup, level: CrowdLevel)? in level(r).map { (r, $0) } }
        return scored.min { CrowdHistory.rank($0.level) < CrowdHistory.rank($1.level) }
    }
}

struct QuietestTripResult: Equatable {
    let currentAverageRank: Double
    let tripsCompared: Int
}

/// Compares this trip's average crowd level (across every day of it) to every past trip's,
/// using `CrowdHistory.rank` so a seasonal-estimate day and a measured day compare the same way.
enum QuietestTrip {
    /// nil once a trip has no days with a known crowd level.
    static func averageRank(trip: VisitTrip, level: (Date) -> CrowdLevel?) -> Double? {
        let ranks = trip.days.compactMap { level($0.id).map(CrowdHistory.rank) }
        guard !ranks.isEmpty else { return nil }
        return Double(ranks.reduce(0, +)) / Double(ranks.count)
    }

    /// nil with fewer than 2 trips, or no crowd data for the current trip or any past one.
    /// Only reports when the current trip is actually the quietest of them all (a positive-only callout).
    static func compare(trips: [VisitTrip], level: (Date) -> CrowdLevel?) -> QuietestTripResult? {
        guard trips.count >= 2, let current = trips.last, let currentAvg = averageRank(trip: current, level: level) else { return nil }
        let pastAvgs = trips.dropLast().compactMap { averageRank(trip: $0, level: level) }
        guard !pastAvgs.isEmpty, pastAvgs.allSatisfy({ currentAvg <= $0 }) else { return nil }
        return QuietestTripResult(currentAverageRank: currentAvg, tripsCompared: pastAvgs.count)
    }
}

/// How much earlier than official park open to arrive to beat the rope-drop crowd — a busier
/// predicted day rewards getting there earlier, beyond what `RopeDropPlanView` already times
/// from the moment the park actually opens.
enum ArrivalAdvisor {
    static func leadMinutes(for level: CrowdLevel) -> Int {
        switch level {
        case .ghost:    return 15
        case .low:      return 20
        case .moderate: return 30
        case .high:     return 45
        case .veryHigh: return 60
        }
    }

    static func suggestedArrival(openTime: Date, level: CrowdLevel) -> Date {
        openTime.addingTimeInterval(-Double(leadMinutes(for: level)) * 60)
    }
}

/// Best/worst hour to be at a park today, from every operating ride's community typical wait
/// per hour (`CommunityHistoryService.waitsByHour`) — a park-wide view, not a per-ride one.
enum QuietestHour {
    /// nil unless at least two hours each have `minRides` or more rides reporting (one ride's
    /// odd hour shouldn't decide "the quietest hour"), and they aren't the same hour.
    static func compute(rideWaitsByHour: [[Int: Int]], openHours: ClosedRange<Int>, minRides: Int = 3) -> (quiet: Int, busy: Int)? {
        var sums: [Int: (total: Int, count: Int)] = [:]
        for waits in rideWaitsByHour {
            for (hour, wait) in waits where openHours.contains(hour) {
                sums[hour, default: (0, 0)].total += wait
                sums[hour, default: (0, 0)].count += 1
            }
        }
        let averages = sums.filter { $0.value.count >= minRides }.mapValues { Double($0.total) / Double($0.count) }
        guard averages.count >= 2,
              let quiet = averages.min(by: { $0.value < $1.value }),
              let busy = averages.max(by: { $0.value < $1.value }) else { return nil }
        return (quiet: quiet.key, busy: busy.key)
    }

    static func headline(quiet: Int, busy: Int) -> String {
        "Quietest around \(PlannerAI.hourLabel(quiet)), busiest around \(PlannerAI.hourLabel(busy))"
    }
}

@MainActor
@Observable
final class CrowdHistoryService {
    static let shared = CrowdHistoryService()

    private static let defaultsKey = "crowdDays"
    private static let maxAge: TimeInterval = 6 * 3600

    private struct Cached: Codable {
        let fetchedAt: Date
        let data: CrowdDays
    }

    private var cache: [String: Cached] = [:]
    private var inFlight: Set<String> = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([String: Cached].self, from: data) {
            cache = saved
        }
    }

    func days(for resort: ParkGroup) -> CrowdDays? { cache[resort.apiSlug]?.data }

    func refreshIfNeeded(resort: ParkGroup) async {
        let slug = resort.apiSlug
        if let cached = cache[slug], Date.now.timeIntervalSince(cached.fetchedAt) < Self.maxAge { return }
        guard !inFlight.contains(slug),
              let url = ThrillTrackServer.url("v1/days", query: [URLQueryItem(name: "resort", value: slug)]) else { return }
        inFlight.insert(slug)
        defer { inFlight.remove(slug) }
        let result = try? await URLSession.shared.data(from: url)
        guard let result, (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(CrowdDays.self, from: result.0) else { return }
        cache[slug] = Cached(fetchedAt: .now, data: decoded)
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// The ThrillTrack server (alerts + history): the Instant Alerts server URL from Settings.
enum ThrillTrackServer {
    @MainActor
    static func url(_ path: String, query: [URLQueryItem]) -> URL? {
        let base = InstantAlertsService.shared.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = (base.isEmpty ? InstantAlertsService.defaultServerURL : base)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var components = URLComponents(string: root + "/" + path)
        components?.queryItems = query.isEmpty ? nil : query
        return components?.url
    }
}
