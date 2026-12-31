import Foundation
import UserNotifications

// MARK: - Rule (pure, unit tested)

/// "Slinky Dog Dash is 35 min — usually ~70 at this time." Compares a ride's posted wait with
/// what this phone has recorded for it (`WaitTimeRecord`, one sample per ride per 10 min) at the
/// same hour on earlier days, else the server's community history, else earlier today.
enum GoodTimeToRide {
    enum Basis: Equatable {
        /// Median of earlier days' waits within an hour of now
        case usualAtThisTime
        /// The server's community history for this ride at this hour on this weekday
        case typicalForDay
        /// Median of today's earlier waits
        case earlierToday
    }

    struct Usual: Equatable {
        let minutes: Int
        let basis: Basis
    }

    struct Deal: Equatable {
        let rideId: String
        let wait: Int
        let usual: Usual

        var savedMinutes: Int { usual.minutes - wait }

        /// "usually ~70" / "was ~70 earlier"
        var shortText: String {
            usual.basis == .earlierToday ? "was ~\(usual.minutes) earlier" : "usually ~\(usual.minutes)"
        }

        /// "usually ~70 min at this time" / "down from ~70 min earlier today"
        var longText: String {
            usual.basis == .earlierToday
                ? "down from ~\(usual.minutes) min earlier today"
                : "usually ~\(usual.minutes) min at this time"
        }
    }

    /// Enough history to trust: samples on at least this many earlier days…
    static let minHistoryDays = 2
    /// …and at least this many samples in total
    static let minSamples = 6
    /// Ignore the last few samples today so the current dip doesn't lower its own baseline
    static let todayExclusionWindow: TimeInterval = 30 * 60
    /// A deal needs a meaningful usual wait…
    static let minUsual = 20
    /// …the wait at most this fraction of it…
    static let maxFraction = 0.65
    /// …and at least this many minutes saved
    static let minSaved = 15

    /// - Parameter community: the server's typical wait for this ride at this hour
    ///   (`CommunityHistoryService`), used when this phone has no history of its own at this time.
    static func usual(samples: [(date: Date, wait: Int)], community: Int? = nil, now: Date = .now,
                      calendar: Calendar = .current) -> Usual? {
        let hour = calendar.component(.hour, from: now)
        let today = calendar.startOfDay(for: now)

        // Earlier days, same time of day (±1 h)
        let history = samples.filter { s in
            s.date < today && abs(calendar.component(.hour, from: s.date) - hour) <= 1
        }
        let days = Set(history.map { calendar.startOfDay(for: $0.date) })
        if days.count >= minHistoryDays, history.count >= minSamples, let m = median(history.map(\.wait)) {
            return Usual(minutes: m, basis: .usualAtThisTime)
        }

        // Everyone's history (server), this weekday at this hour
        if let community {
            return Usual(minutes: community, basis: .typicalForDay)
        }

        // Today, before the last half hour
        let earlier = samples.filter { $0.date >= today && $0.date < now.addingTimeInterval(-todayExclusionWindow) }
        if earlier.count >= minSamples, let m = median(earlier.map(\.wait)) {
            return Usual(minutes: m, basis: .earlierToday)
        }
        return nil
    }

    static func deal(rideId: String, wait: Int?, isOperating: Bool, usual: Usual?) -> Deal? {
        guard isOperating, let wait, let usual, usual.minutes >= minUsual else { return nil }
        guard Double(wait) <= Double(usual.minutes) * maxFraction, usual.minutes - wait >= minSaved else { return nil }
        return Deal(rideId: rideId, wait: wait, usual: usual)
    }

    /// One operating ride to judge
    struct Input {
        let rideId: String
        let wait: Int?
        /// The server's typical wait at this hour
        let community: Int?
    }

    /// Every ride's usual wait, and the ones that are a deal right now.
    static func evaluate(_ rides: [Input], history: [String: [(date: Date, wait: Int)]], now: Date = .now,
                         calendar: Calendar = .current) -> (deals: [String: Deal], usuals: [String: Usual]) {
        var deals: [String: Deal] = [:]
        var usuals: [String: Usual] = [:]
        for ride in rides {
            guard let usual = Self.usual(samples: history[ride.rideId] ?? [], community: ride.community,
                                         now: now, calendar: calendar) else { continue }
            usuals[ride.rideId] = usual
            if let deal = Self.deal(rideId: ride.rideId, wait: ride.wait, isOperating: true, usual: usual) {
                deals[ride.rideId] = deal
            }
        }
        return (deals, usuals)
    }

    static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

// MARK: - Service

/// Current deals for the rides on screen, refreshed after every live-data update, plus a
/// once-a-day nudge per Must-Do ride.
@Observable
final class GoodTimeService {
    static let shared = GoodTimeService()

    static let alertsEnabledKey = "goodTimeAlerts"
    static var alertsEnabled: Bool {
        UserDefaults.standard.object(forKey: alertsEnabledKey) as? Bool ?? true
    }

    /// Deals keyed by ride id
    private(set) var deals: [String: GoodTimeToRide.Deal] = [:]
    /// Every operating ride's "usual" wait, not just ones that qualify as a deal — for the
    /// "+15 vs usual" delta shown on ride cards.
    private(set) var usuals: [String: GoodTimeToRide.Usual] = [:]

    private init() {}

    func deal(for rideId: String) -> GoodTimeToRide.Deal? { deals[rideId] }
    func usual(for rideId: String) -> GoodTimeToRide.Usual? { usuals[rideId] }

    /// Newest `update` — an older one still reading history mustn't overwrite it
    @ObservationIgnored private var updateCount = 0

    /// Recompute from recorded history. `mustDo` rides also get a notification (once per ride per day).
    /// The history and the medians are worked out off the main thread.
    @MainActor
    func update(rides: [DisplayRide], mustDo: Set<String>, notify: Bool = true) async {
        updateCount += 1
        let turn = updateCount
        let operating = rides.filter { $0.isOperating && $0.waitMinutes != nil }
        guard !operating.isEmpty else {
            show(deals: [:], usuals: [:])
            return
        }
        let hour = Calendar.current.component(.hour, from: .now)
        let inputs = operating.map { ride in
            GoodTimeToRide.Input(
                rideId: ride.id, wait: ride.waitMinutes,
                community: CommunityHistoryService.shared.waitsByHour(rideId: ride.id, parkId: ride.parkId)[hour])
        }
        // 14 days is plenty for "usual at this time"
        let history = await WaitHistoryStore.shared.samples(for: Set(operating.map(\.id)), days: 14, operatingOnly: true)
        let result = await Task.detached(priority: .userInitiated) {
            GoodTimeToRide.evaluate(inputs, history: history)
        }.value
        guard turn == updateCount else { return }
        show(deals: result.deals, usuals: result.usuals)

        guard notify, Self.alertsEnabled else { return }
        for ride in operating where mustDo.contains(ride.id) {
            guard let deal = result.deals[ride.id], !Self.alreadyNotifiedToday(rideId: ride.id) else { continue }
            Self.markNotified(rideId: ride.id)
            NotificationService.shared.fireGoodTimeToRide(rideId: ride.id, rideName: ride.name, deal: deal)
        }
    }

    /// Only publishes real changes, so an unchanged refresh doesn't redraw the ride list
    private func show(deals next: [String: GoodTimeToRide.Deal], usuals nextUsuals: [String: GoodTimeToRide.Usual]) {
        if deals != next { deals = next }
        if usuals != nextUsuals { usuals = nextUsuals }
    }

    /// Must-Do deals first (biggest saving first), then others — for the Wait Times strip.
    func ranked(rides: [DisplayRide], mustDo: Set<String>, limit: Int = 5) -> [(ride: DisplayRide, deal: GoodTimeToRide.Deal)] {
        rides.compactMap { ride -> (ride: DisplayRide, deal: GoodTimeToRide.Deal)? in
            guard let deal = deals[ride.id] else { return nil }
            return (ride: ride, deal: deal)
        }
            .sorted {
                let a = mustDo.contains($0.ride.id), b = mustDo.contains($1.ride.id)
                if a != b { return a }
                return $0.deal.savedMinutes > $1.deal.savedMinutes
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: Once a day per ride

    private static func notifiedKey(_ rideId: String) -> String { "goodTimeNotified_\(rideId)" }

    private static func alreadyNotifiedToday(rideId: String) -> Bool {
        guard let last = UserDefaults.standard.object(forKey: notifiedKey(rideId)) as? Date else { return false }
        return Calendar.current.isDateInToday(last)
    }

    private static func markNotified(rideId: String) {
        UserDefaults.standard.set(Date.now, forKey: notifiedKey(rideId))
    }
}

// MARK: - Easy Wins (pure)
// Shortest absolute waits right now, regardless of Must-Do status or whether it's a "deal"
// (a ride can have a short line without ever having a long "usual" to compare against) — quick
// things to knock out while waiting for a Must-Do to get shorter, or filling a gap in the day.

/// Short wait *and* close by right now — Easy Wins filtered further by actual walking distance,
/// for picking something to do without crossing the whole park. Walk minutes come from the
/// guest's live location (`WalkEstimate`), not from `DisplayRide` itself.
enum NearbyShort {
    static let maxWaitMinutes = 20
    static let maxWalkMinutes = 5

    /// Rides without a known walk time (location off, or no GPS for the ride) are excluded,
    /// since "nearby" can't be judged for them. Returns ride ids, nearest first.
    static func pick(rides: [(id: String, waitMinutes: Int?, isOperating: Bool, walkMinutes: Int?)],
                     excluding: Set<String> = [], limit: Int = 6) -> [String] {
        rides
            .filter { r in
                guard r.isOperating, let wait = r.waitMinutes, let walk = r.walkMinutes,
                      !excluding.contains(r.id) else { return false }
                return wait <= maxWaitMinutes && walk <= maxWalkMinutes
            }
            .sorted {
                let a = ($0.walkMinutes ?? Int.max, $0.waitMinutes ?? Int.max)
                let b = ($1.walkMinutes ?? Int.max, $1.waitMinutes ?? Int.max)
                return a.0 != b.0 ? a.0 < b.0 : a.1 < b.1
            }
            .prefix(limit)
            .map(\.id)
    }
}

enum EasyWins {
    static let maxWaitMinutes = 15

    static func pick(rides: [DisplayRide], excluding: Set<String> = [], limit: Int = 6) -> [DisplayRide] {
        rides
            .filter { ride in
                guard ride.isOperating, let wait = ride.waitMinutes, !excluding.contains(ride.id) else { return false }
                return wait <= maxWaitMinutes
            }
            .sorted { ($0.waitMinutes ?? Int.max) < ($1.waitMinutes ?? Int.max) }
            .prefix(limit)
            .map { $0 }
    }
}
