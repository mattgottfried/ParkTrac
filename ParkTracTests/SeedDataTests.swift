import SwiftData
import XCTest
@testable import ParkTrac

/// Guards against SeedData drifting out of sync with `BucketListService.closedRestaurantKeys`:
/// a permanently-closed restaurant should never be re-seeded to a new install, and its
/// successor (if any) should be.
final class SeedDataTests: XCTestCase {

    func testClosedRestaurantsAreNotSeeded() {
        let seededKeys = Set(allSeedRestaurants.map { "\($0.name)|\($0.park)" })
        for closedKey in BucketListService.closedRestaurantKeys {
            XCTAssertFalse(seededKeys.contains(closedKey), "\(closedKey) closed permanently — should be removed from allSeedRestaurants")
        }
    }

    func testSuccessorRestaurantIsSeeded() {
        XCTAssertTrue(allSeedRestaurants.contains { $0.name == "Fat One's Hot Dogs & Italian Ice" && $0.park == "CityWalk" },
                     "replaces Hot Dog Hall of Fame® in the same spot")
    }

    func testNoDuplicateSeedRestaurantKeys() {
        let keys = allSeedRestaurants.map { "\($0.name)|\($0.park)" }
        XCTAssertEqual(keys.count, Set(keys).count, "duplicate name+park in allSeedRestaurants")
    }

    func testEpicUniverseRestaurantsAreSeeded() {
        let epic = allSeedRestaurants.filter { $0.park == "Epic Universe" }
        XCTAssertEqual(epic.count, 26)
        XCTAssertTrue(epic.allSatisfy { $0.resort == ParkGroup.universal.rawValue })
        XCTAssertEqual(Set(epic.filter { $0.category == "Table Service" }.map(\.name)),
                       ["Atlantic", "The Blue Dragon Pan-Asian Restaurant"])
    }

    func testStandsCanBePickedButDontCount() {
        XCTAssertFalse(allSeedRestaurants.contains { FoodStands.contains(name: $0.name, park: $0.park) }, "a stand is on the Bucket List")
        for stand in FoodStands.all {
            let places = PlaceCatalog.places(resort: stand.resort, category: SpendCategory.food)
            XCTAssertEqual(places.filter { $0.name == stand.name && $0.park == stand.park }.count, 1, stand.name)
        }
        func counts(_ name: String, _ park: String) -> Bool {
            BucketRestaurant(name: name, park: park, resort: "", category: "Quick Service", isVisited: true).countsTowardList
        }
        XCTAssertFalse(counts("Comet Dogs", "Epic Universe"))
        XCTAssertFalse(counts("4 Rivers Cantina Barbacoa Food Truck", "Disney Springs"))
        XCTAssertFalse(counts("Starbucks Coffee", "EPCOT"))
        XCTAssertTrue(counts("Aquaria Bar", "Epic Universe"))
        XCTAssertTrue(counts("Casey's Corner", "Magic Kingdom"))
    }

    /// Someone who already had a stand keeps the record, with everything in it.
    @MainActor
    func testSeedingKeepsAStandSomeoneVisited() async throws {
        let container = try ModelContainer(for: BucketRestaurant.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let old = BucketRestaurant(name: "Comet Dogs", park: "Epic Universe", resort: ParkGroup.universal.rawValue, category: "Quick Service",
                                   isVisited: true, mattRating: 4, wifeRating: 5)
        old.notes = "Chili dog"
        old.photoData = [Data([1, 2, 3])]
        try context.insertAndSave(old)
        try await BucketListService.shared.markClosedRestaurants(context: context)
        try await BucketListService.shared.seedRestaurants(context: context)
        let saved = try context.fetch(FetchDescriptor<BucketRestaurant>())
        XCTAssertEqual(saved.count, allSeedRestaurants.count + 1)
        let found = try XCTUnwrap(saved.first { $0.name == "Comet Dogs" })
        XCTAssertTrue(found.isVisited)
        XCTAssertEqual([found.mattRating, found.wifeRating], [4, 5])
        XCTAssertEqual(found.notes, "Chili dog")
        XCTAssertEqual(found.photoData, [Data([1, 2, 3])])
    }
}
