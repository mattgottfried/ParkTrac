import Foundation

/// Every restaurant and shop the app lists at each resort, with whether the pass discount is expected
/// there. Names come from the Bucket List seeds and the purchase form's location picker.
enum PocketCatalog {
    static let outdoorCart = "Outdoor Cart / Quick Grab"

    static func places(_ resort: ParkGroup) -> [PocketPlace] { all[resort] ?? [] }

    /// Does a place usually take the pass discount? nil = it isn't on the app's lists, so ask.
    /// The location picker uses this too.
    ///
    /// Universal: everywhere Universal runs, CityWalk included. Disney food: table service and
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
            if category == "Merchandise" { return true }
            guard category == "Food" else { return false }
            guard let seed = allSeedRestaurants.first(where: {
                $0.name == location && $0.resort == resort && (park.isEmpty || $0.park == park)
            }) else { return nil }
            return seed.category == "Table Service" || seed.category == "Character Dining"
        case nil:
            return false
        }
    }

    /// Built once: the lists never change while the app runs.
    private static let all: [ParkGroup: [PocketPlace]] = Dictionary(uniqueKeysWithValues: ParkGroup.allCases.map { resort in
        func place(_ name: String, park: String, category: String, kind: String = "") -> PocketPlace {
            PocketPlace(name: name, park: park, category: category,
                        eligible: isEligible(location: name, park: park, category: category, resort: resort.rawValue) ?? false,
                        kind: kind)
        }
        let food = allSeedRestaurants.filter { $0.resort == resort.rawValue }
            .map { place($0.name, park: $0.park, category: "Food", kind: $0.category) }
        let stores = PlaceDirectory.shops(resort: resort.rawValue).sorted { $0.key < $1.key }
            .flatMap { park, names in names.map { place($0, park: park, category: "Merchandise") } }
        return (resort, food + stores)
    })
}
