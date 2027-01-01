import Foundation

/// Which discount a pass usually gets, where. One place for the rules the purchase form, the
/// location picker and the ledger all use. These are the *usual* rates, so anything worked out
/// from them is a suggestion until it's checked against the receipt.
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

    /// Does a place usually take the pass discount? nil = it isn't on the app's lists, so ask.
    ///
    /// Universal: everywhere Universal runs, including CityWalk. Disney food: table service and
    /// character dining only. Disney merchandise: every listed shop. SeaWorld publishes no list of
    /// exceptions, so only its outside brands are left out.
    static func isEligible(location: String, park: String, category: String, resort: String) -> Bool? {
        guard !location.isEmpty else { return nil }
        if location == outdoorCart { return false }
        switch ParkGroup(rawValue: resort) {
        case .universal:
            return true
        case .seaworld:
            return !["Chick-fil-A", "Rita's Italian Ice", "Build-A-Bear Workshop"].contains(location)
        case .disney:
            if category == SpendCategory.merchandise { return true }
            guard category == SpendCategory.food else { return false }
            guard let seed = allSeedRestaurants.first(where: {
                $0.name == location && $0.resort == resort && (park.isEmpty || $0.park == park)
            }) else { return nil }
            return seed.category == "Table Service" || seed.category == "Character Dining"
        case nil:
            return false
        }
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
    static func suggestion(resort: ParkGroup, tierRaw: String, category: String, location: String, park: String) -> DiscountSuggestion {
        let tier = PassDetails.tierName(tierRaw, resort: resort)
        guard !tierRaw.isEmpty, tierRaw != "None" else { return DiscountSuggestion(rate: 0, reason: "No pass set up here") }
        let usual = rate(resort: resort, tierRaw: tierRaw, category: category)
        guard usual > 0 else {
            return DiscountSuggestion(rate: 0, reason: "No usual \(tier) discount on this — enter one if your receipt shows it")
        }
        let percent = Money.percent(usual)
        switch isEligible(location: location, park: park, category: category, resort: resort.rawValue) {
        case true?:
            return DiscountSuggestion(rate: usual, reason: "\(tier) usually gets \(percent) here")
        case false?:
            return DiscountSuggestion(rate: 0, reason: "The pass discount usually doesn't apply here")
        case nil:
            // Most Disney meals are quick service, which has no discount, so don't assume one
            if resort == .disney, category == SpendCategory.food {
                return DiscountSuggestion(rate: 0, reason: "\(percent) at most table-service restaurants — pick the restaurant or the percentage")
            }
            return DiscountSuggestion(rate: usual, reason: "\(tier) usually gets \(percent) — some places don't take it")
        }
    }
}
