import Foundation

/// What to do about a ride right now, and how to say it (pure, unit tested). The ride card, the
/// All rides list and the ride page all speak from this, so they never disagree.
struct RideAdvice: Equatable {
    struct Hour: Equatable, Identifiable {
        let hour: Int
        let wait: Int
        var id: Int { hour }
    }

    enum Call: Equatable {
        /// Nothing later today is much shorter. `climb` is the longest wait still to come, when
        /// that's worth beating.
        case go(climb: Hour?)
        /// Running, with no idea how the rest of the day looks
        case unsure
        /// The park closes within the hour
        case lastChance
        /// Much shorter later on
        case later(Hour)
        /// Running, but it doesn't post a wait
        case open
        /// This park doesn't share ride waits
        case unposted
        case down(usuallyBackIn: Int?)
        case closed
        case noSignal
    }

    let call: Call
    let wait: Int?
    /// What it usually is around now
    let usual: Int?

    /// A change smaller than this isn't worth mentioning
    static let worthwhile = 10

    /// - Parameters:
    ///   - hours: expected waits by hour of the day
    ///   - lastHour: the last hour you can get in line
    static func make(status: String?, isOperating: Bool, wait: Int?, usual: Int?, hours: [Int: Int], now: Int, lastHour: Int,
                     averageOutage: Double? = nil) -> RideAdvice {
        func advice(_ call: Call) -> RideAdvice { RideAdvice(call: call, wait: isOperating ? wait : nil, usual: usual) }
        if status == "DOWN" {
            let back = averageOutage.map { max(5, Int(($0 / 5).rounded()) * 5) }
            return advice(.down(usuallyBackIn: back))
        }
        if status == "UNKNOWN" { return advice(.noSignal) }
        if status == DisplayRide.unposted { return advice(.unposted) }
        guard isOperating else { return advice(.closed) }
        guard let wait else { return advice(.open) }
        guard now < lastHour else { return advice(.lastChance) }
        let ahead = (now + 1...lastHour).compactMap { hour in hours[hour].map { Hour(hour: hour, wait: $0) } }
        guard let low = ahead.map(\.wait).min(), let top = ahead.max(by: { $0.wait < $1.wait }) else { return advice(.unsure) }
        // The first hour that's about as short as it gets, rather than the very last one
        if let soonest = ahead.first(where: { $0.wait <= low + 5 && wait - $0.wait >= worthwhile }) { return advice(.later(soonest)) }
        return advice(.go(climb: top.wait - wait >= worthwhile ? top : nil))
    }

    // MARK: Words

    /// A wait still to come is a guess, so it's said to the nearest 5
    static func about(_ wait: Int) -> Int { max(5, Int((Double(wait) / 5).rounded()) * 5) }

    /// "20 less than usual"
    var gapText: String? {
        guard let wait, let usual else { return nil }
        let gap = usual - wait
        return gap >= 5 ? "\(gap) less than usual" : gap <= -5 ? "\(-gap) more than usual" : "about usual"
    }

    /// For the ride card and the list: the first part is bold
    var short: (lead: String, rest: String) {
        let gap = gapText.map { ", " + $0 } ?? ""
        switch call {
        case .go(let climb):    return (climb == nil ? "Any time" : "Go now", gap)
        case .unsure:           return ("Open now", gap)
        case .lastChance:       return ("Go now", ", the park closes soon")
        case .later(let hour):  return ("Better at \(Self.clock(hour.hour))", ", about \(Self.about(hour.wait)) min")
        case .open:             return ("Open", ", no wait posted")
        case .unposted:         return ("No wait posted", "")
        case .down(let back):   return ("Not running", back.map { ", usually back in \($0) min" } ?? ", no estimate yet")
        case .closed:           return ("Closed", "")
        case .noSignal:         return ("No signal", "")
        }
    }

    /// For the ride page
    var headline: String {
        switch call {
        case .go(let climb):   return climb == nil ? "Any time today" : "Go now"
        case .unsure:          return "Open now"
        case .lastChance:      return "Go now"
        case .later(let hour): return "Wait until \(Self.clock(hour.hour))"
        case .open:            return "Open"
        case .unposted:        return "No wait posted"
        case .down:            return "Not running"
        case .closed:          return "Closed"
        case .noSignal:        return "No signal"
        }
    }

    var reason: String {
        let gap = gapText.map { $0.prefix(1).uppercased() + $0.dropFirst() + ". " } ?? ""
        switch call {
        case .go(let climb?):  return gap + "Climbs to about \(Self.about(climb.wait)) min by \(Self.clock(climb.hour))."
        case .go:              return gap + "Stays like this all day."
        case .unsure:          return gap + "Not enough history yet to say how the rest of today looks."
        case .lastChance:      return gap + "The park closes soon."
        case .later(let hour): return "It should drop to about \(Self.about(hour.wait)) min, saving you about \(Self.about((wait ?? hour.wait) - hour.wait))."
        case .open:            return "This one doesn't post a wait."
        case .unposted:        return "This park doesn't share its ride waits."
        case .down(let back):  return back.map { "Usually back in about \($0) min." } ?? "Too early to guess when it's back."
        case .closed:          return "It isn't open right now."
        case .noSignal:        return "Waits show again once you're back online."
        }
    }

    /// The wait to be told about: a little above what's expected later
    var alertAt: Int? {
        guard case .later(let hour) = call else { return nil }
        return (hour.wait + 5 + 4) / 5 * 5
    }

    /// "8 PM", or "20" on a 24-hour phone
    static func clock(_ hour: Int) -> String {
        let day = Calendar.current.startOfDay(for: .now)
        return (Calendar.current.date(bySettingHour: min(max(hour, 0), 23), minute: 0, second: 0, of: day) ?? day).formatted(.dateTime.hour())
    }

    /// Running, or might be
    var isRunning: Bool {
        switch call {
        case .go, .unsure, .lastChance, .later, .open: return true
        case .unposted, .down, .closed, .noSignal:     return false
        }
    }
}

/// How long a wait is, as a color
enum WaitHue: Equatable {
    case short, medium, long, off

    init(wait: Int?) {
        guard let wait else { self = .off; return }
        self = wait < 30 ? .short : wait < 60 ? .medium : .long
    }
}

/// A ride as the wait time screens show it: everything worked out, nothing left to look up.
struct RideBrief: Identifiable, Equatable {
    let ride: DisplayRide
    let parkName: String
    let advice: RideAdvice
    /// Minutes on foot, when we know where you are and you're at the park
    let walk: Int?
    let isMustDo: Bool
    /// From now to closing
    let ahead: [RideAdvice.Hour]
    /// The wait alert that's set
    var alertAt: Int?
    var isWatchingReopen = false

    var id: String { ride.id }
    var name: String { ride.name }
    var hue: WaitHue { WaitHue(wait: advice.wait) }

    /// The hour to draw in gold: when to go
    var bestHour: Int? {
        switch advice.call {
        case .go(_?):          return ahead.first?.hour
        case .later(let hour): return hour.hour
        default:               return nil
        }
    }
}

// MARK: - Order

enum RideListSort: String, CaseIterable, Identifiable {
    case best, shortest, nearest, longest, name
    var id: String { rawValue }

    /// The three on the list itself; the others are in its filters
    static let main: [RideListSort] = [.best, .shortest, .nearest]

    var label: String {
        switch self {
        case .best:     return "Best now"
        case .shortest: return "Shortest"
        case .nearest:  return "Nearest"
        case .longest:  return "Longest first"
        case .name:     return "A to Z"
        }
    }
}

/// Puts rides in order (pure, unit tested).
enum RideOrder {
    /// Minutes on foot. "Best now" puts rides this close first, unless nothing is.
    static let walkLimit = 10
    /// Minutes in line
    static let shortWait = 15

    /// True when something that's running is close enough, so far rides can wait their turn
    static func limitsWalk(_ rides: [RideBrief]) -> Bool {
        rides.contains { $0.advice.isRunning && ($0.walk ?? .max) <= walkLimit }
    }

    static func sorted(_ rides: [RideBrief], by sort: RideListSort) -> [RideBrief] {
        switch sort {
        case .best:     return best(rides)
        case .shortest: return order(rides) { [offLast($0), $0.advice.wait ?? 998, $0.walk ?? 0] }
        case .nearest:  return order(rides) { [offLast($0), $0.walk ?? 998, $0.advice.wait ?? 998] }
        case .longest:  return order(rides) { [offLast($0), -($0.advice.wait ?? -1)] }
        case .name:     return order(rides) { _ in [] }
        }
    }

    private static func best(_ rides: [RideBrief]) -> [RideBrief] {
        let limits = limitsWalk(rides)
        return order(rides) { ride in
            let isFar = limits && (ride.walk ?? .max) > walkLimit
            let group: Int
            switch ride.advice.call {
            case .go, .unsure, .lastChance: group = isFar ? 2 : 0
            case .later:                    group = isFar ? 3 : 1
            case .open, .unposted:          group = 4
            case .down:                     group = 5
            case .closed, .noSignal:        group = 6
            }
            return [group, -score(ride)]
        }
    }

    /// Minutes saved count most, then the walk, then how long you'd stand there. In tenths.
    private static func score(_ ride: RideBrief) -> Int {
        let wait = ride.advice.wait ?? 0
        return 15 * ((ride.advice.usual ?? wait) - wait) - 10 * (ride.walk ?? 0) - 2 * wait
    }

    private static func offLast(_ ride: RideBrief) -> Int {
        if ride.advice.isRunning { return 0 }
        if case .down = ride.advice.call { return 2 }
        return ride.advice.call == .unposted ? 1 : 3
    }

    /// By these numbers, then by name
    private static func order(_ rides: [RideBrief], _ key: (RideBrief) -> [Int]) -> [RideBrief] {
        rides.map { (key($0), $0) }
            .sorted { a, b in
                for (x, y) in zip(a.0, b.0) where x != y { return x < y }
                return a.1.name.localizedCompare(b.1.name) == .orderedAscending
            }
            .map(\.1)
    }

    /// What the bar under the map says: how many rides are quick to get on, near you when we know
    /// where you are. nil when there are none.
    static func shortWaits(_ rides: [RideBrief]) -> String? {
        let short = rides.filter { $0.advice.isRunning && ($0.advice.wait ?? .max) <= shortWait }
        let isNear = rides.contains { $0.walk != nil }
        let count = isNear ? short.filter { ($0.walk ?? .max) <= walkLimit }.count : short.count
        guard count > 0 else { return nil }
        return "\(count) short wait\(count == 1 ? "" : "s")" + (isNear ? " near you" : "")
    }
}
