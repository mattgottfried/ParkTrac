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

    // MARK: Again, and refunds

    private func lunch(confirmed: Bool = false, tier: String = "Gold") -> PurchaseDraft {
        PurchaseDraft(resort: "R", park: "EPCOT", location: "Le Cellier", category: SpendCategory.food, method: .after, amount: 90, rate: d("0.1"),
                      isConfirmed: confirmed, tax: d("5.85"), tip: 18, holder: "self", tierRaw: tier)
    }

    private func filled(_ prefill: LogPrefill) -> PurchaseDraft {
        var draft = PurchaseDraft(resort: "R", category: SpendCategory.other)
        draft.fill(from: prefill)
        return draft
    }

    func testAgainKeepsTaxAndTipOutOfTheDiscount() {
        let again = filled(lunch(confirmed: true).again)
        XCTAssertEqual(again.breakdown.paid, d("113.85"))
        XCTAssertEqual(again.breakdown.discount, 10)
        XCTAssertEqual(again.basis, .suggested, "a new receipt hasn't been checked yet")
        XCTAssertEqual(again.location, "Le Cellier")
        XCTAssertFalse(again.isRefund)
        XCTAssertNotEqual(again.entryId, lunch().entryId)
    }

    func testAgainSuggestsAfreshUnlessYouChecked() {
        XCTAssertNil(lunch().again.rate)
        var none = lunch()
        none.rate = 0
        XCTAssertEqual(none.again.rate, 0, "no discount there, even with a pass")
        none.tierRaw = ""
        XCTAssertNil(none.again.rate, "no pass then says nothing about now")
    }

    func testRefundTakesTheDiscountBack() {
        for confirmed in [true, false] {
            let original = lunch(confirmed: confirmed)
            let refund = filled(original.refund)
            XCTAssertEqual(refund.sign, -1)
            XCTAssertEqual(refund.breakdown, original.breakdown)
            XCTAssertEqual(refund.basis, original.basis, "a confirmed discount doesn't turn into an estimate")
        }
    }

    func testRefundOfAnOddReceiptDiscountIsExact() {
        let original = PurchaseDraft(resort: "R", category: SpendCategory.merchandise, method: .exact, amount: d("41.37"), exactDiscount: d("7.01"))
        let refund = filled(original.refund)
        XCTAssertEqual(refund.breakdown.discount, d("7.01"))
        XCTAssertEqual(refund.basis, .confirmed)
    }

    /// 10% off $10.05 is $1.01, and 10% worked back from the $9.04 paid is $1.00
    func testRefundOfAnEstimateIsStillAnEstimate() {
        let original = PurchaseDraft(resort: "R", category: SpendCategory.food, method: .before, amount: d("10.05"), rate: d("0.1"))
        XCTAssertEqual(original.breakdown.discount, d("1.01"))
        XCTAssertEqual(original.basis, .suggested)
        let refund = filled(original.refund)
        XCTAssertEqual(refund.breakdown.discount, d("1.01"))
        XCTAssertEqual(refund.basis, .suggested)
    }

    func testRestoringADiscount() {
        func restored(_ paid: String, _ discount: String, _ rate: String, confirmed: Bool) -> PurchaseDraft {
            var draft = PurchaseDraft(resort: "R", category: SpendCategory.food, amount: d(paid))
            draft.restoreDiscount(d(discount), rate: d(rate), isConfirmed: confirmed)
            XCTAssertEqual(draft.breakdown.discount, d(discount), "the same cents")
            XCTAssertEqual(draft.breakdown.discounted, d(paid))
            XCTAssertEqual(draft.basis, confirmed ? .confirmed : .suggested, "and no more certain")
            return draft
        }
        XCTAssertEqual(restored("9.04", "1.01", "0.1", confirmed: false).method, .before)
        // A percentage you checked stays one, so the discount follows the amount
        var checked = restored("40", "10", "0.2", confirmed: true)
        checked.amount = 20
        XCTAssertEqual(checked.breakdown.discount, 5)
        // Nothing gives these cents, so it stays in dollars
        XCTAssertEqual(restored("41.37", "7.01", "0.145", confirmed: false).method, .exact)
        XCTAssertEqual(restored("41.37", "7.01", "0.145", confirmed: true).method, .exact)
        // Free: 100% off can't be worked back from nothing
        XCTAssertEqual(restored("0", "30", "1", confirmed: false).method, .exact)
    }

    // MARK: Visits

    func testOneNoticePerReasonWithEveryonesName() {
        XCTAssertEqual(VisitNotice.merged([("Alex", .blockedOut), ("Sam", .blockedOut)]), ["Alex's & Sam's passes are blocked out on this date"])
        XCTAssertEqual(VisitNotice.merged([("Sam", .blockedOut)]), ["Sam's pass is blocked out on this date"])
        XCTAssertEqual(VisitNotice.merged([("Alex", .noEpic), ("Sam", .blockedOutAtEpic)]),
                       ["Sam's pass is blocked out at Epic on this date", "Alex's pass doesn't include Epic Universe"])
        XCTAssertEqual(VisitNotice.merged([]), [])
    }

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

    func testSuggestedParkFollowsTodaysRidesAndVisits() {
        let calendar = Calendar.current, noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let yesterday = noon.addingTimeInterval(-86_400), later = noon.addingTimeInterval(3600)
        XCTAssertEqual(ParkSuggestion.latest([("Magic Kingdom", yesterday), ("EPCOT", noon)], on: noon), "EPCOT")
        XCTAssertEqual(ParkSuggestion.latest([("EPCOT", noon), ("Hollywood Studios", later)], on: noon), "Hollywood Studios")
        XCTAssertEqual(ParkSuggestion.latest([("EPCOT", noon), ("", later)], on: noon), "EPCOT")
        XCTAssertNil(ParkSuggestion.latest([("Magic Kingdom", yesterday)], on: noon))
    }

    func testTodaysRideSuggestsItsPark() {
        let store = SavingsStore()
        store.update(lastRide: .init(resort: ParkGroup.disney.rawValue, park: "EPCOT", date: .now))
        XCTAssertEqual(VisitDraft.loggedToday(resort: .disney, store: store), "EPCOT")
        XCTAssertNil(VisitDraft.loggedToday(resort: .universal, store: store))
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
