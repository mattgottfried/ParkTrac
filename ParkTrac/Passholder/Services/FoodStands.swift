import Foundation

/// Carts, trucks, kiosks, walk-up stands and Starbucks: they can be picked when logging food, with
/// their discount, but never count toward the Bucket List.
enum FoodStands {
    static let all: [SeedRestaurant] = [
        stand("YeSake Kiosk", "Disney Springs", .disney),
        stand("Bumblebee Man's Taco Truck", "Universal Studios Florida", .universal),
        stand("Bièraubeurre", "Epic Universe", .universal),
        stand("Comet Dogs", "Epic Universe", .universal),
        stand("Ministry Munchies", "Epic Universe", .universal),   // on Universal's dining list; what it is isn't published
        stand("Starbucks", "Epic Universe", .universal),
        stand("Reef Cart", "Discovery Cove Orlando", .seaworld),
    ]

    /// Whether a Bucket List entry is one. Some were on the list before, so a guest may have them.
    static func contains(name: String, park: String) -> Bool {
        keys.contains("\(name)|\(park)") || name.localizedCaseInsensitiveContains("Starbucks")
    }

    /// The truck has closed, so it's no longer offered
    private static let keys = Set(all.map { "\($0.name)|\($0.park)" } + ["4 Rivers Cantina Barbacoa Food Truck|Disney Springs"])

    private static func stand(_ name: String, _ park: String, _ resort: ParkGroup) -> SeedRestaurant {
        SeedRestaurant(name: name, park: park, resort: resort.rawValue, category: "Quick Service", isVisited: false, mattRating: 0, wifeRating: 0)
    }
}

/// Everywhere food can be logged: the Bucket List's restaurants and the stands
let allFoodPlaces: [SeedRestaurant] = allSeedRestaurants + FoodStands.all

extension BucketRestaurant {
    /// Stands a guest already had stay on their list, but aren't part of its totals or any badge
    var countsTowardList: Bool { !FoodStands.contains(name: name, park: park) }
}
