import SwiftData
import XCTest
@testable import ParkTrac

/// The half of the passholder tools that depends on the app's logging forms (`PocketForms.swift`).
/// Swapped along with that file when the central Quick Log joins.
@MainActor
final class PocketFormTests: XCTestCase {
    private let sam = PassHolders.guestKey("Sam")
    private let noon = PocketMath.calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!

    private func purchase(_ amount: Double, _ place: String) -> PurchaseLog {
        let log = PurchaseLog(amount: amount, category: "Food", resort: ParkGroup.disney.rawValue, note: place)
        log.date = noon
        return log
    }

    func testSaveUndoEdit() throws {
        let container = try PocketAppTests.makeContainer(), context = container.mainContext
        let center = PocketToastCenter.shared
        defer { center.dismiss() }
        func count() throws -> Int { try context.fetchCount(FetchDescriptor<PurchaseLog>()) }

        let lunch = purchase(20, "Lunch")
        try PocketSaving.insert([lunch], in: context, message: "Saved")
        XCTAssertEqual(try count(), 1)
        XCTAssertEqual(center.toast?.message, "Saved")

        try PocketSaving.update(lunch, in: context, message: "Changed", change: { lunch.amount = 25 }, restore: { lunch.amount = 20 })
        XCTAssertEqual(lunch.amount, 25)
        center.undo()
        XCTAssertEqual(lunch.amount, 20, "undo puts the old price back")
        XCTAssertNil(center.toast)

        try PocketSaving.insert([purchase(64, "Shop"), purchase(5, "Shop, \(PocketPurchaseDraft.extrasNote)")], in: context, message: "Saved")
        XCTAssertEqual(try count(), 3)
        center.undo()
        XCTAssertEqual(try count(), 1, "undo takes back both halves of one purchase")
    }

    func testDuplicatesAreNoticed() throws {
        let container = try PocketAppTests.makeContainer(), context = container.mainContext
        let coffee = purchase(6.5, "Coffee"), visit = VisitSaving(date: noon, resort: ParkGroup.disney.rawValue, gateValue: 150, holderKeys: [PassHolders.me, sam])
        context.insert(coffee)
        context.insert(visit)
        try context.save()
        func same(_ amount: Double, after seconds: Double) -> Bool {
            PocketSaving.duplicatePurchase(resort: ParkGroup.disney.rawValue, category: "Food", place: "Coffee", amount: amount,
                                           date: noon.addingTimeInterval(seconds), in: context)
        }
        XCTAssertTrue(same(6.5, after: 30))
        XCTAssertFalse(same(7, after: 30))
        XCTAssertFalse(same(6.5, after: 3600), "a second coffee later is a second coffee")

        func visited(_ holders: [String], excluding: VisitSaving? = nil, resort: ParkGroup = .disney) -> Bool {
            PocketSaving.duplicateVisit(resort: resort.rawValue, date: noon.addingTimeInterval(5 * 3600), holders: holders, excluding: excluding, in: context)
        }
        XCTAssertTrue(visited([sam]))
        XCTAssertFalse(visited([sam], excluding: visit), "editing a visit isn't a duplicate of itself")
        XCTAssertFalse(visited([PassHolders.me], resort: .universal), "two resorts in a day is fine")
        XCTAssertFalse(visited([PassHolders.guestKey("Alex")]))
    }

    func testParkNamesFindTheirTicket() {
        XCTAssertEqual(PocketGatePark.match("Magic Kingdom Park", resort: .disney), .disney(.magicKingdom))
        XCTAssertEqual(PocketGatePark.match("Universal Islands of Adventure", resort: .universal), .universal(.studiosOrIOA))
        XCTAssertEqual(PocketGatePark.match("Universal Epic Universe", resort: .universal), .universal(.epicUniverse))
        XCTAssertEqual(PocketGatePark.match("SeaWorld Orlando", resort: .seaworld), .seaworld(.seaworld))
        XCTAssertNil(PocketGatePark.match("Disney's Typhoon Lagoon Water Park", resort: .disney))
    }
}
