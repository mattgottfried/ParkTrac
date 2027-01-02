import Foundation

struct PocketOffer: Equatable {
    /// 0 = none
    let percent: Int
    let note: String
}

/// Every restaurant and shop the app lists at each resort, with whether the pass discount is expected
/// there. Names come from the Bucket List seeds and the purchase form's location picker.
enum PocketCatalog {
    static let outdoorCart = "Outdoor Cart / Quick Grab"

    static func places(_ resort: ParkGroup) -> [PocketPlace] { all[resort] ?? [] }

    /// Does a place take the pass discount? nil = the parks' lists don't say, so ask.
    static func isEligible(location: String, park: String, category: String, resort: String) -> Bool? {
        DiscountRules.isEligible(location: location, park: park, category: category, resort: resort)
    }

    /// What a pass gets at a place, and why
    static func offer(at place: PocketPlace, resort: ParkGroup, tier: PocketPassCard.Tier) -> PocketOffer {
        let found = DiscountRules.suggestion(resort: resort, tierRaw: tier.raw, category: place.category, location: place.name, park: place.park)
        return PocketOffer(percent: NSDecimalNumber(decimal: found.rate * 100).intValue, note: found.reason)
    }

    /// Where the "discount expected" mark on a place comes from
    static func basis(_ place: PocketPlace, resort: ParkGroup) -> String {
        switch (resort, isEligible(location: place.name, park: place.park, category: place.category, resort: resort.rawValue)) {
        case (.seaworld, _): return "SeaWorld publishes its discounts but not which places take part. Ask before you pay."
        case (_, nil):       return "\(resort.shortName)'s lists don't say. Ask before you pay."
        default:             return "From \(resort.shortName)'s own list, read \(PlaceDiscounts.checked)."
        }
    }

    /// Built once: the lists never change while the app runs.
    private static let all: [ParkGroup: [PocketPlace]] = Dictionary(uniqueKeysWithValues: ParkGroup.allCases.map { resort in
        func place(_ name: String, park: String, category: String, kind: String = "") -> PocketPlace {
            PocketPlace(name: name, park: park, category: category,
                        eligible: isEligible(location: name, park: park, category: category, resort: resort.rawValue) ?? false,
                        kind: kind)
        }
        let food = allFoodPlaces.filter { $0.resort == resort.rawValue }
            .map { place($0.name, park: $0.park, category: "Food", kind: $0.category) }
        let stores = PlaceDirectory.shops(resort: resort.rawValue).sorted { $0.key < $1.key }
            .flatMap { park, names in names.map { place($0, park: park, category: "Merchandise") } }
        return (resort, food + stores)
    })
}
