import Foundation
import SwiftData

// MARK: - In memory (pure, unit tested)

/// Recorded waits by ride, as plain values.
struct WaitHistory {
    struct Sample: Equatable {
        let date: Date
        let wait: Int
        /// False for a wait recorded while the ride was Down
        let isOperating: Bool
    }

    private(set) var byRide: [String: [Sample]] = [:]
    /// When the newest row seen was recorded — only later rows need reading next time
    private(set) var newest: Date?

    mutating func add(rideId: String, date: Date, wait: Int?, status: String) {
        newest = max(newest ?? date, date)
        guard let wait else { return }
        byRide[rideId, default: []].append(Sample(date: date, wait: wait,
                                                  isOperating: status == "OPERATING" || status.isEmpty))
    }

    mutating func trim(before cutoff: Date) {
        byRide = byRide.compactMapValues { samples in
            let kept = samples.filter { $0.date >= cutoff }
            return kept.isEmpty ? nil : kept
        }
    }

    func samples(for rideIds: Set<String>, since: Date, operatingOnly: Bool = false) -> [String: [(date: Date, wait: Int)]] {
        var out: [String: [(date: Date, wait: Int)]] = [:]
        for id in rideIds {
            // Waits recorded under a ride's former ids are its history too
            let all = RideCatalog.feedIds(of: id).compactMap { byRide[$0] }
            guard let first = all.first else { continue }
            let samples = all.count == 1 ? first : all.joined().sorted { $0.date < $1.date }
            let kept = samples.filter { $0.date >= since && ($0.isOperating || !operatingOnly) }
            if !kept.isEmpty { out[id] = kept.map { (date: $0.date, wait: $0.wait) } }
        }
        return out
    }

    /// Same weekday as `now`, within two hours of it, for each week back — "than usual" on the
    /// Wait Times header compares against these.
    static func sameWeekdayWindows(now: Date, days: Int = 90, calendar: Calendar = .current) -> [DateInterval] {
        let today = calendar.startOfDay(for: now)
        let hour = calendar.component(.hour, from: now)
        return stride(from: 0, through: days, by: 7).compactMap { back -> DateInterval? in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let start = calendar.date(bySettingHour: max(0, hour - 2), minute: 0, second: 0, of: day),
                  let end = hour + 3 > 23
                      ? calendar.date(byAdding: .day, value: 1, to: day)
                      : calendar.date(bySettingHour: hour + 3, minute: 0, second: 0, of: day),
                  end > start else { return nil }
            return DateInterval(start: start, end: end)
        }
    }
}

// MARK: - Store

/// This phone's recorded waits (`WaitTimeRecord`), read away from the main thread.
///
/// A day in the parks records thousands of rows. Fetching weeks of them on the main thread froze
/// scrolling and taps for a moment on every refresh and whenever a ride sheet opened. Here they're
/// read once, then only rows recorded since are added, and callers get plain values back.
/// Don't fetch `WaitTimeRecord`s from a view or `mainContext` — ask this.
actor WaitHistoryStore {
    static let shared = WaitHistoryStore()

    private var history = WaitHistory()
    private var lastTrim: Date?
    private var parkAverages: [String: (average: Double, count: Int)] = [:]

    private init() {}

    /// Each ride's recorded waits over the last `days` days (at most `RideProfile.historyDays`).
    func samples(for rideIds: Set<String>, days: Int, operatingOnly: Bool = false,
                 now: Date = .now) -> [String: [(date: Date, wait: Int)]] {
        catchUp(now: now)
        return history.samples(for: rideIds, since: now.addingTimeInterval(-Double(days) * 86_400),
                               operatingOnly: operatingOnly)
    }

    /// The ride sheet's prediction (`WaitTimePredictionService.predict`), off the main thread
    func prediction(rideId: String, parkGroup: ParkGroup, parkName: String, currentStatus: String?) -> PredictionResult {
        WaitTimePredictionService.predict(rideId: rideId, parkGroup: parkGroup, parkName: parkName,
                                          currentStatus: currentStatus,
                                          context: ModelContext(PersistenceController.container))
    }

    /// A park's average recorded wait on this weekday around this time, and how many samples are
    /// behind it. Worked out once an hour per park.
    func parkAverage(parkId: String, now: Date = .now) -> (average: Double, count: Int) {
        let key = "\(parkId)|\(Int(now.timeIntervalSince1970 / 3600))"
        if let known = parkAverages[key] { return known }
        let context = ModelContext(PersistenceController.container)
        var sum = 0, count = 0
        for window in WaitHistory.sameWeekdayWindows(now: now) {
            let start = window.start, end = window.end
            let rows = (try? context.fetch(FetchDescriptor<WaitTimeRecord>(predicate: #Predicate {
                $0.parkId == parkId && $0.recordedAt >= start && $0.recordedAt < end
            }))) ?? []
            for wait in rows.compactMap(\.waitMinutes) { sum += wait; count += 1 }
        }
        let result = (average: count == 0 ? 0 : Double(sum) / Double(count), count: count)
        if parkAverages.count > 50 { parkAverages = [:] }
        parkAverages[key] = result
        return result
    }

    /// Settings → clear wait history
    func reset() {
        history = WaitHistory()
        parkAverages = [:]
    }

    /// Reads what's been recorded since last time (the first call reads the whole window).
    private func catchUp(now: Date) {
        let cutoff = now.addingTimeInterval(-Double(RideProfile.historyDays) * 86_400)
        let after = max(history.newest ?? cutoff, cutoff)
        autoreleasepool {
            let context = ModelContext(PersistenceController.container)
            let rows = (try? context.fetch(FetchDescriptor<WaitTimeRecord>(
                predicate: #Predicate { $0.recordedAt > after }))) ?? []
            let parks = ParkListCache.resortsByPark()
            RideAliases.shared.learnFromWaits(rows.lazy.map { (feedId: $0.rideId, name: $0.rideName, parkId: $0.parkId) }, resortsByPark: parks)
            for row in rows {
                history.add(rideId: row.rideId, date: row.recordedAt, wait: row.waitMinutes, status: row.status)
            }
        }
        if lastTrim.map({ now.timeIntervalSince($0) > 86_400 }) ?? true {
            history.trim(before: cutoff)
            lastTrim = now
        }
    }
}
