import Foundation

// MARK: - Money and dates

/// Arithmetic and dates shared by the passholder tools (`ParkTrac/Pocket`). Typed amounts are
/// `Decimal`; records already saved as `Double` are only added up and shown to the cent.
enum PocketMath {
    /// Every resort is in Orlando, so a day, month or year starts there wherever the phone is.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar
    }()

    static let largestAmount: Decimal = 999_999

    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func month(_ date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? day(date)
    }

    static func year(_ date: Date) -> Int { calendar.component(.year, from: date) }

    /// A typed amount ("79.99", "$1,234.50", "1.234,50" where that's how amounts are written).
    /// nil when it isn't clearly one: more than two decimals, a misplaced separator, letters, a
    /// minus sign, or more than `largestAmount`. Never guesses — "1,50" in the US isn't 150.
    static func amount(_ text: String, locale: Locale = .current) -> Decimal? {
        var body = text
        for symbol in [locale.currencySymbol, "$"].compactMap({ $0 }) where !symbol.isEmpty {
            body = body.replacingOccurrences(of: symbol, with: "")
        }
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = body.components(separatedBy: locale.decimalSeparator ?? ".")
        guard !body.isEmpty, parts.count <= 2 else { return nil }

        let grouping = locale.groupingSeparator ?? ","
        let groups = grouping.allSatisfy(\.isWhitespace)
            ? parts[0].split(whereSeparator: \.isWhitespace).map(String.init)
            : parts[0].components(separatedBy: grouping)
        if groups.count > 1 {
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let whole = groups.joined()
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 2, !(whole + fraction).isEmpty,
              let wholeDigits = plainDigits(whole), let fractionDigits = plainDigits(fraction),
              let value = Decimal(string: "\(wholeDigits.isEmpty ? "0" : wholeDigits).\(fractionDigits.isEmpty ? "0" : fractionDigits)",
                                  locale: Locale(identifier: "en_US_POSIX")),
              value <= largestAmount else { return nil }
        return value
    }

    /// 0–9, whichever digits the keyboard typed (Arabic and Devanagari pads type their own)
    private static func plainDigits(_ text: String) -> String? {
        var out = ""
        for character in text {
            guard character.unicodeScalars.count == 1,
                  character.unicodeScalars.first?.properties.numericType == .decimal,
                  let digit = character.wholeNumberValue else { return nil }
            out.append(String(digit))
        }
        return out
    }

    /// The same parse for forms whose records are stored as `Double`.
    static func value(_ text: String, locale: Locale = .current) -> Double? {
        amount(text, locale: locale).map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    /// An amount as it would be typed into a field here (no symbol, no grouping): "23.99".
    static func typed(_ value: Decimal, locale: Locale = .current) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(locale))
    }
    static func typed(_ value: Double, locale: Locale = .current) -> String {
        typed(rounded(Decimal(value)), locale: locale)
    }

    /// To the cent, halves up (what a register does).
    static func rounded(_ value: Decimal) -> Decimal {
        var raw = value, out = Decimal.zero
        NSDecimalRound(&out, &raw, 2, .plain)
        return out
    }

    /// What a discount works out to, with tax, tip and excluded items kept apart — they never
    /// change the discount. nil when a number makes no sense.
    static func quote(subtotal: Decimal, percent: Decimal, excluded: Decimal = 0,
                      tax: Decimal = 0, tip: Decimal = 0) -> PocketQuote? {
        guard subtotal > 0, subtotal <= largestAmount, percent >= 0, percent <= 100,
              excluded >= 0, tax >= 0, tip >= 0 else { return nil }
        return PocketQuote(subtotal: subtotal, percent: percent, saved: rounded(subtotal * percent / 100),
                           excluded: excluded, tax: tax, tip: tip)
    }

    /// Saved purchases hold what was paid after the discount, so the discount itself is
    /// paid × rate ÷ (1 − rate) — the same estimate Pass Savings uses.
    static func estimatedDiscount(paid: Double, rate: Double) -> Double {
        rate > 0 && rate < 1 ? paid * rate / (1 - rate) : 0
    }

    static func percent(_ rate: Double) -> Int { Int((rate * 100).rounded()) }

    static let hiddenAmount = "••••"

    static func money(_ value: Double, hidden: Bool = false, whole: Bool = false) -> String {
        if hidden { return hiddenAmount }
        return whole ? value.formatted(.currency(code: "USD").precision(.fractionLength(0)))
                     : value.formatted(.currency(code: "USD"))
    }
    static func money(_ value: Decimal, hidden: Bool = false) -> String {
        hidden ? hiddenAmount : value.formatted(.currency(code: "USD"))
    }
}

struct PocketQuote: Equatable {
    let subtotal: Decimal
    let percent: Decimal
    let saved: Decimal
    let excluded: Decimal
    let tax: Decimal
    let tip: Decimal

    /// What the discounted items cost, before tax
    var paid: Decimal { subtotal - saved }
    var extras: Decimal { excluded + tax + tip }
    var total: Decimal { paid + extras }
}

// MARK: - Pass discounts

/// The standard discount rates of one pass tier, as fractions. 0 = none on file.
struct PocketRates: Equatable {
    var food = 0.0
    var merch = 0.0

    static let none = PocketRates()

    func rate(_ category: String) -> Double {
        switch category {
        case "Food":        return food
        case "Merchandise": return merch
        default:            return 0
        }
    }

    /// Whether `percent` is this pass's own rate for the category. Anything else is a custom rate
    /// and must not be saved as a standard-rate purchase, or later totals would be wrong.
    func isStandard(_ percent: Decimal, for category: String) -> Bool {
        let standard = PocketMath.percent(rate(category))
        return standard > 0 && percent == Decimal(standard)
    }
}

// MARK: - Ledger rows

/// Saved records as plain values, so totals, calendars and records can be worked out (and tested)
/// without a database. `ref` is the record's place in the list it was read from.
struct PocketVisit: Hashable, Identifiable {
    let ref: Int
    let date: Date
    let resort: String
    /// The park, or whatever note was saved with the visit
    let place: String
    /// One person's ticket
    let gate: Double
    /// Everyone whose pass got the ticket value
    var holders: [String]
    /// What one car's parking would have cost
    var parking: Double = 0
    var parkingType = ""
    /// Whose passes parked a car; usually one person
    var parkingHolders = [PassHolders.me]

    var id: Int { ref }
    var gateTotal: Double { gate * Double(holders.count) }
    var parkingTotal: Double { parking * Double(parkingHolders.count) }
    var value: Double { gateTotal + parkingTotal }
}

struct PocketPurchase: Hashable, Identifiable {
    let ref: Int
    let date: Date
    let resort: String
    let category: String
    let place: String
    /// What was paid, after any discount
    let amount: Double
    var eligible = false
    var holder = PassHolders.me
    /// The discount saved with the purchase, when there is one. nil = worked out from today's rate.
    var savedDiscount: Double? = nil
    /// The saved discount came from a receipt
    var isConfirmed = false

    var id: Int { ref }
}

struct PocketRide: Hashable, Identifiable {
    let ref: Int
    let date: Date
    let resort: String
    let name: String
    let park: String
    var rideId = ""

    var id: Int { ref }
}

struct PocketTotals: Equatable {
    /// Days at a resort: two parks there in one day are one visit
    var visits = 0
    var purchases = 0
    var rides = 0
    /// Tickets for everyone credited
    var gate = 0.0
    var parking = 0.0
    /// Saved with the purchase, else estimated from today's standard rates
    var discounts = 0.0
    /// The part of `discounts` checked against a receipt. Everything else in `value` is an estimate.
    var confirmed = 0.0
    var spent = 0.0

    var value: Double { gate + parking + discounts }
    var entries: Int { visits + purchases + rides }

    static func + (a: PocketTotals, b: PocketTotals) -> PocketTotals {
        PocketTotals(visits: a.visits + b.visits, purchases: a.purchases + b.purchases, rides: a.rides + b.rides,
                     gate: a.gate + b.gate, parking: a.parking + b.parking, discounts: a.discounts + b.discounts,
                     confirmed: a.confirmed + b.confirmed, spent: a.spent + b.spent)
    }
}

struct PocketDay: Identifiable, Equatable {
    /// The start of the day in Orlando
    let id: Date
    var visits: [PocketVisit] = []
    var purchases: [PocketPurchase] = []
    var rides: [PocketRide] = []
    var totals = PocketTotals()

    /// Resorts with anything logged, in the app's order
    var resorts: [ParkGroup] {
        let raw = Set(visits.map(\.resort) + purchases.map(\.resort) + rides.map(\.resort))
        return ParkGroup.allCases.filter { raw.contains($0.rawValue) }
    }

    /// Time from the first ride to the last: the only hours the app can know. nil with fewer than two.
    var rideSpan: TimeInterval? {
        guard rides.count > 1, let first = rides.map(\.date).min(), let last = rides.map(\.date).max() else { return nil }
        return last > first ? last.timeIntervalSince(first) : nil
    }
}

// MARK: - Ledger

/// Everything logged, ready to filter and total. Only Orlando resorts the app still covers count;
/// older records from removed resorts stay saved but aren't shown, as everywhere else.
struct PocketLedger: Equatable {
    var visits: [PocketVisit] = []
    var purchases: [PocketPurchase] = []
    var rides: [PocketRide] = []
    /// Discount rates by `rateKey`
    var rates: [String: PocketRates] = [:]

    static func rateKey(resort: String, holder: String) -> String { "\(resort)|\(holder)" }

    var isEmpty: Bool { visits.isEmpty && purchases.isEmpty && rides.isEmpty }

    /// The discount saved with the purchase, else the one its pass most likely gave (0 unless it was
    /// marked eligible).
    func discount(_ purchase: PocketPurchase) -> Double {
        if let saved = purchase.savedDiscount { return saved }
        guard purchase.eligible else { return 0 }
        let rates = rates[Self.rateKey(resort: purchase.resort, holder: purchase.holder)] ?? .none
        return PocketMath.estimatedDiscount(paid: purchase.amount, rate: rates.rate(purchase.category))
    }

    /// One resort, one person's pass, a span of time — any of them nil for all.
    /// With a person, a visit keeps only what that pass was credited: their ticket, and the parking
    /// if their pass covered it. Rides aren't logged per person, so they always stay.
    func filtered(resort: String? = nil, holder: String? = nil, from: Date? = nil, to: Date? = nil) -> PocketLedger {
        func inSpan(_ date: Date) -> Bool {
            (from.map { date >= $0 } ?? true) && (to.map { date < $0 } ?? true)
        }
        func inScope(_ entry: String, _ date: Date) -> Bool { (resort == nil || entry == resort) && inSpan(date) }

        var out = PocketLedger(rates: rates)
        out.visits = visits.compactMap { visit in
            guard inScope(visit.resort, visit.date) else { return nil }
            guard let holder else { return visit }
            var mine = visit
            mine.holders = visit.holders.contains(holder) ? [holder] : []
            mine.parkingHolders = visit.parkingHolders.contains(holder) ? [holder] : []
            return mine.value <= 0 && mine.holders.isEmpty ? nil : mine
        }
        out.purchases = purchases.filter { inScope($0.resort, $0.date) && (holder == nil || $0.holder == holder) }
        out.rides = rides.filter { inScope($0.resort, $0.date) }
        return out
    }

    private struct VisitDay: Hashable {
        let resort: String
        let day: Date
    }

    var totals: PocketTotals {
        PocketTotals(visits: Set(visits.map { VisitDay(resort: $0.resort, day: PocketMath.day($0.date)) }).count,
                     purchases: purchases.count, rides: rides.count,
                     gate: visits.reduce(0) { $0 + $1.gateTotal },
                     parking: visits.reduce(0) { $0 + $1.parkingTotal },
                     discounts: purchases.reduce(0) { $0 + discount($1) },
                     confirmed: purchases.reduce(0) { $0 + ($1.isConfirmed ? discount($1) : 0) },
                     spent: purchases.reduce(0) { $0 + $1.amount })
    }

    /// Grouped by Orlando day. A day counts if anything at all was logged, visit or not.
    func days() -> [Date: PocketDay] {
        var out: [Date: PocketDay] = [:]
        for visit in visits {
            let day = PocketMath.day(visit.date)
            out[day, default: PocketDay(id: day)].visits.append(visit)
        }
        for purchase in purchases {
            let day = PocketMath.day(purchase.date)
            out[day, default: PocketDay(id: day)].purchases.append(purchase)
        }
        for ride in rides {
            let day = PocketMath.day(ride.date)
            out[day, default: PocketDay(id: day)].rides.append(ride)
        }
        for (key, day) in out {
            out[key]?.totals = PocketLedger(visits: day.visits, purchases: day.purchases, rides: day.rides, rates: rates).totals
        }
        return out
    }
}
