import XCTest
@testable import ParkTrac

/// "Did you eat here?": which meals it asks about, when the phone says so, and in what words.
final class MealReminderTests: XCTestCase {
    private let zone = ParkGroup.orlando
    private let disney = ParkGroup.disney.rawValue, universal = ParkGroup.universal.rawValue
    private typealias Place = MealReminder.Place

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }
    private func booked(_ name: String, _ date: Date, resort: String? = nil) -> MealReminder.Meal {
        MealReminder.reservation(name, resort: resort ?? disney, date: date, isMobileOrder: false, pickupEnd: nil, isCompleted: false)
    }
    private func bought(_ name: String, _ date: Date, park: String = "EPCOT") -> MealReminder.Meal {
        MealReminder.purchase(name, park: park, resort: disney, date: date)
    }
    private func asks(_ meals: [MealReminder.Meal], _ places: [Place], dismissed: Set<String> = [], now: Date) -> [MealReminder.Ask] {
        MealReminder.asks(meals, places: places, dismissed: dismissed, now: now, timeZone: zone)
    }
    private func garden(isDone: Bool = false) -> Place { Place(name: "Garden Grill", park: "EPCOT", resort: disney, isDone: isDone) }

    func testAsksOnceTheMealIsOver() {
        let meal = booked("Garden Grill", at(10, 18, 30))
        XCTAssertTrue(asks([meal], [garden()], now: at(10, 19)).isEmpty, "still at the table")
        XCTAssertEqual(asks([meal], [garden()], now: at(10, 20)).map(\.place.name), ["Garden Grill"])
        XCTAssertEqual(asks([bought("Garden Grill", at(10, 12))], [garden()], now: at(10, 12)).count, 1, "paid, so eaten")
        XCTAssertTrue(asks([meal], [garden()], now: at(26, 20)).isEmpty, "two weeks on, it stops asking")
    }

    /// Booked there again next week: tonight's reminder stays
    func testEveryMealGetsItsNotification() {
        let meals = [booked("Garden Grill", at(10, 18)), booked("Garden Grill", at(14, 18))]
        let found = MealReminder.everyMeal(meals, places: [garden()], dismissed: [], now: at(10, 9), timeZone: zone)
        XCTAssertEqual(found.map(\.meal.date), [at(14, 18), at(10, 18)])
        XCTAssertEqual(asks(meals, [garden()], now: at(15, 9)).map(\.meal.date), [at(14, 18)], "the card asks once per restaurant")
    }

    func testSkipsWhatsTickedOffClosedOrAStand() {
        XCTAssertTrue(asks([booked("Garden Grill", at(10, 18))], [garden(isDone: true)], now: at(11, 9)).isEmpty)
        let stand = BucketRestaurant(name: "YeSake Kiosk", park: "Disney Springs", resort: disney, category: "Quick Service")
        XCTAssertTrue(Place(stand).isDone)
        let closed = BucketRestaurant(name: "Gone", park: "EPCOT", resort: disney, category: "Quick Service")
        XCTAssertFalse(Place(closed).isDone)
        closed.isClosed = true
        XCTAssertTrue(Place(closed).isDone)
    }

    func testOneDinnerIsOneQuestion() {
        let meals = [booked("Garden Grill", at(10, 18, 30)), bought("Garden Grill", at(10, 20))]
        let found = asks(meals, [garden()], now: at(11, 9))
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.meal.source, .reservation)
    }

    func testNoIsRememberedForThatDayOnly() throws {
        let id = try XCTUnwrap(asks([booked("Garden Grill", at(10, 18))], [garden()], now: at(11, 9)).first).id
        let both = [booked("Garden Grill", at(10, 18)), bought("Garden Grill", at(10, 19))]
        XCTAssertTrue(asks(both, [garden()], dismissed: [id], now: at(11, 9)).isEmpty, "nor for what you paid there")
        XCTAssertEqual(asks(both + [booked("Garden Grill", at(12, 18))], [garden()], dismissed: [id], now: at(13, 9)).count, 1)
        XCTAssertEqual(MealReminder.prune([id], now: at(12, 9), timeZone: zone), [id])
        XCTAssertEqual(MealReminder.prune([id], now: at(30, 9), timeZone: zone), [])
    }

    func testFindsTheRestaurant() {
        let cellier = Place(name: "Le Cellier Steakhouse", park: "EPCOT", resort: disney), cafe = Place(name: "Café", park: "EPCOT", resort: disney)
        func name(_ typed: String, _ places: [Place], park: String = "") -> String? {
            MealReminder.place(for: bought(typed, at(10, 12), park: park), in: places)?.name
        }
        XCTAssertEqual(name("le cellier", [cellier, cafe]), "Le Cellier Steakhouse")
        XCTAssertEqual(name("CAFE", [cellier, cafe]), "Café")
        XCTAssertEqual(name("Le Cellier", [cellier, cafe], park: "Magic Kingdom"), "Le Cellier Steakhouse", "saved with the park you were in")
        XCTAssertNil(name("Le C", [cellier, cafe]), "too short to tell")
        XCTAssertNil(name("Churro", [cellier, cafe]))
        XCTAssertNil(name("", [cellier, cafe]))
        XCTAssertNil(MealReminder.place(for: booked("Café", at(10, 12), resort: universal), in: [cafe]), "another resort's")
    }

    /// Ticking off the wrong one would be worse than not asking
    func testTwoWithOneName() {
        let places = ["EPCOT", "Magic Kingdom Park"].map { Place(name: "The Grill House", park: $0, resort: disney) }
        XCTAssertNil(MealReminder.place(for: booked("The Grill House", at(10, 12)), in: places))
        XCTAssertEqual(MealReminder.place(for: bought("The Grill House", at(10, 12), park: "Magic Kingdom"), in: places)?.park, "Magic Kingdom Park")
    }

    func testNotificationTimes() {
        func when(_ meal: MealReminder.Meal, now: Date) -> Date? { MealReminder.notifyAt(meal, now: now, timeZone: zone) }
        XCTAssertEqual(when(booked("A", at(10, 18)), now: at(9, 9)), at(10, 20), "two hours after sitting down")
        XCTAssertEqual(when(booked("A", at(10, 20, 30)), now: at(9, 9)), at(11, 9, 30), "late dinner: in the morning")
        XCTAssertEqual(when(bought("A", at(10, 12)), now: at(10, 12)), at(10, 13))
        XCTAssertEqual(when(bought("A", at(10, 12)), now: at(10, 19)), at(10, 19, 15), "logged in the evening")
        XCTAssertNil(when(bought("A", at(5, 12)), now: at(10, 19)), "logged days later: the card is enough")
    }

    func testWords() {
        func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(plain(MealReminder.why(booked("A", at(10, 18, 30)), now: at(11, 9), timeZone: zone)), "Reservation yesterday, 6:30 PM")
        XCTAssertEqual(MealReminder.why(bought("A", at(10, 12)), now: at(10, 13), timeZone: zone), "Lunch you logged today")
        XCTAssertEqual(MealReminder.why(bought("A", at(10, 8)), now: at(20, 13), timeZone: zone), "Breakfast you logged on Jan 10")
    }

    func testTheLinkOpensItsOwnResort() throws {
        let place = Place(name: "Mythos Restaurant", park: "Islands of Adventure", resort: universal)
        let key = MealReminder.key(place, on: at(10, 12), timeZone: zone)
        XCTAssertEqual(DeepLink(url: DeepLink.rateMeal(key: key).url), .rateMeal(key: key))
        XCTAssertEqual(MealReminder.resort(ofKey: key), .universal)
        XCTAssertEqual(DeepLink(url: try XCTUnwrap(URL(string: "thrilltrack://meal"))), .bucketList)
    }
}
