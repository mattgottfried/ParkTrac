import Foundation

/// A slice of a total, so tapping a figure can list exactly what it's made of.
enum ValuePart: Hashable {
    case total, confirmed, admission, parking, estimatedDiscounts
    case category(SavingsCategory)
    case resort(String)

    var title: String {
        switch self {
        case .total:              return "Total Pass Value"
        case .confirmed:          return "Confirmed Discounts"
        case .admission:          return "Estimated Admission"
        case .parking:            return "Estimated Parking"
        case .estimatedDiscounts: return "Estimated Discounts"
        case .category(let c):    return c.rawValue
        case .resort(let r):      return ParkGroup(rawValue: r)?.shortName ?? r
        }
    }

    /// Same split as `SavingsBook.summary`, so a list always adds up to the figure that opened it
    func includes(_ line: ValueLine) -> Bool {
        switch self {
        case .total:              return true
        case .confirmed:          return line.certainty == .confirmed
        case .parking:            return line.certainty == .estimated && line.category == .parking
        case .admission:          return line.certainty == .estimated && line.category != .parking && line.source == .visit
        case .estimatedDiscounts: return line.certainty == .estimated && line.category != .parking && line.source == .purchase
        case .category(let c):    return line.category == c
        case .resort(let r):      return line.resort == r
        }
    }
}

/// The time spans on the Savings screen.
enum SavingsPeriod: String, CaseIterable, Identifiable {
    case passYear = "This Pass Year"
    case today = "Today"
    case trip = "This Trip"
    case pastYears = "Past Pass Years"
    case lifetime = "Lifetime"
    case custom = "Custom Dates"
    var id: String { rawValue }
}

/// What the Savings screen is showing.
struct SavingsSelection: Equatable {
    /// nil = all
    var resort: ParkGroup?
    /// nil = the household
    var holder: String?
    var period: SavingsPeriod = .passYear
    /// One closed pass year, or nil for all of them
    var pastPassId: String?
    var customStart = Calendar.current.date(byAdding: .month, value: -3, to: .now) ?? .now
    var customEnd = Date()
    var includeAdmission = true

    func query(trip: TripWindow?, calendar: Calendar = .current) -> SavingsQuery {
        let scope: SavingsScope
        switch period {
        case .passYear:  scope = .passYear
        case .today:     scope = .today
        case .trip:      scope = trip?.scope ?? .today
        case .pastYears: scope = .pastYears(passId: pastPassId)
        case .lifetime:  scope = .lifetime
        case .custom:
            let start = calendar.startOfDay(for: min(customStart, customEnd))
            let last = calendar.startOfDay(for: max(customStart, customEnd))
            scope = .range(start: start, end: calendar.date(byAdding: .day, value: 1, to: last) ?? last)
        }
        return SavingsQuery(resorts: resort.map { [$0.rawValue] }, holders: holder.map { [$0] }, scope: scope,
                            includeAdmission: includeAdmission)
    }
}

/// Everything the Savings screen draws, worked out together when the records or the filters
/// change rather than on every redraw.
struct SavingsFigures: Equatable {
    var summary = SavingsSummary()
    var months: [MonthPoint] = []
    var cumulative: [CumulativePoint] = []
    var years: [PassYearResult] = []

    init() {}

    init(book: SavingsBook, query: SavingsQuery, now: Date = .now) {
        summary = book.summary(query, now: now)
        months = Array(book.months(query, now: now).suffix(24))
        cumulative = book.cumulative(query, now: now)
        // Comparing only means something for passes of the same kind
        years = book.passYears(query, now: now).filter { $0.pass.hasPrice || $0.summary.totalValue != 0 }
    }
}

extension SavingsStore {
    /// The trip under way, from the planner or from what's been logged lately
    func currentTrip(resort: ParkGroup? = nil, now: Date = .now) -> TripWindow? {
        let trip = TripService.shared.trip.flatMap { trip in
            resort.map { trip.resorts.contains($0) } ?? true ? (start: trip.startDate, end: trip.endDate) : nil
        }
        let dates = book.visits.filter { resort == nil || $0.resort == resort?.rawValue }.map(\.date)
            + book.purchases.filter { resort == nil || $0.resort == resort?.rawValue }.map(\.date)
        return TripWindow.current(planned: trip, loggedDates: dates, now: now, calendar: book.calendar)
    }
}
