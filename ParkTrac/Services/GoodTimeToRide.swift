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
        for ride in RideCatalog.todaysRides(for: mustDo, in: rides) {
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

    // MARK: Once a day per ride

    private static func notifiedKey(_ rideId: String) -> String { "goodTimeNotified_\(RideCatalog.key(rideId))" }

    private static func alreadyNotifiedToday(rideId: String) -> Bool {
        guard let last = UserDefaults.standard.object(forKey: notifiedKey(rideId)) as? Date else { return false }
        return Calendar.current.isDateInToday(last)
    }

    private static func markNotified(rideId: String) {
        UserDefaults.standard.set(Date.now, forKey: notifiedKey(rideId))
    }
}
