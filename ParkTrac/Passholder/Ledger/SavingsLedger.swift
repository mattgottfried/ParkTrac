import Foundation

// MARK: - Categories

/// What a saving was on. Spending categories (`PurchaseLog.category`) map onto these.
enum SavingsCategory: String, CaseIterable, Codable, Identifiable {
    case admission = "Admission"
    case parking = "Parking"
    case dining = "Dining"
    case merchandise = "Merchandise"
    case hotels = "Hotels"
    case entertainment = "Entertainment"
    case specialEvents = "Special Events"
    case other = "Other"

    var id: String { rawValue }

    /// `PurchaseLog.category` strings are persisted; unknown ones (the return-pass names, older
    /// resorts' categories) count as Other.
    init(spending category: String) {
        switch category {
        case SpendCategory.food:         self = .dining
        case SpendCategory.merchandise:  self = .merchandise
        case SpendCategory.tickets:      self = .admission
        case SpendCategory.parking:      self = .parking
        case SpendCategory.hotel:        self = .hotels
        case SpendCategory.experience:   self = .entertainment
        case SpendCategory.specialEvent: self = .specialEvents
        default:                         self = .other
        }
    }
}

/// Strings stored in `PurchaseLog.category`. The first three and "Other" are from before the
/// passholder refresh — never rename them.
enum SpendCategory {
    static let food = "Food"
    static let merchandise = "Merchandise"
    static let tickets = "Tickets"
    static let other = "Other"
    static let parking = "Parking"
    static let hotel = "Hotel"
    static let experience = "Experience"
    static let specialEvent = "Special Event"
    /// A benefit with nothing paid: a free item, a pass perk, a discount logged on its own
    static let perk = "Pass Benefit"
}

// MARK: - Ledger entries

/// One park visit, as the savings math sees it.
struct LedgerVisit: Equatable, Identifiable {
    let id: String
    let date: Date
    let resort: String
    var park: String = ""
    /// What one ticket would have cost; each holder is credited this much. 0 = not counted.
    let admission: Decimal
    var admissionMethod: AdmissionMethod = .legacy
    let holders: [String]
    /// Per vehicle
    var parking: Decimal = 0
    /// One holder per vehicle
    var parkingHolders: [String] = []
    var title: String = ""
}

struct LedgerPurchase: Equatable, Identifiable {
    let id: String
    let date: Date
    let resort: String
    var park: String = ""
    /// `PurchaseLog.category`
    let category: String
    /// What was paid in all, with tax and tip. Negative for a refund.
    let paid: Decimal
    /// The discount saved with the purchase (negative for a refund); nil for older records
    var discount: Decimal? = nil
    var basis: DiscountBasis = .legacy
    /// Older records: "AP Discount Eligible"
    var isEligible: Bool = false
    /// The part of `paid` that never earns a discount: tax, tip and other items (negative for a refund)
    var extras: Decimal = 0
    let holder: String
    var title: String = ""
}

/// One pass for one person at one resort, over one pass year.
struct LedgerPass: Equatable, Identifiable, Hashable {
    let id: String
    let resort: String
    let holder: String
    var tierRaw: String = ""
    var tierName: String = ""
    /// 0 = no price entered
    let cost: Decimal
    /// nil = since the first thing ever logged (no renewal history yet)
    var start: Date? = nil
    /// Set once the pass year is closed by a renewal or upgrade; the day itself belongs to the next one
    var end: Date? = nil
    var expiry: Date? = nil
    var foodRate: Decimal = 0
    var merchRate: Decimal = 0

    var isCurrent: Bool { end == nil }
    var hasPrice: Bool { cost > 0 }

    func covers(_ date: Date) -> Bool {
        if let start, date < start { return false }
        if let end, date >= end { return false }
        return true
    }

    func rate(for category: String) -> Decimal {
        switch category {
        case SpendCategory.food:        return foodRate
        case SpendCategory.merchandise: return merchRate
        default:                        return 0
        }
    }
}

// MARK: - Value lines

/// The smallest piece of value a pass gave: one person's admission, one car's parking, one
/// purchase's discount. Every total is a sum of these, so any figure can be opened up to the
/// transactions behind it and nothing is counted twice.
struct ValueLine: Equatable, Identifiable {
    enum Source: Equatable { case visit, purchase }
    /// Confirmed: a discount you actually received. Estimated: what you would otherwise have paid.
    enum Certainty: Equatable { case confirmed, estimated }

    let id: String
    let sourceId: String
    let source: Source
    let date: Date
    let resort: String
    let park: String
    let holder: String
    let category: SavingsCategory
    let certainty: Certainty
    let amount: Decimal
    let title: String
}

// MARK: - Query

enum SavingsScope: Equatable, Hashable {
    case today
    /// From the start of the first day up to (not including) `end`
    case range(start: Date, end: Date)
    /// Each pass's current year
    case passYear
    /// Closed pass years — one of them, or all
    case pastYears(passId: String?)
    case lifetime
}

struct SavingsQuery: Equatable, Hashable {
    /// nil = every resort
    var resorts: Set<String>? = nil
    /// nil = the whole household
    var holders: Set<String>? = nil
    var scope: SavingsScope = .passYear
    /// Off = leave admission out of the value (the records aren't changed)
    var includeAdmission = true
}

// MARK: - Summary

struct SavingsSummary: Equatable {
    var confirmedDiscounts: Decimal = 0
    var estimatedAdmission: Decimal = 0
    var estimatedParking: Decimal = 0
    /// Discounts worked out from the usual rate, not confirmed
    var estimatedDiscounts: Decimal = 0
    var byCategory: [SavingsCategory: Decimal] = [:]
    var byResort: [String: Decimal] = [:]

    /// What was spent on purchases in this scope
    var spent: Decimal = 0
    /// Days at a resort (two parks in a day is one visit)
    var visits = 0

    /// Passes this scope is measured against. Empty for today, a trip or a custom range, where a
    /// whole pass price doesn't apply.
    var passes: [LedgerPass] = []
    /// Value in `totalValue` from a resort or person with none of these passes, such as a discount
    /// at a resort whose pass you've removed. No pass price covers it, so net leaves it out.
    var valueWithoutPass: Decimal = 0
    /// `visits` made on these passes, when some weren't
    var visitsOnPasses: Int?
    var breakEvenDate: Date?
    var visitsToBreakEven: Int?
    var projectedAnnual: Decimal?
    var nextExpiry: Date?

    var estimatedBenefits: Decimal { estimatedAdmission + estimatedParking + estimatedDiscounts }
    var totalValue: Decimal { confirmedDiscounts + estimatedBenefits }

    var passesMissingPrice: [LedgerPass] { passes.filter { !$0.hasPrice } }
    /// nil when no pass applies, or a price is missing — a partial cost would overstate the savings
    var passCost: Decimal? {
        guard !passes.isEmpty, passesMissingPrice.isEmpty else { return nil }
        return passes.sum(\.cost)
    }
    /// What the passes in view gave, to set against what they cost
    var passValue: Decimal { totalValue - valueWithoutPass }
    var netValue: Decimal? { passCost.map { passValue - $0 } }
    /// 1 = paid for itself
    var recovered: Double? {
        passCost.map { Money.double(passValue) / Money.double($0) }
    }
    var hasPaidOff: Bool { (netValue ?? -1) >= 0 }
    var costPerVisit: Decimal? {
        let visits = visitsOnPasses ?? visits
        guard let passCost, visits > 0 else { return nil }
        return Money.round(passCost / Decimal(visits))
    }
    var averagePerVisit: Decimal? {
        visits > 0 ? Money.round(totalValue / Decimal(visits)) : nil
    }
}

// MARK: - Book

/// Every visit, purchase and pass, plus the math over them. Pure: build it from saved records
/// (`SavingsBook.init(visits:…)` in `LedgerMapping.swift`) and ask it questions.
struct SavingsBook: Equatable {
    var visits: [LedgerVisit] = []
    var purchases: [LedgerPurchase] = []
    var passes: [LedgerPass] = []
    var calendar: Calendar = .current

    /// Enough visits and days to extrapolate from without being misleading
    static let minimumProjectionVisits = 3
    static let minimumProjectionDays = 30
    static let minimumBreakEvenVisits = 2

    // MARK: Passes

    /// The pass someone held at a resort on a date. Before their first recorded pass year, the
    /// earliest one stands in.
    func pass(resort: String, holder: String, on date: Date) -> LedgerPass? {
        let held = passes.filter { $0.resort == resort && $0.holder == holder }
        return held.first { $0.covers(date) }
            ?? held.filter { $0.start.map { date < $0 } ?? false }.min { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    /// The first thing logged for someone at a resort: a visit or a purchase, whichever came first.
    func firstLogged(resort: String, holder: String) -> Date? {
        let visited = visits.lazy.filter { $0.resort == resort && $0.holders.contains(holder) }.map(\.date).min()
        let bought = purchases.lazy.filter { $0.resort == resort && $0.holder == holder }.map(\.date).min()
        return [visited, bought].compactMap { $0 }.min()
    }

    /// Starts each person's first closed pass year at the first thing they logged. A year closed
    /// before purchases counted began at the first visit, which left anything bought earlier in
    /// the lifetime total but in no pass year.
    mutating func startFirstYearsAtFirstEntry() {
        struct Key: Hashable { let resort: String; let holder: String }
        var first: [Key: Int] = [:]
        for (index, pass) in passes.enumerated() where !pass.isCurrent {
            guard let start = pass.start else { continue }
            let key = Key(resort: pass.resort, holder: pass.holder)
            if let other = first[key], let otherStart = passes[other].start, otherStart <= start { continue }
            first[key] = index
        }
        for (key, index) in first {
            guard let logged = firstLogged(resort: key.resort, holder: key.holder), let start = passes[index].start, logged < start else { continue }
            passes[index].start = logged
        }
    }

    func currentPasses(_ query: SavingsQuery = SavingsQuery()) -> [LedgerPass] {
        passes.filter { $0.isCurrent && matches(resort: $0.resort, holder: $0.holder, query) }
    }

    func closedPasses(_ query: SavingsQuery = SavingsQuery()) -> [LedgerPass] {
        passes.filter { !$0.isCurrent && matches(resort: $0.resort, holder: $0.holder, query) }
            .sorted { ($0.end ?? .distantPast) > ($1.end ?? .distantPast) }
    }

    // MARK: Value

    /// What a purchase's discount was worth, and how sure that is. Older records have none saved,
    /// so it's worked out from the pass held on that date — not today's pass.
    func discount(of purchase: LedgerPurchase) -> (amount: Decimal, certainty: ValueLine.Certainty) {
        switch purchase.basis {
        case .none:      return (0, .confirmed)
        case .confirmed: return (purchase.discount ?? 0, .confirmed)
        case .suggested: return (purchase.discount ?? 0, .estimated)
        case .legacy:
            guard purchase.isEligible else { return (0, .estimated) }
            let rate = pass(resort: purchase.resort, holder: purchase.holder, on: purchase.date)?.rate(for: purchase.category) ?? 0
            return (DiscountMath.discount(fromPaid: purchase.paid, rate: rate), .estimated)
        }
    }

    /// Every piece of value, oldest first, before any scope or filter.
    func valueLines() -> [ValueLine] {
        var lines: [ValueLine] = []
        for visit in visits {
            if visit.admission != 0 {
                for holder in visit.holders {
                    lines.append(ValueLine(id: "\(visit.id)|admission|\(holder)", sourceId: visit.id, source: .visit,
                                           date: visit.date, resort: visit.resort, park: visit.park, holder: holder,
                                           category: .admission, certainty: .estimated, amount: visit.admission,
                                           title: visit.title))
                }
            }
            if visit.parking != 0 {
                for holder in visit.parkingHolders {
                    lines.append(ValueLine(id: "\(visit.id)|parking|\(holder)", sourceId: visit.id, source: .visit,
                                           date: visit.date, resort: visit.resort, park: visit.park, holder: holder,
                                           category: .parking, certainty: .estimated, amount: visit.parking,
                                           title: visit.title))
                }
            }
        }
        for purchase in purchases {
            let value = discount(of: purchase)
            guard value.amount != 0 else { continue }
            lines.append(ValueLine(id: "\(purchase.id)|discount", sourceId: purchase.id, source: .purchase,
                                   date: purchase.date, resort: purchase.resort, park: purchase.park,
                                   holder: purchase.holder, category: SavingsCategory(spending: purchase.category),
                                   certainty: value.certainty, amount: value.amount, title: purchase.title))
        }
        return lines.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// The value behind a query's totals, oldest first.
    func valueLines(_ query: SavingsQuery, now: Date) -> [ValueLine] {
        valueLines().filter { line in
            guard query.includeAdmission || line.category != .admission || line.source == .purchase else { return false }
            return matches(resort: line.resort, holder: line.holder, query)
                && isInScope(line.date, resort: line.resort, holder: line.holder, query.scope, now: now)
        }
    }

    /// The purchases behind a query's spending total. Household totals count each once.
    func purchases(_ query: SavingsQuery, now: Date) -> [LedgerPurchase] {
        purchases.filter {
            matches(resort: $0.resort, holder: $0.holder, query)
                && isInScope($0.date, resort: $0.resort, holder: $0.holder, query.scope, now: now)
        }
    }

    /// Visits someone in the query went on.
    func visits(_ query: SavingsQuery, now: Date) -> [LedgerVisit] {
        visits.filter { visit in
            visit.holders.contains {
                matches(resort: visit.resort, holder: $0, query)
                    && isInScope(visit.date, resort: visit.resort, holder: $0, query.scope, now: now)
            }
        }
    }

    /// Days at a resort: two parks in a day, or two people on the same day, is one visit.
    func visitDays(_ visits: [LedgerVisit]) -> Int {
        Set(visits.map { DayKey(resort: $0.resort, day: calendar.startOfDay(for: $0.date)) }).count
    }

    // MARK: Summary

    func summary(_ query: SavingsQuery, now: Date = .now) -> SavingsSummary {
        let lines = valueLines(query, now: now)
        var result = SavingsSummary()
        for line in lines {
            switch (line.certainty, line.source, line.category) {
            case (.confirmed, _, _):              result.confirmedDiscounts += line.amount
            case (.estimated, _, .parking):       result.estimatedParking += line.amount
            case (.estimated, .visit, _):         result.estimatedAdmission += line.amount
            case (.estimated, .purchase, _):      result.estimatedDiscounts += line.amount
            }
            result.byCategory[line.category, default: 0] += line.amount
            result.byResort[line.resort, default: 0] += line.amount
        }
        result.spent = purchases(query, now: now).sum(\.paid)
        let visits = visits(query, now: now)
        result.visits = visitDays(visits)
        result.passes = applicablePasses(query)

        guard !result.passes.isEmpty else { return result }
        func hasPass(_ resort: String, _ holder: String) -> Bool {
            result.passes.contains { $0.resort == resort && $0.holder == holder }
        }
        let passLines = lines.filter { hasPass($0.resort, $0.holder) }
        let passVisits = visits.filter { visit in visit.holders.contains { hasPass(visit.resort, $0) } }
        let passVisitDays = visitDays(passVisits)
        result.valueWithoutPass = result.totalValue - passLines.sum(\.amount)
        if passVisitDays != result.visits { result.visitsOnPasses = passVisitDays }

        if let cost = result.passCost {
            result.breakEvenDate = Self.breakEvenDate(lines: passLines, cost: cost)
            result.visitsToBreakEven = Self.visitsToBreakEven(cost: cost, value: result.passValue, visits: passVisitDays)
        }
        if query.scope == .passYear {
            result.nextExpiry = result.passes.compactMap(\.expiry).filter { $0 >= calendar.startOfDay(for: now) }.min()
            if passVisitDays >= Self.minimumProjectionVisits {
                result.projectedAnnual = projection(lines: passLines, visits: passVisits, passes: result.passes, now: now)
            }
        }
        return result
    }

    /// The pass prices a scope is measured against.
    private func applicablePasses(_ query: SavingsQuery) -> [LedgerPass] {
        switch query.scope {
        case .today, .range: return []
        case .passYear: return currentPasses(query)
        case .pastYears(let id):
            let closed = closedPasses(query)
            guard let id else { return closed }
            return closed.filter { $0.id == id }
        case .lifetime: return passes.filter { matches(resort: $0.resort, holder: $0.holder, query) }
        }
    }

    /// The day the running total last rose to the pass price. nil while it's still below — a
    /// refund can take a pass back under.
    static func breakEvenDate(lines: [ValueLine], cost: Decimal) -> Date? {
        guard cost > 0 else { return nil }
        var total: Decimal = 0
        var reached: Date?
        for line in lines {
            let before = total
            total += line.amount
            if before < cost, total >= cost { reached = line.date }
        }
        return total >= cost ? reached : nil
    }

    /// Visits still needed at the average value so far. nil once paid off, or with too few visits.
    static func visitsToBreakEven(cost: Decimal, value: Decimal, visits: Int) -> Int? {
        guard value > 0, value < cost, visits >= minimumBreakEvenVisits else { return nil }
        let perVisit = Money.double(value) / Double(visits)
        return Int((Money.double(cost - value) / perVisit).rounded(.up))
    }

    /// This pass year's value at the pace so far, over a full year. Each pass is worked out from
    /// its own start and added up: a pass that started last month would look far too slow spread
    /// over the days since the household's first one. nil while any pass with value is too new to
    /// say, since leaving it out would understate the total.
    private func projection(lines: [ValueLine], visits: [LedgerVisit], passes: [LedgerPass], now: Date) -> Decimal? {
        var total: Decimal = 0
        for pass in passes {
            let own = lines.filter { $0.resort == pass.resort && $0.holder == pass.holder }
            let value = own.sum(\.amount)
            guard value > 0 else { continue }
            let visited = visits.filter { $0.resort == pass.resort && $0.holders.contains(pass.holder) }.map(\.date)
            // A pass year that has a start counts from it; otherwise from the first thing logged
            guard let start = pass.start ?? (own.map(\.date) + visited).min() else { continue }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                               to: calendar.startOfDay(for: now)).day ?? 0
            guard days >= Self.minimumProjectionDays, days <= 366 else { return nil }
            total += value / Decimal(days) * 365
        }
        return total > 0 ? Money.round(total) : nil
    }

    // MARK: Recents

    /// The places bought from lately, newest first, each once — for one-tap repeats.
    func recentPurchases(resort: String, category: String? = nil, limit: Int = 6) -> [LedgerPurchase] {
        var seen = Set<String>()
        var result: [LedgerPurchase] = []
        let matching = purchases
            .filter { $0.resort == resort && $0.paid > 0 && (category == nil || $0.category == category) }
            .sorted { $0.date > $1.date }
        for purchase in matching where seen.insert("\(purchase.category)|\(purchase.park)|\(purchase.title)").inserted {
            result.append(purchase)
            if result.count == limit { break }
        }
        return result
    }

    // MARK: Filters

    private func matches(resort: String, holder: String, _ query: SavingsQuery) -> Bool {
        if let resorts = query.resorts, !resorts.contains(resort) { return false }
        if let holders = query.holders, !holders.contains(holder) { return false }
        return true
    }

    private func isInScope(_ date: Date, resort: String, holder: String, _ scope: SavingsScope, now: Date) -> Bool {
        switch scope {
        case .today:
            return calendar.isDate(date, inSameDayAs: now)
        case .range(let start, let end):
            return date >= start && date < end
        case .lifetime:
            return true
        case .passYear:
            // Everything since the last renewal (all of it, before the first one)
            let lastRenewal = passes.filter { $0.resort == resort && $0.holder == holder }.compactMap(\.end).max()
            return lastRenewal.map { date >= $0 } ?? true
        case .pastYears(let id):
            return passes.contains {
                !$0.isCurrent && $0.resort == resort && $0.holder == holder && $0.covers(date) && (id == nil || $0.id == id)
            }
        }
    }

    private struct DayKey: Hashable {
        let resort: String
        let day: Date
    }
}
