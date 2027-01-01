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
