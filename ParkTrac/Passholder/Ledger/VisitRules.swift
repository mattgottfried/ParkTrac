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

// MARK: - What gets saved

/// One record a visit form will save.
struct PlannedVisit: Equatable {
    let holders: [String]
    /// Per person
    let admission: Decimal
    let method: AdmissionMethod
    /// Per vehicle
    let parking: Decimal
    let parkingHolders: [String]

    var total: Decimal {
        admission * Decimal(holders.count) + parking * Decimal(parkingHolders.count)
    }
}

extension VisitRules {
    /// The records a visit form turns into: one normally, two when only some of the party already
    /// has admission counted today (one record holds one admission value for everyone on it).
    /// Parking goes on the first record, so it's only counted once.
    static func plan(holders: [String], admission: Decimal, method: AdmissionMethod, parking: Decimal,
                     parkingHolders: [String], check: Check, countHopAdmission: Bool) -> [PlannedVisit] {
        let parkingHolders = parking > 0 ? parkingHolders : []
        guard case .parkHop(let already, _) = check, !countHopAdmission else {
            return [PlannedVisit(holders: holders, admission: admission, method: method,
                                 parking: parking, parkingHolders: parkingHolders)]
        }
        let (counted, hopping) = split(holders: holders, alreadyCounted: already)
        var plan: [PlannedVisit] = []
        if !counted.isEmpty {
            plan.append(PlannedVisit(holders: counted, admission: admission, method: method,
                                     parking: parking, parkingHolders: parkingHolders))
        }
        if !hopping.isEmpty {
            plan.append(PlannedVisit(holders: hopping, admission: 0, method: .excluded,
                                     parking: plan.isEmpty ? parking : 0,
                                     parkingHolders: plan.isEmpty ? parkingHolders : []))
        }
        return plan
    }
}

// MARK: - Suggested park

/// Which park a new visit or purchase is probably at, from what the app already knows. Each
/// input is optional: no location permission or connection is ever needed.
enum ParkSuggestion {
    static func pick(near: String?, lastLoggedToday: String?, focused: String?, reserved: String?, lastVisited: String?) -> String? {
        [near, lastLoggedToday, focused, reserved, lastVisited].compactMap { $0 }.first { !$0.isEmpty }
    }
}
