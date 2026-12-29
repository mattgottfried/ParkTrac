import Foundation

// MARK: - Trip

/// One upcoming trip (e.g. Orlando in November): dates, a pre-trip checklist and a countdown.
/// Stored in iCloud key-value storage so both phones share the dates and checklist.
struct Trip: Codable, Equatable {
    var name: String
    var startDate: Date
    var endDate: Date
    /// ParkGroup raw values visited on this trip
    var resortsRaw: [String]
    var checklist: [ChecklistItem]

    var resorts: [ParkGroup] { resortsRaw.compactMap(ParkGroup.init(rawValue:)) }

    /// A new trip starts with the two big ones; SeaWorld is a tap away in "Resorts"
    static let defaultResorts: [ParkGroup] = [.disney, .universal]

    /// Add or remove a resort; the last one can't be removed.
    mutating func setResort(_ resort: ParkGroup, included: Bool) {
        if included {
            if !resortsRaw.contains(resort.rawValue) { resortsRaw.append(resort.rawValue) }
        } else if resorts != [resort] {
            resortsRaw.removeAll { $0 == resort.rawValue }
        }
    }

    struct ChecklistItem: Codable, Equatable, Identifiable {
        var id = UUID()
        var title: String
        var isDone = false
    }
}

// MARK: - Countdown (pure)

/// Every calendar day of a trip, start to end inclusive — the Vacation Calendar's rows.
enum VacationCalendar {
    static func days(start: Date, end: Date, calendar: Calendar = .current) -> [Date] {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, end))
        guard first <= last else { return [first] }
        var day = first
        var days: [Date] = []
        while day <= last {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }
}

enum TripCountdown: Equatable {
    case upcoming(days: Int)
    case during(day: Int, of: Int)
    case over

    static func status(start: Date, end: Date, now: Date = .now, calendar: Calendar = .current) -> TripCountdown {
        let today = calendar.startOfDay(for: now)
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, end))
        if today < first {
            return .upcoming(days: calendar.dateComponents([.day], from: today, to: first).day ?? 0)
        }
        if today > last { return .over }
        let day = (calendar.dateComponents([.day], from: first, to: today).day ?? 0) + 1
        let total = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        return .during(day: day, of: total)
    }

    /// "Orlando in 42 days" / "Orlando is tomorrow!" / "Orlando · Day 3 of 8"
    func text(tripName: String) -> String? {
        switch self {
        case .upcoming(let days) where days == 1: return "\(tripName) is tomorrow!"
        case .upcoming(let days): return "\(tripName) in \(days) days"
        case .during(let day, let total): return "\(tripName) · Day \(day) of \(total)"
        case .over: return nil
        }
    }
}

// MARK: - Budget pacing (pure)
// "~$113/day left" — the remaining Trip Budget spread over the trip's remaining days, so
// overspending shows up as a shrinking daily number rather than only on the last day.

struct BudgetPacing: Equatable {
    let remainingBudget: Double
    /// Includes today
    let remainingDays: Int
    var perDay: Double { remainingDays > 0 ? remainingBudget / Double(remainingDays) : remainingBudget }
}

enum BudgetPacer {
    /// nil when there's no budget set or the trip has already ended.
    static func pace(budget: Double, spent: Double, today: Date, tripEnd: Date, calendar: Calendar = .current) -> BudgetPacing? {
        guard budget > 0 else { return nil }
        let todayStart = calendar.startOfDay(for: today)
        let endStart = calendar.startOfDay(for: tripEnd)
        guard endStart >= todayStart else { return nil }
        let days = (calendar.dateComponents([.day], from: todayStart, to: endStart).day ?? 0) + 1
        return BudgetPacing(remainingBudget: budget - spent, remainingDays: days)
    }
}

/// Total spend across every resort/trip this calendar year — separate from the per-resort
/// Trip Budget, which resets per trip rather than tracking the whole year.
enum YearToDateSpend {
    static func total(purchases: [(amount: Double, date: Date)], year: Int, calendar: Calendar = .current) -> Double {
        purchases.filter { calendar.component(.year, from: $0.date) == year }.map(\.amount).reduce(0, +)
    }
}

/// This trip's spend-per-day so far vs. the previous trip's, over the same day-count — the money
/// counterpart to `VisitTripGrouper.compareLatestToPrevious`.
struct SpendComparison: Equatable {
    let currentPerDay: Double
    let previousPerDay: Double
    var perDayDifference: Double { currentPerDay - previousPerDay }
}

enum SpendPaceComparer {
    /// Purchases are matched to a trip by falling within its first-to-Nth-visit-day calendar span.
    static func compare(trips: [VisitTrip], purchases: [(amount: Double, date: Date)],
                        calendar: Calendar = .current) -> SpendComparison? {
        guard trips.count >= 2, let current = trips.last else { return nil }
        let previous = trips[trips.count - 2]
        let previousThroughSamePoint = previous.days.prefix(current.dayCount)
        guard current.dayCount > 0, let previousNthDay = previousThroughSamePoint.last,
              let currentStart = current.days.first?.id, let previousStart = previous.days.first?.id else { return nil }

        func spend(from start: Date, through end: Date) -> Double {
            guard let dayAfterEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) else { return 0 }
            return purchases
                .filter { $0.date >= calendar.startOfDay(for: start) && $0.date < dayAfterEnd }
                .map(\.amount).reduce(0, +)
        }

        let currentSpend = spend(from: currentStart, through: current.lastDay)
        let previousSpend = spend(from: previousStart, through: previousNthDay.id)
        return SpendComparison(currentPerDay: currentSpend / Double(current.dayCount),
                               previousPerDay: previousSpend / Double(previousThroughSamePoint.count))
    }
}

// MARK: - Service

@Observable
final class TripService {
    static let shared = TripService()

    private static let storageKey = "tripPlan"
    private let icloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard

    private(set) var trip: Trip?

    private init() {
        trip = Self.decode(icloud.data(forKey: Self.storageKey) ?? defaults.data(forKey: Self.storageKey))
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.trip = Self.decode(self.icloud.data(forKey: Self.storageKey))
        }
    }

    var countdown: TripCountdown? {
        trip.map { TripCountdown.status(start: $0.startDate, end: $0.endDate) }
    }

    /// Shown on My Day until the trip is over
    var countdownText: String? {
        guard let trip, let countdown else { return nil }
        return countdown.text(tripName: trip.name)
    }

    func save(_ trip: Trip?) {
        self.trip = trip
        if let data = trip.flatMap(Self.encode) {
            icloud.set(data, forKey: Self.storageKey)
            defaults.set(data, forKey: Self.storageKey)
        } else {
            icloud.removeObject(forKey: Self.storageKey)
            defaults.removeObject(forKey: Self.storageKey)
        }
    }

    func update(_ change: (inout Trip) -> Void) {
        guard var trip else { return }
        change(&trip)
        save(trip)
    }

    static func encode(_ trip: Trip) -> Data? { try? JSONEncoder().encode(trip) }
    static func decode(_ data: Data?) -> Trip? { data.flatMap { try? JSONDecoder().decode(Trip.self, from: $0) } }
}
