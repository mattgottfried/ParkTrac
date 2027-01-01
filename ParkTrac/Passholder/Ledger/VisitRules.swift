import Foundation

// MARK: - What a visit's admission was worth

/// How a visit's admission value was chosen. Stored on `VisitSaving.admissionMethod` — don't rename.
enum AdmissionMethod: String, CaseIterable, Codable, Identifiable {
    /// Logged before this was recorded
    case legacy = ""
    /// That day's single-day price
    case published
    /// A multi-day ticket's price per day
    case multiDay
    /// Your own amount
    case custom
    /// Not counted: a park hop, no pass used, or your choice
    case excluded
    /// No price was known when it was logged
    case unknown

    var id: String { rawValue }
}

/// How you want admission valued at a resort. Used for new visits only: each visit keeps the
/// value it was saved with.
struct AdmissionPreference: Codable, Equatable {
    var method: AdmissionMethod = .published
    /// A multi-day ticket you'd compare with, e.g. $500 over 4 days
    var multiDayTotal: Double = 0
    var multiDayDays: Int = 4
    var customValue: Double = 0

    /// The value for one person's visit, and the method that produced it.
    func value(published: Decimal?) -> (amount: Decimal, method: AdmissionMethod) {
        switch method {
        case .excluded:
            return (0, .excluded)
        case .multiDay where multiDayTotal > 0 && multiDayDays > 0:
            return (Money.round(Money.from(multiDayTotal) / Decimal(multiDayDays)), .multiDay)
        case .custom where customValue > 0:
            return (Money.from(customValue), .custom)
        default:
            guard let published, published > 0 else { return (0, .unknown) }
            return (Money.round(published), .published)
        }
    }
}

// MARK: - Same-day visits

enum VisitRules {
    enum Check: Equatable {
        case new
        /// These people already have admission counted at this resort today, at another park
        case parkHop(holders: [String], visitId: String)
        /// The same park, day and person is already logged
        case duplicate(visitId: String)
    }

    /// What logging this visit would do, given what's already saved.
    static func check(date: Date, resort: String, park: String, holders: [String], existing: [LedgerVisit],
                      excluding: String? = nil, calendar: Calendar = .current) -> Check {
        let sameDay = existing.filter {
            $0.id != excluding && $0.resort == resort && calendar.isDate($0.date, inSameDayAs: date)
                && !Set($0.holders).isDisjoint(with: holders)
        }
        if let match = sameDay.first(where: { isSamePark($0.park, park) }) { return .duplicate(visitId: match.id) }
        let counted = sameDay.filter { $0.admission > 0 }
        guard let first = counted.first else { return .new }
        let already = holders.filter { h in counted.contains { $0.holders.contains(h) } }
        return already.isEmpty ? .new : .parkHop(holders: already, visitId: first.id)
    }

    /// Who still needs admission counted, and who already has it today (a park hop). Saved as two
    /// visits when both are on the trip, since one visit has one admission value for everyone on it.
    static func split(holders: [String], alreadyCounted: [String]) -> (counted: [String], hopping: [String]) {
        (holders.filter { !alreadyCounted.contains($0) }, holders.filter { alreadyCounted.contains($0) })
    }

    /// "Magic Kingdom Park" and "Magic Kingdom" are the same place. Two visits with no park set
    /// count as the same one.
    static func isSamePark(_ a: String, _ b: String) -> Bool {
        let a = key(a), b = key(b)
        if a.isEmpty || b.isEmpty { return a.isEmpty && b.isEmpty }
        return a == b || a.contains(b) || b.contains(a)
    }

    private static func key(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
