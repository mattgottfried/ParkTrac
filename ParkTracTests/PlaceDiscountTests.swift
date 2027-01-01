import XCTest
@testable import ParkTrac

/// What the purchase form suggests, place by place, against the parks' own lists (read January 1, 2027).
final class PlaceDiscountTests: XCTestCase {

    private func suggestion(_ location: String, park: String = "", _ resort: ParkGroup, _ tier: String,
                            _ category: String = SpendCategory.food, at date: Date = date(13)) -> DiscountSuggestion {
        DiscountRules.suggestion(resort: resort, tierRaw: tier, category: category, location: location, park: park, date: date)
    }

    private func percent(_ location: String, park: String = "", _ resort: ParkGroup, _ tier: String,
                         _ category: String = SpendCategory.food, at date: Date = date(13)) -> Int {
        NSDecimalNumber(decimal: suggestion(location, park: park, resort, tier, category, at: date).rate * 100).intValue
    }

    /// Orlando time. January 5, 2027 is a Tuesday, January 9 a Saturday.
    private static func date(_ hour: Int, day: Int = 5) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ParkGroup.disney.timeZone
        return calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour))!
    }

    private func date(_ hour: Int, day: Int = 5) -> Date { Self.date(hour, day: day) }

    func testEveryDisneyPassGetsTheSame() {
        for tier in ["Pixie Dust Pass", "Pirate Pass", "Sorcerer Pass", "Incredi-Pass"] {
            XCTAssertEqual(percent("Tiffins Restaurant", park: "Animal Kingdom", .disney, tier), 10)
            XCTAssertEqual(percent("World of Disney®", park: "Disney Springs", .disney, tier, SpendCategory.merchandise), 20)
        }
        XCTAssertEqual(percent("Tiffins Restaurant", .disney, "None"), 0)
    }

    func testDisneyDiningFollowsTheListNotTheKindOfRestaurant() {
        let pass = "Sorcerer Pass"
        XCTAssertEqual(percent("Chicken Guy!", park: "Disney Springs", .disney, pass), 10)         // a counter that takes part
        XCTAssertEqual(percent("Takumi-Tei", park: "EPCOT", .disney, pass), 0)                     // table service that doesn't
        XCTAssertEqual(percent("The Dining Room at Victoria & Albert's", .disney, pass), 0)
        XCTAssertEqual(percent("Casey's Corner", park: "Magic Kingdom", .disney, pass), 0)
        for (name, park) in [("Il Mulino", "Walt Disney World Swan"), ("Capa", "Four Seasons Orlando"), ("D-Luxe Burger", "Disney Springs")] {
            XCTAssertEqual(suggestion(name, park: park, .disney, pass).reason, "No pass discount here", name)
        }
        XCTAssertEqual(percent(DiscountRules.outdoorCart, park: "EPCOT", .disney, pass), 0)
    }

    func testPlacesWithHours() {
        let pass = "Incredi-Pass"
        XCTAssertEqual(percent("Space 220", park: "EPCOT", .disney, pass, at: date(12)), 10)
        XCTAssertEqual(percent("Space 220", park: "EPCOT", .disney, pass, at: date(19)), 0)
        XCTAssertEqual(suggestion("Space 220", park: "EPCOT", .disney, pass, at: date(19)).reason, "10% here only at lunch")
        XCTAssertEqual(percent("Maya Grill", .disney, pass, at: date(12)), 0)
        XCTAssertEqual(percent("Maya Grill", .disney, pass, at: date(18)), 10)
        XCTAssertEqual(percent("Cookes of Dublin", .disney, pass, at: date(12)), 10)
        XCTAssertEqual(percent("Cookes of Dublin", .disney, pass, at: date(12, day: 9)), 0)        // Saturday
        XCTAssertEqual(percent("Chefs de France", .disney, pass, at: date(15)), 0)
        XCTAssertEqual(percent("La Crêperie de Paris", .disney, pass, at: date(15)), 10)
    }

    func testDisneyShops() {
        let pass = "Pirate Pass", shops = SpendCategory.merchandise
        XCTAssertEqual(percent("The LEGO® Store", park: "Disney Springs", .disney, pass, shops), 10)
        XCTAssertEqual(percent("Rainforest Cafe Gift Shop", park: "Disney Springs", .disney, pass, shops), 15)
        XCTAssertEqual(percent("Japan — Mitsukoshi", park: "EPCOT", .disney, pass, shops), 0)
        // Creations Shop's old name, on purchases from before
        XCTAssertEqual(percent("MouseGear", park: "EPCOT", .disney, pass, shops), 20)
    }

    func testShopsDisneyDoesntListAreSaidToBeUnsure() {
        let found = suggestion("Elias & Co.", park: "Hollywood Studios", .disney, "Pirate Pass", SpendCategory.merchandise)
        XCTAssertEqual(found.rate, Decimal(20) / 100)
        XCTAssertTrue(found.reason.contains("isn't on its list"), found.reason)
        XCTAssertNil(DiscountRules.isEligible(location: "Elias & Co.", park: "Hollywood Studios", category: SpendCategory.merchandise,
                                              resort: ParkGroup.disney.rawValue))
    }

    /// Platinum, Gold, Silver, Bronze
    private func universal(_ location: String, park: String, _ category: String = SpendCategory.food) -> [Int] {
        ["Premier Pass", "Preferred Pass", "Power Pass", "Seasonal Pass"].map { percent(location, park: park, .universal, $0, category) }
    }

    func testUniversalParksCityWalkAndHotels() {
        XCTAssertEqual(universal("Mythos Restaurant", park: "Islands of Adventure"), [15, 10, 0, 0])
        XCTAssertEqual(universal(DiscountRules.outdoorCart, park: "Epic Universe"), [15, 10, 0, 0])
        XCTAssertEqual(universal("Bigfire", park: "CityWalk"), [15, 10, 0, 0])
        XCTAssertEqual(universal("Bubba Gump Shrimp Co.™ Restaurant & Market", park: "CityWalk"), [10, 10, 0, 0])
        XCTAssertEqual(universal("The Kitchen", park: "Hard Rock Hotel"), [10, 10, 10, 10])
        XCTAssertEqual(universal("Minion Mart", park: "Universal Studios Florida", SpendCategory.merchandise), [15, 10, 0, 0])
        XCTAssertEqual(universal("Universal Studios Store at CityWalk", park: "CityWalk", SpendCategory.merchandise), [15, 10, 0, 0])
        XCTAssertEqual(percent("The Kitchen", park: "Hard Rock Hotel", .universal, "Select Pass"), 10)
    }

    func testUniversalPlacesThatArentListed() {
        XCTAssertEqual(universal("Hard Rock Cafe® Orlando", park: "CityWalk"), [0, 0, 0, 0])
        XCTAssertEqual(suggestion("Mama Della's Ristorante", park: "Portofino Bay Hotel", .universal, "Premier Pass"),
                       DiscountSuggestion(rate: 0, reason: "No pass discount here"))
        XCTAssertEqual(universal("Fossil", park: "CityWalk", SpendCategory.merchandise), [0, 0, 0, 0])
        // A name the app doesn't know stays unsure
        XCTAssertTrue(suggestion("Somewhere New", park: "CityWalk", .universal, "Premier Pass").reason.hasPrefix("Not on"))
    }

    func testEpicUniversePlaces() {
        for name in ["Aquaria Bar", "The Tiger Bar", "Bièraubeurre", "Ministry Munchies", "Starbucks", "Comet Dogs"] {
            XCTAssertEqual(universal(name, park: "Epic Universe"), [15, 10, 0, 0], name)
        }
        let shops = PlaceDirectory.shops(resort: ParkGroup.universal.rawValue)["Epic Universe"] ?? []
        XCTAssertEqual(shops.count, 27, "21 named shops, and the 6 general names older purchases use")
        for name in shops { XCTAssertEqual(universal(name, park: "", SpendCategory.merchandise), [15, 10, 0, 0], name) }
        // Epic's Starbucks says nothing about one at a hotel
        XCTAssertEqual(universal("Starbucks", park: "Cabana Bay Beach Resort"), [0, 0, 0, 0])
    }

    /// Gold has standard parking included and pays the difference for Prime.
    func testGoldIsCreditedStandardParkingInPrime() {
        XCTAssertEqual(ParkingChoice.preferred.coveredPrice(at: .universal, tierRaw: "Preferred Pass"), 35)
        XCTAssertEqual(ParkingChoice.standard.coveredPrice(at: .universal, tierRaw: "Preferred Pass"), 35)
        XCTAssertEqual(ParkingChoice.preferred.coveredPrice(at: .universal, tierRaw: "Premier Pass"), 0, "no Prime price on file, so it's typed")
        XCTAssertEqual(ParkingChoice.preferred.coveredPrice(at: .seaworld, tierRaw: "Gold Pass"), 47)
    }

    /// A CityWalk dinner on a day filed under the park is still a CityWalk dinner.
    func testThePlaceDecidesNotTheParkItsFiledUnder() {
        XCTAssertEqual(universal("Bigfire", park: "Universal Studios Florida"), [15, 10, 0, 0])
        XCTAssertEqual(universal("Bigfire", park: ""), [15, 10, 0, 0])
    }

    func testSeaWorldKeepsItsPublishedRates() {
        XCTAssertEqual(percent("SeaWorld Store", park: "SeaWorld Orlando", .seaworld, "Platinum Pass", SpendCategory.merchandise), 30)
        XCTAssertEqual(percent("Build-A-Bear Workshop", park: "SeaWorld Orlando", .seaworld, "Platinum Pass", SpendCategory.merchandise), 0)
        XCTAssertEqual(percent("Discovery Cove Orlando", park: "Discovery Cove Orlando", .seaworld, "Platinum Pass"), 0)
    }

    /// Nothing in the app's own lists may have a rate by accident: every restaurant is listed, known
    /// to give nothing, or said to be unsure.
    func testEveryPlaceInTheAppHasAnAnswer() {
        for resort in [ParkGroup.disney, .universal] {
            for category in [SpendCategory.food, SpendCategory.merchandise] {
                let places = PlaceCatalog.places(resort: resort.rawValue, category: category)
                XCTAssertGreaterThan(places.count, 20)
                for place in places {
                    let found = suggestion(place.name, park: place.park, resort, resort == .disney ? "Incredi-Pass" : "Premier Pass", category)
                    XCTAssertTrue([0, 10, 15, 20].contains(NSDecimalNumber(decimal: found.rate * 100).intValue), place.name)
                    XCTAssertFalse(found.reason.isEmpty, place.name)
                }
            }
        }
    }

    func testNoShopIsListedTwiceInAPark() {
        for (park, names) in PlaceDirectory.shops(resort: ParkGroup.disney.rawValue) {
            XCTAssertEqual(Set(names.map(PlaceDiscounts.key)).count, names.count, park)
        }
    }

    /// Purchases logged before this keep the rate they were logged with.
    func testTheUsualRatesDidntChange() {
        XCTAssertEqual(DiscountRules.rate(resort: .disney, tierRaw: "Sorcerer Pass", category: SpendCategory.merchandise), Decimal(20) / 100)
        XCTAssertEqual(DiscountRules.rate(resort: .disney, tierRaw: "Sorcerer Pass", category: SpendCategory.food), Decimal(10) / 100)
        XCTAssertEqual(DiscountRules.rate(resort: .universal, tierRaw: "Premier Pass", category: SpendCategory.food), Decimal(15) / 100)
    }
}
