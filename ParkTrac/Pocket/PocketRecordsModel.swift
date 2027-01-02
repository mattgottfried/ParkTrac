import Foundation

// MARK: - Personal records

/// Which saved entries a record or chart bar is made of, as `ref`s, so it can be opened up.
struct PocketEntries: Equatable {
    var visits: [Int] = []
    var purchases: [Int] = []
    var rides: [Int] = []
    var isEmpty: Bool { visits.isEmpty && purchases.isEmpty && rides.isEmpty }

    init(visits: [Int] = [], purchases: [Int] = [], rides: [Int] = []) {
        (self.visits, self.purchases, self.rides) = (visits, purchases, rides)
    }
    init(_ day: PocketDay) {
        self.init(visits: day.visits.map(\.ref), purchases: day.purchases.map(\.ref), rides: day.rides.map(\.ref))
    }
    init(_ ledger: PocketLedger) {
        self.init(visits: ledger.visits.map(\.ref), purchases: ledger.purchases.map(\.ref), rides: ledger.rides.map(\.ref))
    }
}

/// One personal record. With nothing to show yet, `value` is nil and `detail` says what's missing.
struct PocketRecord: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case topPark, topRide, favoriteRestaurant, biggestSpendingDay, biggestSavingsDay
        case averageSpend, loggedHours, monthlyStreak, lifetimeBenefits, bestPass
    }

    let kind: Kind
    /// Plain text, unless it's an amount (`money`), which the screen shows or hides
    var text: String?
    var money: Double?
    let detail: String
    var entries = PocketEntries()

    var id: Kind { kind }
    var hasValue: Bool { text != nil || money != nil }

    var title: String {
        switch kind {
        case .topPark:            return "Most Visited Park"
        case .topRide:            return "Top Ride"
        case .favoriteRestaurant: return "Favorite Restaurant"
        case .biggestSpendingDay: return "Biggest Spending Day"
        case .biggestSavingsDay:  return "Biggest Savings Day"
        case .averageSpend:       return "Average Spend per Day"
        case .loggedHours:        return "Hours in the Parks"
        case .monthlyStreak:      return "Monthly Streak"
        case .lifetimeBenefits:   return "Lifetime Benefits"
        case .bestPass:           return "Most Valuable Pass"
        }
    }

    var symbol: String {
        switch kind {
        case .topPark:            return "mappin.and.ellipse"
        case .topRide:            return "trophy.fill"
        case .favoriteRestaurant: return "fork.knife"
        case .biggestSpendingDay: return "cart.fill"
        case .biggestSavingsDay:  return "star.fill"
        case .averageSpend:       return "divide"
        case .loggedHours:        return "clock.fill"
        case .monthlyStreak:      return "flame.fill"
        case .lifetimeBenefits:   return "infinity"
        case .bestPass:           return "creditcard.fill"
        }
    }
}

enum PocketRecords {
    struct RatedRestaurant: Equatable {
        let name: String
        let rating: Double
    }
    struct PassValue: Equatable {
        let name: String
        let value: Double
    }

    /// Parks as saved with rides and visits. A visit's note is a park only if it names one.
    static let parkNames = ["Magic Kingdom", "EPCOT", "Hollywood Studios", "Animal Kingdom", "Typhoon Lagoon",
                            "Blizzard Beach", "Universal Studios Florida", "Islands of Adventure", "Epic Universe",
                            "Volcano Bay", "SeaWorld", "Aquatica", "Discovery Cove"]

    /// "Studios / Islands of Adventure" is the price for either park, so it names neither.
    static func park(in text: String) -> String? {
        if text.localizedCaseInsensitiveContains("Studios / Islands") { return nil }
        return parkNames.first { text.localizedCaseInsensitiveContains($0) }
    }

    static func build(ledger: PocketLedger, restaurants: [RatedRestaurant] = [], passes: [PassValue] = [],
                      now: Date = .now) -> [PocketRecord] {
        let days = ledger.days()
        return [topPark(ledger), topRide(ledger), favoriteRestaurant(restaurants, ledger: ledger),
                biggestSpending(days), biggestSavings(days), averageSpend(ledger, days: days),
                loggedHours(days), monthlyStreak(days, ledger: ledger, now: now), lifetime(ledger), bestPass(passes)]
    }

    // MARK: Each record

    /// Days at a park, from rides and visits together, so one day never counts twice
    static func topPark(_ ledger: PocketLedger) -> PocketRecord {
        var dates: [String: Set<Date>] = [:]
        for ride in ledger.rides { if let park = park(in: ride.park) { dates[park, default: []].insert(PocketMath.day(ride.date)) } }
        for visit in ledger.visits { if let park = park(in: visit.place) { dates[park, default: []].insert(PocketMath.day(visit.date)) } }
        guard let best = MostRiddenRide.pick(counts: dates.mapValues(\.count)) else {
            return PocketRecord(kind: .topPark, detail: "Log a visit or a ride and the park you go to most shows here.")
        }
        return PocketRecord(kind: .topPark, text: best.name, detail: "\(best.count) \(best.count == 1 ? "day" : "days") logged",
                            entries: PocketEntries(visits: ledger.visits.filter { park(in: $0.place) == best.name }.map(\.ref),
                                                   rides: ledger.rides.filter { park(in: $0.park) == best.name }.map(\.ref)))
    }

    static func topRide(_ ledger: PocketLedger) -> PocketRecord {
        guard let best = MostRiddenRide.pick(counts: Dictionary(ledger.rides.map { ($0.officialName, 1) }, uniquingKeysWith: +)) else {
            return PocketRecord(kind: .topRide, detail: "Tap Rode It on a ride to start counting.")
        }
        return PocketRecord(kind: .topRide, text: best.name, detail: "Ridden \(best.count) \(best.count == 1 ? "time" : "times")",
                            entries: PocketEntries(rides: ledger.rides.filter { $0.officialName == best.name }.map(\.ref)))
    }

    /// Your ratings decide. Without any, the place with the most food purchases stands in, and says so.
    static func favoriteRestaurant(_ rated: [RatedRestaurant], ledger: PocketLedger) -> PocketRecord {
        func meals(_ name: String) -> [Int] { ledger.purchases.filter { $0.category == "Food" && $0.place == name }.map(\.ref) }
        if let best = rated.filter({ $0.rating > 0 }).max(by: { ($0.rating, $1.name) < ($1.rating, $0.name) }) {
            return PocketRecord(kind: .favoriteRestaurant, text: best.name,
                                detail: "Rated \(best.rating.formatted(.number.precision(.fractionLength(0...1)))) of 5 on average",
                                entries: PocketEntries(purchases: meals(best.name)))
        }
        let counts = Dictionary(ledger.purchases.filter { $0.category == "Food" && !$0.place.isEmpty }.map { ($0.place, 1) },
                                uniquingKeysWith: +)
        guard let best = MostRiddenRide.pick(counts: counts) else {
            return PocketRecord(kind: .favoriteRestaurant, detail: "Rate restaurants in your Bucket List to pick a favorite.")
        }
        return PocketRecord(kind: .favoriteRestaurant, text: best.name,
                            detail: "Most food purchases (\(best.count)). Rate restaurants to choose by rating.",
                            entries: PocketEntries(purchases: meals(best.name)))
    }

    static func biggestSpending(_ days: [Date: PocketDay]) -> PocketRecord {
        guard let best = days.values.filter({ $0.totals.spent > 0 }).max(by: { ($0.totals.spent, $0.id) < ($1.totals.spent, $1.id) }) else {
            return PocketRecord(kind: .biggestSpendingDay, detail: "No purchases logged yet.")
        }
        return PocketRecord(kind: .biggestSpendingDay, money: best.totals.spent, detail: dayText(best.id),
                            entries: PocketEntries(purchases: best.purchases.map(\.ref)))
    }

    static func biggestSavings(_ days: [Date: PocketDay]) -> PocketRecord {
        guard let best = days.values.filter({ $0.totals.value > 0 }).max(by: { ($0.totals.value, $0.id) < ($1.totals.value, $1.id) }) else {
            return PocketRecord(kind: .biggestSavingsDay, detail: "Log a visit to see what a day was worth.")
        }
        return PocketRecord(kind: .biggestSavingsDay, money: best.totals.value, detail: "\(dayText(best.id)), estimated",
                            entries: PocketEntries(visits: best.visits.map(\.ref),
                                                   purchases: best.purchases.filter(\.eligible).map(\.ref)))
    }

    /// Over days with a purchase: days without one may just not have been logged
    static func averageSpend(_ ledger: PocketLedger, days: [Date: PocketDay]) -> PocketRecord {
        let spending = days.values.filter { $0.totals.spent > 0 }
        guard !spending.isEmpty else { return PocketRecord(kind: .averageSpend, detail: "No purchases logged yet.") }
        let average = spending.reduce(0) { $0 + $1.totals.spent } / Double(spending.count)
        return PocketRecord(kind: .averageSpend, money: average,
                            detail: "Over \(spending.count) \(spending.count == 1 ? "day" : "days") with purchases",
                            entries: PocketEntries(purchases: ledger.purchases.map(\.ref)))
    }

    static func loggedHours(_ days: [Date: PocketDay]) -> PocketRecord {
        let timed = days.values.filter { $0.rideSpan != nil }
        let hours = timed.compactMap(\.rideSpan).reduce(0, +) / 3600
        guard hours > 0 else {
            return PocketRecord(kind: .loggedHours, detail: "Needs a day with two or more rides: time is counted from the first to the last.")
        }
        return PocketRecord(kind: .loggedHours, text: "\(hours.formatted(.number.precision(.fractionLength(0...1)))) h",
                            detail: "First ride to last, over \(timed.count) \(timed.count == 1 ? "day" : "days"). Your real time is longer.",
                            entries: PocketEntries(rides: timed.flatMap { $0.rides.map(\.ref) }))
    }

    static func monthlyStreak(_ days: [Date: PocketDay], ledger: PocketLedger, now: Date) -> PocketRecord {
        let active = Set(days.values.filter { !$0.visits.isEmpty || !$0.rides.isEmpty }.map { PocketMath.month($0.id) })
        let months = streak(active, now: now)
        guard let first = months.last else {
            return PocketRecord(kind: .monthlyStreak, detail: "Log a visit or ride this month to start a streak.")
        }
        return PocketRecord(kind: .monthlyStreak, text: "\(months.count) \(months.count == 1 ? "month" : "months")",
                            detail: "In a row, since \(monthText(first))",
                            entries: PocketEntries(visits: ledger.visits.filter { $0.date >= first }.map(\.ref),
                                                   rides: ledger.rides.filter { $0.date >= first }.map(\.ref)))
    }

    /// Consecutive months back from this one. This month may still be empty: the streak isn't over
    /// until it ends.
    static func streak(_ active: Set<Date>, now: Date = .now) -> [Date] {
        var month = PocketMath.month(now)
        if !active.contains(month) { month = PocketCalendarModel.shift(month, by: -1) }
        var out: [Date] = []
        while active.contains(month) {
            out.append(month)
            month = PocketCalendarModel.shift(month, by: -1)
        }
        return out
    }

    static func lifetime(_ ledger: PocketLedger) -> PocketRecord {
        let totals = ledger.totals
        guard totals.value > 0 else {
            return PocketRecord(kind: .lifetimeBenefits, detail: "Log visits and discounted purchases to add it up.")
        }
        return PocketRecord(kind: .lifetimeBenefits, money: totals.value,
                            detail: "Tickets, parking and discounts, estimated",
                            entries: PocketEntries(visits: ledger.visits.map(\.ref),
                                                   purchases: ledger.purchases.filter(\.eligible).map(\.ref)))
    }

    static func bestPass(_ passes: [PassValue]) -> PocketRecord {
        guard let best = passes.filter({ $0.value > 0 }).max(by: { ($0.value, $1.name) < ($1.value, $0.name) }) else {
            return PocketRecord(kind: .bestPass, detail: passes.isEmpty ? "Add a pass in Settings to compare passes."
                                                                        : "Log a visit to see which pass earns the most.")
        }
        return PocketRecord(kind: .bestPass, money: best.value, detail: "\(best.name), this pass year, estimated")
    }

    // MARK: Text

    static func dayText(_ day: Date) -> String { formatted(day, .dateTime.month(.abbreviated).day().year()) }
    static func monthText(_ day: Date) -> String { formatted(day, .dateTime.month(.wide).year()) }
    static func formatted(_ date: Date, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = PocketMath.calendar.timeZone
        return date.formatted(style)
    }
}

// MARK: - Year over year

/// This year so far against last year up to the same date, so January isn't compared with a full year.
struct PocketYearComparison: Equatable {
    let year: Int
    let current: PocketTotals
    let previous: PocketTotals

    /// False when last year has nothing logged by this date: there's nothing fair to compare with
    var hasPrevious: Bool { previous.entries > 0 }

    static func build(ledger: PocketLedger, now: Date = .now) -> PocketYearComparison {
        let calendar = PocketMath.calendar
        let year = PocketMath.year(now)
        let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
        let lastStart = calendar.date(byAdding: .year, value: -1, to: start) ?? start
        // Through the end of today, and of the same day last year
        let end = calendar.date(byAdding: .day, value: 1, to: PocketMath.day(now)) ?? now
        let lastEnd = calendar.date(byAdding: .year, value: -1, to: end) ?? end
        return PocketYearComparison(year: year, current: ledger.filtered(from: start, to: end).totals,
                                    previous: ledger.filtered(from: lastStart, to: lastEnd).totals)
    }
}

// MARK: - Chart data

enum PocketCharts {
    struct Point: Identifiable, Equatable {
        let date: Date
        let value: Double
        var id: Date { date }
    }
    struct Month: Identifiable, Equatable {
        let id: Date
        let totals: PocketTotals
    }
    struct Slice: Identifiable, Equatable {
        let category: String
        let amount: Double
        let count: Int
        var id: String { category }
    }

    /// Running value over a pass year, one point per day that added something, starting from zero
    static func cumulativeValue(ledger: PocketLedger, from start: Date? = nil, now: Date = .now) -> [Point] {
        let days = ledger.days().values.filter { $0.totals.value > 0 && $0.id <= now }.sorted { $0.id < $1.id }
        guard let first = days.first else { return [] }
        let origin = start.map(PocketMath.day) ?? first.id
        var running = 0.0
        var points = origin < first.id ? [Point(date: origin, value: 0)] : []
        for day in days {
            running += day.totals.value
            points.append(Point(date: day.id, value: running))
        }
        return points
    }

    /// The last `count` months, empty ones included, oldest first
    static func months(ledger: PocketLedger, count: Int = 12, now: Date = .now) -> [Month] {
        var byMonth: [Date: PocketTotals] = [:]
        for day in ledger.days().values {
            let month = PocketMath.month(day.id)
            byMonth[month] = (byMonth[month] ?? PocketTotals()) + day.totals
        }
        let current = PocketMath.month(now)
        return (0..<count).reversed().map { back in
            let month = PocketCalendarModel.shift(current, by: -back)
            return Month(id: month, totals: byMonth[month] ?? PocketTotals())
        }
    }

    static func categories(ledger: PocketLedger) -> [Slice] {
        Dictionary(grouping: ledger.purchases, by: \.category)
            .map { Slice(category: $0.key.isEmpty ? "Other" : $0.key, amount: $0.value.reduce(0) { $0 + $1.amount }, count: $0.value.count) }
            .sorted { ($0.amount, $1.category) > ($1.amount, $0.category) }
    }
}

// MARK: - Pass progress

/// How far a pass has paid for itself in its current year. Everything here is an estimate except
/// the cost: tickets at gate price, parking at posted price, discounts at today's rates.
struct PocketRecovery: Equatable {
    let totals: PocketTotals
    let cost: Double

    var value: Double { totals.value }
    /// nil without a cost: there's nothing to recover
    var fraction: Double? { cost > 0 ? value / cost : nil }
    var remaining: Double { max(0, cost - value) }
    var isPaidOff: Bool { cost > 0 && value >= cost }

    /// How much of the pass year has gone by, 0…1. Needs both ends; passes run twelve months when
    /// the start isn't on record.
    static func yearElapsed(start: Date?, expiry: Date?, now: Date = .now) -> Double? {
        guard let expiry else { return nil }
        let begin = start ?? PocketMath.calendar.date(byAdding: .year, value: -1, to: expiry) ?? expiry
        guard expiry > begin else { return nil }
        return min(1, max(0, now.timeIntervalSince(begin) / expiry.timeIntervalSince(begin)))
    }

    /// Whole Orlando days until the pass runs out; negative once it has
    static func daysLeft(expiry: Date, now: Date = .now) -> Int {
        PocketMath.calendar.dateComponents([.day], from: PocketMath.day(now), to: PocketMath.day(expiry)).day ?? 0
    }

    static func countdown(expiry: Date?, now: Date = .now) -> String {
        guard let expiry else { return "No expiry date set" }
        let days = daysLeft(expiry: expiry, now: now)
        switch days {
        case ..<0:  return "Expired"
        case 0:     return "Expires today"
        case 1:     return "1 day left"
        default:    return "\(days) days left"
        }
    }
}
