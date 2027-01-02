import Foundation

// MARK: - Drafts

/// What a purchase form starts with when it's opened from somewhere that already knows part of the
/// answer (a restaurant, a reservation, the calculator, the same snack as last time). Everything is
/// still shown for review; nothing is saved until Save.
struct PocketPurchaseDraft: Equatable {
    var resort: ParkGroup
    var category = "Food"
    var place = ""
    /// nil = the price has to be typed
    var amount: Decimal? = nil
    /// The calculator's figures behind `amount`
    var quote: PocketQuote? = nil
    var eligible = false
    var holder = PassHolders.me
    var date: Date? = nil
    /// One line above the form saying where the numbers came from
    var hint: String? = nil

    /// Tax, tip and items without the discount. Saved apart, so they never inflate the discount.
    var extras: Decimal { quote?.extras ?? 0 }

    /// Ends the note of that second record
    static let extrasNote = "Tax, tip and full-price items"

    static func at(_ place: PocketPlace, resort: ParkGroup, date: Date? = nil) -> PocketPurchaseDraft {
        PocketPurchaseDraft(resort: resort, category: place.category, place: place.name, eligible: place.eligible, date: date)
    }

    /// The same purchase again, dated now, with last time's price to check
    static func repeating(_ purchase: PocketPurchase) -> PocketPurchaseDraft? {
        guard let resort = ParkGroup(rawValue: purchase.resort) else { return nil }
        let amount = PocketMath.rounded(Decimal(purchase.amount))
        return PocketPurchaseDraft(resort: resort, category: purchase.category, place: purchase.place, amount: amount,
                             eligible: purchase.eligible, holder: purchase.holder,
                             hint: "Last time: \(PocketMath.money(amount)) on \(PocketRecords.dayText(PocketMath.day(purchase.date))). Change the price if it's different today.")
    }

    /// From the calculator. Only the pass's own rate may be saved as eligible: later estimates work
    /// the discount back out from that rate, and a custom one would come out wrong.
    static func quote(_ quote: PocketQuote, resort: ParkGroup, category: String, rates: PocketRates,
                      holder: String = PassHolders.me, place: String = "", placeEligible: Bool = true) -> PocketPurchaseDraft {
        let standard = rates.isStandard(quote.percent, for: category)
        let percent = NSDecimalNumber(decimal: quote.percent).stringValue
        let hint: String
        if standard && placeEligible {
            hint = "\(percent)% off \(PocketMath.money(quote.subtotal)) saved \(PocketMath.money(quote.saved))."
        } else if standard {
            hint = "\(percent)% off \(PocketMath.money(quote.subtotal)). This location isn't marked as giving the pass discount, so check your receipt."
        } else {
            hint = "\(percent)% isn't your pass's standard rate here, so this is saved as spending only and leaves Pass Savings unchanged."
        }
        return PocketPurchaseDraft(resort: resort, category: category, place: place, amount: quote.paid, quote: quote,
                             eligible: standard && placeEligible, holder: holder, hint: hint)
    }
}

/// What the visit form starts with.
struct PocketVisitDraft: Equatable {
    var resort: ParkGroup
    /// Any spelling the app uses ("Disney's Animal Kingdom Theme Park"); matched to the form's list
    var park: String? = nil
    var date: Date? = nil
    /// "Standard", "Valet", … as in `AddVisitSavingSheet.ParkingChoice`
    var parkingType: String? = nil
    /// nil = everyone with a pass here
    var holders: [String]? = nil
    var hint: String? = nil
}

/// A place from the app's own lists, with whether the pass discount is expected there.
struct PocketPlace: Identifiable, Equatable {
    let name: String
    let park: String
    let category: String
    let eligible: Bool
    /// "Table Service", "Quick Service", … for restaurants
    var kind = ""
    var id: String { [category, park, name].joined(separator: "|") }
}

// MARK: - Suggestions

enum PocketSuggestions {
    /// Something bought more than once, ready to log again
    struct Frequent: Identifiable, Equatable {
        let last: PocketPurchase
        let count: Int
        var id: String { "\(last.resort)|\(last.category)|\(last.place)" }
    }

    /// Most bought first, then most recent. Things bought once are left out.
    static func frequent(_ purchases: [PocketPurchase], resort: String, limit: Int = 6) -> [Frequent] {
        Dictionary(grouping: purchases.filter {
            $0.resort == resort && !$0.place.isEmpty && $0.amount > 0 && !$0.place.hasSuffix(PocketPurchaseDraft.extrasNote)
        }) {
            "\($0.category)|\($0.place.lowercased())"
        }
        .values
        .compactMap { group in
            group.count > 1 ? group.max { $0.date < $1.date }.map { Frequent(last: $0, count: group.count) } : nil
        }
        .sorted { ($0.count, $0.last.date) > ($1.count, $1.last.date) }
        .prefix(limit).map { $0 }
    }

    /// Today's visit, when the app can tell you're there and none is saved yet: the park of the
    /// latest ride, else the park you're standing in. A second park on the same day isn't suggested,
    /// because its ticket value would count twice.
    static func visit(today: PocketDay?, resort: ParkGroup, atPark: String?) -> PocketVisitDraft? {
        let visits = today?.visits.filter { $0.resort == resort.rawValue } ?? []
        guard visits.isEmpty else { return nil }
        let lastRide = today?.rides.filter { $0.resort == resort.rawValue }.max { $0.date < $1.date }
        guard let park = lastRide?.park.nonEmpty ?? atPark?.nonEmpty else { return nil }
        // A separate booking, not something a pass covers
        if PocketRecords.park(in: park) == "Discovery Cove" { return nil }
        return PocketVisitDraft(resort: resort, park: park,
                          hint: lastRide == nil ? "You're at \(park) now." : "You logged \(lastRide?.name ?? "a ride") at \(park) today.")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Duplicates

/// Catches the same thing being saved twice. A warning, never a block: two people can buy two
/// identical drinks.
enum PocketDuplicates {
    /// A visit already saved that day at that resort for any of the same people
    static func visit(resort: String, date: Date, holders: [String], in visits: [PocketVisit]) -> PocketVisit? {
        let day = PocketMath.day(date)
        return visits.first {
            $0.resort == resort && PocketMath.day($0.date) == day && !Set($0.holders).isDisjoint(with: holders)
        }
    }

    /// The same price at the same place within ten minutes
    static func purchase(resort: String, category: String, place: String, amount: Double, date: Date,
                         in purchases: [PocketPurchase]) -> PocketPurchase? {
        purchases.first {
            $0.resort == resort && $0.category == category && $0.place == place
                && abs($0.amount - amount) < 0.005 && abs($0.date.timeIntervalSince(date)) < 600
        }
    }
}

// MARK: - Active day

/// Whether you're on a visit right now, and since when. Shown by the bar above the tabs.
struct PocketActiveDay: Equatable {
    enum Start: Equatable {
        case arrived(Date)
        case firstRide(Date)
        var date: Date {
            switch self { case .arrived(let date), .firstRide(let date): return date }
        }
    }

    let park: String?
    let start: Start?
    let totals: PocketTotals
    /// No visit is saved for today yet
    let needsVisit: Bool

    /// You're visiting if today has a visit or a ride at this resort, you said you arrived, or your
    /// location is inside one of its parks. Ending the visit hides it for the rest of the day.
    /// Purchases alone don't count: dinner at Disney Springs isn't a park day.
    static func current(today: PocketDay?, resort: ParkGroup, arrivedAt: Date? = nil, endedOn: Date? = nil,
                        atPark: String? = nil, now: Date = .now) -> PocketActiveDay? {
        let day = PocketMath.day(now)
        if let endedOn, PocketMath.day(endedOn) == day { return nil }
        let arrival = arrivedAt.flatMap { PocketMath.day($0) == day && $0 <= now ? $0 : nil }
        let visits = today?.visits ?? [], rides = today?.rides ?? []
        guard !visits.isEmpty || !rides.isEmpty || arrival != nil || atPark != nil else { return nil }

        let firstRide = rides.map(\.date).filter { $0 <= now }.min()
        let start: Start?
        switch (arrival, firstRide) {
        case let (arrival?, ride?): start = arrival <= ride ? .arrived(arrival) : .firstRide(ride)
        case let (arrival?, nil):   start = .arrived(arrival)
        case let (nil, ride?):      start = .firstRide(ride)
        case (nil, nil):            start = nil
        }
        let latestRidePark = rides.max { $0.date < $1.date }?.park
        let park = atPark ?? latestRidePark ?? visits.last.flatMap { PocketRecords.park(in: $0.place) }
        return PocketActiveDay(park: park, start: start, totals: today?.totals ?? PocketTotals(), needsVisit: visits.isEmpty)
    }

    func elapsedText(now: Date = .now) -> String? {
        guard let start else { return nil }
        let minutes = max(0, Int(now.timeIntervalSince(start.date) / 60))
        let time = minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
        switch start {
        case .arrived:   return "\(time) here"
        case .firstRide: return "\(time) since first ride"
        }
    }
}
