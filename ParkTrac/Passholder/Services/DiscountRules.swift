import Foundation

/// Which discount a pass gets, where. One place for the rules the purchase form, the location
/// picker and the ledger all use. `rate` is a pass's *usual* rate; `PlaceDiscounts` has what each
/// place really gives. Either way it's a suggestion until it's checked against the receipt.
enum DiscountRules {
    /// 0…1
    static func rate(resort: ParkGroup, tierRaw: String, category: String) -> Decimal {
        let value: Double
        switch (resort, category) {
        case (.disney, SpendCategory.food):
            value = PassDiscountRates.disneyFoodRate(DisneyPassTier(rawValue: tierRaw) ?? .none)
        case (.disney, SpendCategory.merchandise):
            value = PassDiscountRates.disneyMerchRate(DisneyPassTier(rawValue: tierRaw) ?? .none)
        case (.universal, SpendCategory.food):
            value = PassDiscountRates.universalFoodRate(UniversalPassTier(rawValue: tierRaw) ?? .none)
        case (.universal, SpendCategory.merchandise):
            value = PassDiscountRates.universalMerchRate(UniversalPassTier(rawValue: tierRaw) ?? .none)
        case (.seaworld, SpendCategory.food):
            value = PassDiscountRates.seaworldFoodRate(SeaWorldPassTier(rawValue: tierRaw) ?? .none)
        case (.seaworld, SpendCategory.merchandise):
            value = PassDiscountRates.seaworldMerchRate(SeaWorldPassTier(rawValue: tierRaw) ?? .none)
        default:
            return 0
        }
        // To a tenth of a percent, so 0.15 is exactly 15%
        return Decimal(Int((value * 1000).rounded())) / 1000
    }

    /// Does a place take the pass discount? nil = the parks' lists don't say, so ask.
    /// Place by place at Disney and Universal (`PlaceDiscounts`). SeaWorld publishes no list, so
    /// only its outside brands are left out, and Discovery Cove, where it shows no such discount.
    static func isEligible(location: String, park: String, category: String, resort: String) -> Bool? {
        guard !location.isEmpty, let group = ParkGroup(rawValue: resort) else { return location.isEmpty ? nil : false }
        guard [SpendCategory.food, SpendCategory.merchandise].contains(category) else { return false }
        if let place = PlaceDiscounts.find(location: location, park: park, category: category, resort: group) { return place.isGiven }
        guard group == .seaworld else { return nil }
        if location == outdoorCart { return false }
        return park.contains("Discovery Cove") ? nil : true
    }

    static let outdoorCart = "Outdoor Cart / Quick Grab"
}

// MARK: - Suggestions

/// The discount a purchase form starts with, and why.
struct DiscountSuggestion: Equatable {
    /// 0…1
    let rate: Decimal
    let reason: String
}

extension DiscountRules {
    static func suggestion(resort: ParkGroup, tierRaw: String, category: String, location: String, park: String,
                           date: Date = .now) -> DiscountSuggestion {
        let tier = PassDetails.tierName(tierRaw, resort: resort)
        guard !tierRaw.isEmpty, tierRaw != "None" else { return DiscountSuggestion(rate: 0, reason: "No pass set up here") }
        if let place = PlaceDiscounts.find(location: location, park: park, category: category, resort: resort) {
            return suggestion(at: place, tier: tier, tierRaw: tierRaw, date: date)
        }
        let usual = rate(resort: resort, tierRaw: tierRaw, category: category)
        let percent = Money.percent(usual)
        let isShop = category == SpendCategory.merchandise
        if !location.isEmpty, isShop || category == SpendCategory.food {
            switch resort {
            case .disney where isShop:
                return DiscountSuggestion(rate: usual, reason: "\(percent) at Disney's own shops, but this one isn't on its list — check your receipt")
            case .disney, .universal:
                return DiscountSuggestion(rate: 0, reason: "Not on \(resort.shortName)'s discount list — enter one if your receipt shows it")
            case .seaworld where location == outdoorCart || park.contains("Discovery Cove"):
                return DiscountSuggestion(rate: 0, reason: "SeaWorld doesn't list a discount here — enter one if your receipt shows it")
            case .seaworld:
                break
            }
        }
        guard usual > 0 else {
            return DiscountSuggestion(rate: 0, reason: "No usual \(tier) discount on this — enter one if your receipt shows it")
        }
        // Most Disney meals are quick service, which has no discount, so don't assume one
        if resort == .disney, !isShop {
            return DiscountSuggestion(rate: 0, reason: "\(percent) at most table-service restaurants — pick the restaurant or the percentage")
        }
        return DiscountSuggestion(rate: usual, reason: "\(tier) usually gets \(percent) — some places don't take it")
    }

    private static func suggestion(at place: PlaceDiscount, tier: String, tierRaw: String, date: Date) -> DiscountSuggestion {
        let rate = place.rate(tierRaw: tierRaw)
        guard rate > 0 else {
            return DiscountSuggestion(rate: 0, reason: place.isGiven ? "\(tier) gets no discount here" : "No pass discount here")
        }
        let percent = Money.percent(rate)
        if let hours = place.hours, !hours.contains(date) {
            return DiscountSuggestion(rate: 0, reason: "\(percent) here only \(hours.label)")
        }
        let terms = [place.hours?.label ?? "", place.limit].filter { !$0.isEmpty }.joined(separator: ", ")
        return DiscountSuggestion(rate: rate, reason: "\(tier) gets \(percent) here" + (terms.isEmpty ? "" : ", \(terms)"))
    }
}
