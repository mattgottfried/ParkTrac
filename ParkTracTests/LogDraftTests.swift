import XCTest
@testable import ParkTrac

/// What the logging forms work out before anything is saved.
final class LogDraftTests: XCTestCase {
    private func d(_ text: String) -> Decimal { Decimal(string: text)! }

    // MARK: Purchases

    func testSuggestedUntilConfirmed() {
        var draft = PurchaseDraft(resort: "R", category: SpendCategory.food, method: .after, amount: 40, rate: d("0.2"))
        XCTAssertEqual(draft.breakdown.discount, 10)
        XCTAssertEqual(draft.basis, .suggested)
        draft.isConfirmed = true
        XCTAssertEqual(draft.basis, .confirmed)
    }

    func testExactDiscountIsAlwaysConfirmed() {
        let draft = PurchaseDraft(resort: "R", category: SpendCategory.food, method: .exact, amount: 36, exactDiscount: 4, rate: d("0.5"))
        XCTAssertEqual(draft.breakdown.discount, 4, "the receipt wins over any rate")
        XCTAssertEqual(draft.basis, .confirmed)
    }

    func testNoDiscount() {
        let draft = PurchaseDraft(resort: "R", category: SpendCategory.parking, method: .before, amount: 30, isConfirmed: true)
        XCTAssertEqual(draft.breakdown.paid, 30)
        XCTAssertEqual(draft.basis, .none)
    }

    func testProblems() {
        var draft = PurchaseDraft(resort: "R", category: SpendCategory.food)
        XCTAssertEqual(draft.problem, "Enter an amount")
        draft.amount = 20
        XCTAssertNil(draft.problem)
        draft.tip = 25
        draft.amountIsTotal = true
        XCTAssertNotNil(draft.problem)
    }

    // MARK: Visits

    func testOrdinaryVisitSavesOneRecord() {
        let plan = VisitRules.plan(holders: ["", "guest:Sam"], admission: 180, method: .published, parking: 30,
                                   parkingHolders: [""], check: .new, countHopAdmission: false)
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan.sum(\.total), 390)
    }

    func testParkHopAddsNothingUnlessAsked() {
        let hop = VisitRules.Check.parkHop(holders: [""], visitId: "1")
        let plan = VisitRules.plan(holders: [""], admission: 180, method: .published, parking: 0, parkingHolders: [],
                                   check: hop, countHopAdmission: false)
        XCTAssertEqual(plan.sum(\.total), 0)
        XCTAssertEqual(plan.first?.method, .excluded)
        let counted = VisitRules.plan(holders: [""], admission: 180, method: .published, parking: 0, parkingHolders: [],
                                      check: hop, countHopAdmission: true)
        XCTAssertEqual(counted.sum(\.total), 180)
    }

    func testPartialHopSplitsAndCountsParkingOnce() {
        let plan = VisitRules.plan(holders: ["", "guest:Sam"], admission: 180, method: .published, parking: 30,
                                   parkingHolders: [""], check: .parkHop(holders: [""], visitId: "1"), countHopAdmission: false)
        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan[0].holders, ["guest:Sam"])
        XCTAssertEqual(plan[1].holders, [""])
        XCTAssertEqual(plan.sum(\.total), 210)
    }

    func testFreeParkingCreditsNoOne() {
        let plan = VisitRules.plan(holders: [""], admission: 100, method: .custom, parking: 0, parkingHolders: [""],
                                   check: .new, countHopAdmission: false)
        XCTAssertEqual(plan[0].parkingHolders, [])
    }

    func testSuggestedParkPrefersWhereYouAre() {
        XCTAssertEqual(ParkSuggestion.pick(near: "EPCOT", lastLoggedToday: "Magic Kingdom", focused: nil, reserved: nil, lastVisited: nil), "EPCOT")
        XCTAssertEqual(ParkSuggestion.pick(near: nil, lastLoggedToday: nil, focused: "", reserved: nil, lastVisited: "Magic Kingdom"), "Magic Kingdom")
        XCTAssertNil(ParkSuggestion.pick(near: nil, lastLoggedToday: nil, focused: nil, reserved: nil, lastVisited: nil))
    }

    // MARK: Home layout

    func testHomeLayoutRoundTrip() throws {
        var layout = HomeLayout()
        layout.order = Array(HomeSection.allCases.reversed())
        layout.setVisible(.park, false)
        let back = HomeLayout.decode(try XCTUnwrap(layout.encoded()))
        XCTAssertEqual(back, layout)
        XCTAssertFalse(back.visible.contains(.park))
    }

    func testHomeLayoutFromAnotherVersion() {
        let json = #"{"order":["quickLog","somethingNew","savings","quickLog"],"hidden":["somethingNew","park"]}"#
        let layout = HomeLayout.decode(Data(json.utf8))
        XCTAssertEqual(Array(layout.order.prefix(2)), [.quickLog, .savings])
        XCTAssertEqual(Set(layout.order), Set(HomeSection.allCases), "sections it didn't know join at the end")
        XCTAssertEqual(layout.hidden, [.park])
        XCTAssertEqual(HomeLayout.decode(Data("nonsense".utf8)), HomeLayout())
    }
}
