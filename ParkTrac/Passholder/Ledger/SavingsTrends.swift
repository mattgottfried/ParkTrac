import Foundation

// MARK: - Chart series

/// One calendar month's figures.
struct MonthPoint: Equatable, Identifiable {
    let month: Date
    var value: Decimal = 0
    var spent: Decimal = 0
    var visits = 0
    var id: Date { month }
}

/// The running total at the end of a day.
struct CumulativePoint: Equatable, Identifiable {
    let day: Date
    let total: Decimal
    var id: Date { day }
}

/// One pass year's result, for comparing years and passes.
struct PassYearResult: Equatable, Identifiable {
    let pass: LedgerPass
    let summary: SavingsSummary
    var id: String { pass.id }
}

extension SavingsBook {
    /// Month by month, oldest first, with quiet months included so a chart keeps its shape.
    func months(_ query: SavingsQuery, now: Date = .now) -> [MonthPoint] {
        func month(_ date: Date) -> Date {
            calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
        }
        var points: [Date: MonthPoint] = [:]
        func update(_ date: Date, _ change: (inout MonthPoint) -> Void) {
            let key = month(date)
            var point = points[key] ?? MonthPoint(month: key)
            change(&point)
            points[key] = point
        }
        for line in valueLines(query, now: now) { update(line.date) { $0.value += line.amount } }
        for purchase in purchases(query, now: now) { update(purchase.date) { $0.spent += purchase.paid } }
        for (key, visits) in Dictionary(grouping: visits(query, now: now), by: { month($0.date) }) {
            update(key) { $0.visits = visitDays(visits) }
        }
        guard let first = points.keys.min(), let last = points.keys.max() else { return [] }
        var result: [MonthPoint] = []
        var cursor = first
        while cursor <= last {
            result.append(points[cursor] ?? MonthPoint(month: cursor))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return result
    }

    /// Running total of value, one point per day something was logged.
    func cumulative(_ query: SavingsQuery, now: Date = .now) -> [CumulativePoint] {
        var total: Decimal = 0
        var points: [CumulativePoint] = []
        for line in valueLines(query, now: now) {
            total += line.amount
            let day = calendar.startOfDay(for: line.date)
            if points.last?.day == day { points.removeLast() }
            points.append(CumulativePoint(day: day, total: total))
        }
        return points
    }

    /// Every pass year for the query's resorts and people, oldest first. The current one is last.
    func passYears(_ query: SavingsQuery, now: Date = .now) -> [PassYearResult] {
        passes
            .filter { pass in
                (query.resorts?.contains(pass.resort) ?? true) && (query.holders?.contains(pass.holder) ?? true)
            }
            .sorted { ($0.end ?? .distantFuture, $0.id) < ($1.end ?? .distantFuture, $1.id) }
            .map { pass in
                let scope: SavingsScope = pass.isCurrent ? .passYear : .pastYears(passId: pass.id)
                let one = SavingsQuery(resorts: [pass.resort], holders: [pass.holder], scope: scope,
                                       includeAdmission: query.includeAdmission)
                return PassYearResult(pass: pass, summary: summary(one, now: now))
            }
    }

    /// Value and spending on one day.
    func day(_ date: Date, resorts: Set<String>? = nil, holders: Set<String>? = nil) -> SavingsSummary {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return summary(SavingsQuery(resorts: resorts, holders: holders, scope: .range(start: start, end: end)), now: date)
    }

    /// Days where the same person has more than one full admission at a resort — allowed (a second
    /// ticket can be real), but worth a look, since a park hop is usually one ticket.
    func doubleAdmissionDays() -> [(resort: String, day: Date, holder: String, visitIds: [String])] {
        struct Key: Hashable { let resort: String; let day: Date; let holder: String }
        var groups: [Key: [String]] = [:]
        for visit in visits where visit.admission > 0 {
            for holder in visit.holders {
                groups[Key(resort: visit.resort, day: calendar.startOfDay(for: visit.date), holder: holder), default: []]
                    .append(visit.id)
            }
        }
        return groups.filter { $0.value.count > 1 }
            .map { (resort: $0.key.resort, day: $0.key.day, holder: $0.key.holder, visitIds: $0.value) }
            .sorted { $0.day > $1.day }
    }
}

// MARK: - Milestones

/// Moments worth marking, each with the day it happened. Worked out from the records, so a
/// correction can move or undo one.
struct SavingsMilestone: Equatable, Identifiable {
    enum Kind: Equatable, Hashable {
        case firstVisit
        case visits(Int)
        case saved(Int)
        case breakEven(passName: String)
        case anniversary(years: Int)
    }
    let kind: Kind
    let date: Date

    var id: String {
        switch kind {
        case .firstVisit:           return "first-visit"
        case .visits(let count):    return "visits-\(count)"
        case .saved(let amount):    return "saved-\(amount)"
        case .breakEven(let name):  return "break-even-\(name)-\(Int(date.timeIntervalSince1970 / 86_400))"
        case .anniversary(let n):   return "anniversary-\(n)"
        }
    }

    static let visitMarks = [10, 25, 50, 100]
    static let savedMarks = [500, 1_000, 2_500, 5_000, 10_000]
}

extension SavingsBook {
    /// Every milestone reached by `now`, newest first.
    func milestones(now: Date = .now) -> [SavingsMilestone] {
        var result: [SavingsMilestone] = []

        // Visit days in order, across resorts
        struct VisitDay: Hashable { let resort: String; let day: Date }
        let days = Set(visits.filter { $0.date <= now }
            .map { VisitDay(resort: $0.resort, day: calendar.startOfDay(for: $0.date)) })
            .map(\.day).sorted()
        if let first = days.first {
            result.append(SavingsMilestone(kind: .firstVisit, date: first))
            let years = calendar.dateComponents([.year], from: first, to: now).year ?? 0
            if years >= 1, let date = calendar.date(byAdding: .year, value: years, to: first) {
                result.append(SavingsMilestone(kind: .anniversary(years: years), date: date))
            }
        }
        for mark in SavingsMilestone.visitMarks where days.count >= mark {
            result.append(SavingsMilestone(kind: .visits(mark), date: days[mark - 1]))
        }

        // Lifetime value
        let lines = valueLines(SavingsQuery(scope: .lifetime), now: now)
        for mark in SavingsMilestone.savedMarks {
            if let date = Self.breakEvenDate(lines: lines, cost: Decimal(mark)) {
                result.append(SavingsMilestone(kind: .saved(mark), date: date))
            }
        }

        // Each pass year that paid for itself
        for year in passYears(SavingsQuery(), now: now) {
            if let date = year.summary.breakEvenDate {
                result.append(SavingsMilestone(kind: .breakEven(passName: year.pass.tierName), date: date))
            }
        }
        return result.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }
}
