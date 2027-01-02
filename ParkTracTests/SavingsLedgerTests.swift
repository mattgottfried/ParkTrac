import XCTest
@testable import ParkTrac

/// The financial rules behind Home, Savings and Activity. Pure — no saved data involved.
final class DiscountMathTests: XCTestCase {
    private func d(_ text: String) -> Decimal { Decimal(string: text)! }

    func testOriginalPriceToDiscount() {
        let b = DiscountMath.breakdown(method: .before, amount: 50, rate: d("0.2"))
        XCTAssertEqual(b.original, 50)
        XCTAssertEqual(b.discount, 10)
        XCTAssertEqual(b.discounted, 40)
        XCTAssertEqual(b.paid, 40)
    }

    func testDiscountedPriceToOriginal() {
        let b = DiscountMath.breakdown(method: .after, amount: 40, rate: d("0.2"))
        XCTAssertEqual(b.original, 50)
        XCTAssertEqual(b.discount, 10)
        XCTAssertEqual(b.paid, 40)
    }

    func testExactReceiptDiscount() {
        let b = DiscountMath.breakdown(method: .exact, amount: d("87.37"), rate: 0, exactDiscount: d("9.71"))
        XCTAssertEqual(b.discount, d("9.71"))
        XCTAssertEqual(b.original, d("97.08"))
        XCTAssertEqual(Money.double(b.rate), 0.1, accuracy: 0.001)
    }

    func testTaxTipAndIneligibleItemsEarnNothing() {
        let b = DiscountMath.breakdown(method: .before, amount: 100, rate: d("0.1"), tax: d("6.50"), tip: 18, ineligible: 24)
        XCTAssertEqual(b.discount, 10, "only the eligible $100 is discounted")
        XCTAssertEqual(b.paid, d("138.50"))
    }

    func testReceiptTotalTakesExtrasOutFirst() {
        // $90 of food after 10% off, $6 tax, $14 tip, $10 alcohol = $120 on the receipt
        let b = DiscountMath.breakdown(method: .after, amount: 120, rate: d("0.1"), tax: 6, tip: 14, ineligible: 10, amountIsTotal: true)
        XCTAssertEqual(b.discounted, 90)
        XCTAssertEqual(b.original, 100)
        XCTAssertEqual(b.discount, 10)
        XCTAssertEqual(b.paid, 120)
    }

    func testZeroDiscount() {
        for method in DiscountEntryMethod.allCases {
            let b = DiscountMath.breakdown(method: method, amount: d("12.34"), rate: 0)
            XCTAssertEqual(b.discount, 0)
            XCTAssertEqual(b.paid, d("12.34"))
        }
    }

    func testRoundsHalfCentsUp() {
        // 15% of $12.30 = $1.845
        let b = DiscountMath.breakdown(method: .before, amount: d("12.30"), rate: d("0.15"))
        XCTAssertEqual(b.discount, d("1.85"))
        XCTAssertEqual(b.discounted, d("10.45"))
        XCTAssertEqual(b.original, b.discounted + b.discount, "the parts always add up")
    }

    func testImpossibleRatesDoNotBlowUp() {
        XCTAssertEqual(DiscountMath.breakdown(method: .after, amount: 10, rate: 1).discount, 0)
        XCTAssertEqual(DiscountMath.breakdown(method: .before, amount: 10, rate: 5).discounted, 0, "capped at 100%")
        XCTAssertEqual(DiscountMath.discount(fromPaid: 10, rate: 1), 0)
    }

    func testMoneyFromDoubleHasNoBinaryDust() {
        XCTAssertEqual(Money.from(0.1) + Money.from(0.2), d("0.3"))
        XCTAssertEqual(Money.from(199.99), d("199.99"))
        XCTAssertEqual(Money.from(-20.5), d("-20.5"))
        XCTAssertEqual(Money.from(.nan), 0)
        XCTAssertEqual(Money.double(d("199.99")), 199.99)
    }

    func testParseAmounts() {
        XCTAssertEqual(Money.parse("1,234.50", decimalSeparator: "."), d("1234.5"))
        XCTAssertEqual(Money.parse("$12", decimalSeparator: "."), 12)
        XCTAssertEqual(Money.parse("12,50", decimalSeparator: ","), d("12.5"))
        XCTAssertNil(Money.parse("", decimalSeparator: "."))
        XCTAssertNil(Money.parse("1.2.3", decimalSeparator: "."))
        XCTAssertNil(Money.parse("abc", decimalSeparator: "."))
    }

    func testFieldText() {
        XCTAssertEqual(Money.fieldText(0, decimalSeparator: "."), "")
        XCTAssertEqual(Money.fieldText(d("12.5"), decimalSeparator: "."), "12.50")
        XCTAssertEqual(Money.fieldText(35, decimalSeparator: "."), "35")
        XCTAssertEqual(Money.fieldText(d("12.34"), decimalSeparator: ","), "12,34")
    }
}

final class SavingsLedgerTests: XCTestCase {
    private let disney = "Walt Disney World"
    private let universal = "Universal Orlando"
    private let me = "self"
    private let guest = "guest:Sam"
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func d(_ text: String) -> Decimal { Decimal(string: text)! }
    private func date(_ y: Int, _ m: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour))!
    }
    private func visit(_ id: String, _ when: Date, resort: String? = nil, park: String = "EPCOT", admission: Decimal = 150,
                       holders: [String]? = nil, parking: Decimal = 0, parkingHolders: [String] = []) -> LedgerVisit {
        LedgerVisit(id: id, date: when, resort: resort ?? disney, park: park, admission: admission, admissionMethod: .published,
                    holders: holders ?? [me], parking: parking, parkingHolders: parkingHolders)
    }
    private func pass(_ id: String = "now", resort: String? = nil, holder: String? = nil, cost: Decimal = 800,
                      start: Date? = nil, end: Date? = nil, food: Decimal = 0, merch: Decimal = 0) -> LedgerPass {
        LedgerPass(id: id, resort: resort ?? disney, holder: holder ?? me, tierName: id, cost: cost, start: start, end: end,
                   foodRate: food, merchRate: merch)
    }
    private func book(_ visits: [LedgerVisit] = [], _ purchases: [LedgerPurchase] = [], _ passes: [LedgerPass] = []) -> SavingsBook {
        SavingsBook(visits: visits, purchases: purchases, passes: passes, calendar: calendar)
    }
    private func purchase(_ id: String, _ when: Date, category: String = "Food", paid: Decimal, discount: Decimal? = nil,
                          basis: DiscountBasis = .confirmed, eligible: Bool = true, holder: String? = nil) -> LedgerPurchase {
        LedgerPurchase(id: id, date: when, resort: disney, category: category, paid: paid, discount: discount, basis: basis,
                       isEligible: eligible, holder: holder ?? me)
    }

    // MARK: Definitions

    func testKnownExample() {
        // $184 ticket + $30 parking + $10 confirmed + $5 suggested = $229 of value against an $800 pass
        let b = book([visit("v", date(2026, 6, 1), admission: 184, parking: 30, parkingHolders: [me])],
                     [purchase("p1", date(2026, 6, 1), paid: 90, discount: 10),
                      purchase("p2", date(2026, 6, 1), category: "Merchandise", paid: 20, discount: 5, basis: .suggested)],
                     [pass()])
        let s = b.summary(SavingsQuery(), now: date(2026, 6, 2))
        XCTAssertEqual(s.confirmedDiscounts, 10)
        XCTAssertEqual(s.estimatedAdmission, 184)
        XCTAssertEqual(s.estimatedParking, 30)
        XCTAssertEqual(s.estimatedDiscounts, 5)
        XCTAssertEqual(s.estimatedBenefits, 219)
        XCTAssertEqual(s.totalValue, 229)
        XCTAssertEqual(s.passCost, 800)
        XCTAssertEqual(s.netValue, -571)
        XCTAssertEqual(s.recovered!, 229.0 / 800, accuracy: 0.0001)
        XCTAssertEqual(s.spent, 110)
        XCTAssertEqual(s.visits, 1)
        XCTAssertEqual(s.costPerVisit, 800)
        XCTAssertEqual(s.byCategory, [.admission: 184, .parking: 30, .dining: 10, .merchandise: 5])
    }

    func testEveryTotalIsTheSumOfItsLines() {
        let b = book([visit("v1", date(2026, 6, 1), admission: d("184.33"), holders: [me, guest], parking: d("30.01"), parkingHolders: [me]),
                      visit("v2", date(2026, 6, 9), admission: d("99.99"))],
                     [purchase("p", date(2026, 6, 2), paid: d("33.33"), discount: d("3.70"))], [pass()])
        let query = SavingsQuery(scope: .lifetime)
        let s = b.summary(query, now: date(2026, 7, 1))
        XCTAssertEqual(b.valueLines(query, now: date(2026, 7, 1)).sum(\.amount), s.totalValue)
        XCTAssertEqual(s.byCategory.values.reduce(0, +), s.totalValue)
        XCTAssertEqual(s.byResort.values.reduce(0, +), s.totalValue)
    }

    // MARK: People

    func testHouseholdCountsAdmissionPerPersonAndParkingOnce() {
        let b = book([visit("v", date(2026, 6, 1), admission: 150, holders: [me, guest], parking: 35, parkingHolders: [me])],
                     [purchase("p", date(2026, 6, 1), paid: 90, discount: 10, holder: me)],
                     [pass("mine"), pass("theirs", holder: guest, cost: 500)])
        let now = date(2026, 6, 2)
        let household = b.summary(SavingsQuery(), now: now)
        let mine = b.summary(SavingsQuery(holders: [me]), now: now)
        let theirs = b.summary(SavingsQuery(holders: [guest]), now: now)
        XCTAssertEqual(household.totalValue, 150 * 2 + 35 + 10)
        XCTAssertEqual(mine.totalValue, 195)
        XCTAssertEqual(theirs.totalValue, 150, "one car and one purchase, both yours")
        XCTAssertEqual(mine.totalValue + theirs.totalValue, household.totalValue, "no overlap between people")
        XCTAssertEqual(household.visits, 1, "one day out, however many people")
        XCTAssertEqual(household.passCost, 1300)
    }

    func testSeparateCarsEachCount() {
        let b = book([visit("v", date(2026, 6, 1), admission: 0, holders: [me, guest], parking: 35, parkingHolders: [me, guest])], [], [pass()])
        XCTAssertEqual(b.summary(SavingsQuery(), now: date(2026, 6, 2)).estimatedParking, 70)
        XCTAssertEqual(b.summary(SavingsQuery(holders: [me]), now: date(2026, 6, 2)).estimatedParking, 35)
    }

    // MARK: Visits

    func testParkHopIsOneVisitAndOneAdmission() {
        let b = book([visit("v1", date(2026, 6, 1, 9), park: "EPCOT", admission: 184),
                      visit("v2", date(2026, 6, 1, 16), park: "Magic Kingdom", admission: 0)], [], [pass()])
        let s = b.summary(SavingsQuery(), now: date(2026, 6, 2))
        XCTAssertEqual(s.visits, 1)
        XCTAssertEqual(s.estimatedAdmission, 184)
        XCTAssertTrue(b.doubleAdmissionDays().isEmpty)
    }

    func testExplicitSecondAdmissionCountsButIsFlagged() {
        let b = book([visit("v1", date(2026, 6, 1, 9), park: "EPCOT"), visit("v2", date(2026, 6, 1, 16), park: "Magic Kingdom")])
        XCTAssertEqual(b.summary(SavingsQuery(scope: .lifetime), now: date(2026, 6, 2)).estimatedAdmission, 300)
        XCTAssertEqual(b.doubleAdmissionDays().count, 1)
        XCTAssertEqual(Set(b.doubleAdmissionDays()[0].visitIds), ["v1", "v2"])
    }

    func testLeavingAdmissionOutDoesNotTouchVisitsOrDiscounts() {
        let b = book([visit("v", date(2026, 6, 1), admission: 184, parking: 30, parkingHolders: [me])],
                     [purchase("p", date(2026, 6, 1), paid: 90, discount: 10)], [pass()])
        let s = b.summary(SavingsQuery(includeAdmission: false), now: date(2026, 6, 2))
        XCTAssertEqual(s.totalValue, 40)
        XCTAssertEqual(s.visits, 1)
    }

    // MARK: Purchases

    func testRefundTakesBackTheDiscountAndTheSpend() {
        let b = book([], [purchase("p", date(2026, 6, 1), paid: 90, discount: 10),
                          purchase("r", date(2026, 6, 3), paid: -90, discount: -10)], [pass()])
        let s = b.summary(SavingsQuery(), now: date(2026, 6, 4))
        XCTAssertEqual(s.totalValue, 0)
        XCTAssertEqual(s.spent, 0)
        XCTAssertEqual(s.confirmedDiscounts, 0)
    }

    func testNoDiscountMeansNoValue() {
        let b = book([], [purchase("p", date(2026, 6, 1), paid: 90, basis: .none)], [pass("x", food: d("0.1"))])
        XCTAssertEqual(b.summary(SavingsQuery(), now: date(2026, 6, 4)).totalValue, 0)
    }

    func testOlderPurchaseUsesThePassHeldThatDay() {
        // 10% in the first year, 15% after an upgrade: the old purchase keeps its 10%
        let upgrade = date(2026, 3, 1)
        let b = book([], [purchase("old", date(2026, 1, 15), paid: 90, basis: .legacy),
                          purchase("new", date(2026, 4, 15), paid: 85, basis: .legacy),
                          purchase("not eligible", date(2026, 4, 15), paid: 85, basis: .legacy, eligible: false)],
                     [pass("gold", start: date(2025, 9, 1), end: upgrade, food: d("0.10")),
                      pass("platinum", start: upgrade, food: d("0.15"))])
        XCTAssertEqual(b.discount(of: b.purchases[0]).amount, 10)
        XCTAssertEqual(b.discount(of: b.purchases[1]).amount, 15)
        XCTAssertEqual(b.discount(of: b.purchases[2]).amount, 0)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .lifetime), now: date(2026, 5, 1)).confirmedDiscounts, 0,
                       "worked out from a rate, so never shown as confirmed")
    }

    func testPurchaseBeforeTheFirstPassYearUsesTheEarliestPass() {
        let b = book([], [purchase("p", date(2024, 1, 1), paid: 90, basis: .legacy)],
                     [pass("first", start: date(2025, 1, 1), end: date(2026, 1, 1), food: d("0.10")),
                      pass("second", start: date(2026, 1, 1), food: d("0.15"))])
        XCTAssertEqual(b.discount(of: b.purchases[0]).amount, 10)
    }

    // MARK: Pass years

    func testRenewalSplitsYearsWithoutChangingHistory() {
        let renewed = date(2026, 1, 1, 0)
        let visits = [visit("a", date(2025, 5, 1), admission: 100), visit("b", date(2025, 12, 31), admission: 100),
                      visit("c", date(2026, 1, 1), admission: 100)]
        let b = book(visits, [], [pass("2025", cost: 150, start: date(2025, 1, 1, 0), end: renewed), pass("2026", cost: 900, start: renewed)])
        let now = date(2026, 2, 1)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .passYear), now: now).totalValue, 100)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .pastYears(passId: nil)), now: now).totalValue, 200)
        let past = b.summary(SavingsQuery(scope: .pastYears(passId: "2025")), now: now)
        XCTAssertEqual(past.netValue, 50)
        XCTAssertEqual(past.breakEvenDate, date(2025, 12, 31))
        let lifetime = b.summary(SavingsQuery(scope: .lifetime), now: now)
        XCTAssertEqual(lifetime.passCost, 1050)
        XCTAssertEqual(lifetime.totalValue, 300)

        let years = b.passYears(SavingsQuery(), now: now)
        XCTAssertEqual(years.map(\.pass.id), ["2025", "2026"])
        XCTAssertEqual(years.sum(\.summary.totalValue), lifetime.totalValue, "every visit is in exactly one year")
    }

    /// Years closed by earlier versions started at the first visit
    func testAPurchaseBeforeTheFirstVisitIsInTheFirstPassYear() {
        let visits = [visit("v", date(2025, 2, 1), admission: 100)]
        let purchases = [purchase("early", date(2025, 1, 5), paid: 90, discount: 10, basis: .confirmed),
                         purchase("sam", date(2024, 6, 1), paid: 90, discount: 10, basis: .confirmed, holder: "guest:Sam")]
        var b = book(visits, purchases, [pass("2026", start: date(2027, 1, 1), end: nil), pass("2025", start: date(2026, 1, 1), end: date(2027, 1, 1)),
                                         pass("2024", start: date(2025, 2, 1), end: date(2026, 1, 1))])
        b.startFirstYearsAtFirstEntry()
        XCTAssertEqual(b.passes.map(\.start), [date(2027, 1, 1), date(2026, 1, 1), date(2025, 1, 5)], "only the first year moves")
        let years = b.passYears(SavingsQuery(holders: ["self"]), now: date(2027, 2, 1))
        XCTAssertEqual(years.map(\.summary.totalValue), [110, 0, 0])
        XCTAssertEqual(years.sum(\.summary.totalValue),
                       b.summary(SavingsQuery(holders: ["self"], scope: .lifetime), now: date(2027, 2, 1)).totalValue)
    }

    func testUpgradePriceIsAddedOnceToLifetime() {
        let upgraded = date(2026, 6, 1, 0)
        let b = book([], [], [pass("silver", resort: universal, cost: 390, start: date(2026, 1, 1, 0), end: upgraded),
                              pass("gold", resort: universal, cost: 160, start: upgraded)])
        XCTAssertEqual(b.summary(SavingsQuery(scope: .lifetime), now: date(2026, 7, 1)).passCost, 550)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .passYear), now: date(2026, 7, 1)).passCost, 160)
    }

    func testMissingPriceHidesNetInsteadOfOverstatingIt() {
        let b = book([visit("v", date(2026, 6, 1))], [], [pass("priced"), pass("unpriced", resort: universal, cost: 0)])
        let s = b.summary(SavingsQuery(), now: date(2026, 6, 2))
        XCTAssertNil(s.netValue)
        XCTAssertNil(s.recovered)
        XCTAssertNil(s.breakEvenDate)
        XCTAssertFalse(s.hasPaidOff)
        XCTAssertEqual(s.passesMissingPrice.map(\.id), ["unpriced"])
        XCTAssertEqual(s.totalValue, 150, "the value itself is still known")
        XCTAssertNotNil(b.summary(SavingsQuery(resorts: [disney]), now: date(2026, 6, 2)).netValue)
    }

    func testTodayAndTripsHaveNoPassCost() {
        let b = book([visit("v", date(2026, 6, 1))], [], [pass()])
        XCTAssertNil(b.summary(SavingsQuery(scope: .today), now: date(2026, 6, 1)).passCost)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .today), now: date(2026, 6, 1)).totalValue, 150)
        XCTAssertEqual(b.summary(SavingsQuery(scope: .today), now: date(2026, 6, 2)).totalValue, 0)
        let trip = SavingsScope.range(start: date(2026, 5, 30, 0), end: date(2026, 6, 2, 0))
        XCTAssertEqual(b.summary(SavingsQuery(scope: trip), now: date(2026, 6, 9)).totalValue, 150)
    }

    // MARK: Break-even

    func testBreakEvenIsTheDayTheTotalReachesThePrice() {
        let b = book((1...8).map { visit("v\($0)", date(2026, 6, $0), admission: 100) }, [], [pass(cost: 500)])
        let s = b.summary(SavingsQuery(), now: date(2026, 6, 10))
        XCTAssertEqual(s.breakEvenDate, date(2026, 6, 5))
        XCTAssertTrue(s.hasPaidOff)
        XCTAssertNil(s.visitsToBreakEven)
    }

    func testRefundCanUndoBreakEven() {
        let b = book([visit("v", date(2026, 6, 1), admission: 495)],
                     [purchase("p", date(2026, 6, 2), paid: 45, discount: 5), purchase("r", date(2026, 6, 3), paid: -45, discount: -5)],
                     [pass(cost: 500)])
        XCTAssertNil(b.summary(SavingsQuery(), now: date(2026, 6, 4)).breakEvenDate)
    }

    func testVisitsToBreakEvenNeedsTwoVisits() {
        XCTAssertNil(SavingsBook.visitsToBreakEven(cost: 400, value: 100, visits: 1))
        XCTAssertEqual(SavingsBook.visitsToBreakEven(cost: 400, value: 100, visits: 4), 12)
        XCTAssertNil(SavingsBook.visitsToBreakEven(cost: 400, value: 400, visits: 4), "already there")
    }

    func testNoProjectionFromTooLittleData() {
        let two = book([visit("a", date(2026, 1, 1)), visit("b", date(2026, 3, 1))], [], [pass()])
        XCTAssertNil(two.summary(SavingsQuery(), now: date(2026, 4, 1)).projectedAnnual, "two visits")
        let sameWeek = book((1...4).map { visit("v\($0)", date(2026, 1, $0)) }, [], [pass()])
        XCTAssertNil(sameWeek.summary(SavingsQuery(), now: date(2026, 1, 6)).projectedAnnual, "five days")
        let spread = book((1...3).map { visit("v\($0)", date(2026, $0, 1), admission: 100) }, [], [pass(start: date(2026, 1, 1))])
        // 300 over 73 days → 1500 a year
        XCTAssertEqual(spread.summary(SavingsQuery(), now: date(2026, 3, 15)).projectedAnnual, 1500)
    }

    /// Spread over the days since the first pass, a newer one would look far too slow
    func testEachPassIsProjectedFromItsOwnStart() {
        let first = (1...3).map { visit("v\($0)", date(2026, $0, 1), admission: 100) }
        func household(_ when: Date) -> SavingsBook {
            book(first + [LedgerVisit(id: "sam", date: when, resort: first[0].resort, park: "EPCOT", admission: 84, holders: ["guest:Sam"])], [],
                 [pass(start: date(2026, 1, 1)), pass("sam", holder: "guest:Sam")])
        }
        let now = date(2026, 3, 15)
        // 300 over 73 days → 1500 a year, and 84 over 42 days → 730
        XCTAssertEqual(household(date(2026, 2, 1)).summary(SavingsQuery(), now: now).projectedAnnual, 2230)
        XCTAssertNil(household(date(2026, 3, 1)).summary(SavingsQuery(), now: now).projectedAnnual, "two weeks is too little to go by")
    }

    /// A discount somewhere you have no pass isn't what the other pass paid for
    func testValueWithoutAPassIsNotSetAgainstAnotherPass() {
        let here = visit("a", date(2026, 2, 1), admission: 100)
        let elsewhere = LedgerVisit(id: "b", date: date(2026, 2, 3), resort: "Somewhere Else", park: "", admission: 300, holders: here.holders)
        let summary = book([here, elsewhere], [], [pass(cost: 400)]).summary(SavingsQuery(), now: date(2026, 3, 1))
        XCTAssertEqual(summary.totalValue, 400, "it's still value, and still shown")
        XCTAssertEqual(summary.valueWithoutPass, 300)
        XCTAssertEqual(summary.netValue, -300)
        XCTAssertFalse(summary.hasPaidOff)
        XCTAssertNil(summary.breakEvenDate)
        XCTAssertEqual(summary.visits, 2)
        XCTAssertEqual(summary.costPerVisit, 400, "one visit was on the pass")
    }

    // MARK: Trends

    func testMonthsIncludeQuietOnes() {
        let b = book([visit("a", date(2026, 1, 5)), visit("b", date(2026, 1, 5)), visit("c", date(2026, 4, 2))],
                     [purchase("p", date(2026, 1, 9), paid: 20, basis: .none)])
        let months = b.months(SavingsQuery(scope: .lifetime), now: date(2026, 5, 1))
        XCTAssertEqual(months.count, 4)
        XCTAssertEqual(months.map(\.visits), [1, 0, 0, 1])
        XCTAssertEqual(months.map(\.value), [300, 0, 0, 150])
        XCTAssertEqual(months[0].spent, 20)
    }

    func testCumulativeEndsAtTheTotal() {
        let b = book([visit("a", date(2026, 1, 5)), visit("b", date(2026, 1, 9))], [purchase("p", date(2026, 1, 9), paid: 9, discount: 1)])
        let points = b.cumulative(SavingsQuery(scope: .lifetime), now: date(2026, 5, 1))
        XCTAssertEqual(points.map(\.total), [150, 301])
    }

    func testMilestones() {
        let b = book((1...10).map { visit("v\($0)", date(2025, 3, $0), admission: 100) }, [], [pass("Gold", cost: 300)])
        let kinds = b.milestones(now: date(2026, 4, 1)).map(\.kind)
        XCTAssertTrue(kinds.contains(.firstVisit))
        XCTAssertTrue(kinds.contains(.visits(10)))
        XCTAssertFalse(kinds.contains(.visits(25)))
        XCTAssertTrue(kinds.contains(.saved(500)))
        XCTAssertTrue(kinds.contains(.saved(1_000)))
        XCTAssertTrue(kinds.contains(.breakEven(passName: "Gold")))
        XCTAssertTrue(kinds.contains(.anniversary(years: 1)))
    }

    func testLargeHistoryIsFast() {
        let start = date(2020, 1, 1)
        let visits = (0..<1_500).map { visit("v\($0)", calendar.date(byAdding: .day, value: $0, to: start)!) }
        let purchases = (0..<6_000).map { purchase("p\($0)", calendar.date(byAdding: .hour, value: $0 * 6, to: start)!, paid: 20, discount: 2) }
        let b = book(visits, purchases, [pass("old", start: start, end: date(2022, 1, 1)), pass()])
        let began = Date()
        XCTAssertGreaterThan(b.summary(SavingsQuery(), now: date(2026, 1, 1)).totalValue, 0)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
    }
}

final class VisitRulesTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_780_000_000)
    private func visit(_ id: String, park: String, holders: [String] = ["self"], admission: Decimal = 150) -> LedgerVisit {
        LedgerVisit(id: id, date: day, resort: "Disney", park: park, admission: admission, holders: holders)
    }

    func testFirstVisitOfTheDay() {
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "EPCOT", holders: ["self"], existing: []), .new)
    }

    func testSameParkSameDayIsADuplicate() {
        let existing = [visit("a", park: "Magic Kingdom Park")]
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "Magic Kingdom", holders: ["self"], existing: existing),
                       .duplicate(visitId: "a"))
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "Magic Kingdom", holders: ["self"], existing: existing, excluding: "a"),
                       .new, "editing a visit doesn't clash with itself")
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "Magic Kingdom", holders: ["guest:Sam"], existing: existing),
                       .new, "someone else's visit")
        XCTAssertEqual(VisitRules.check(date: day.addingTimeInterval(86_400), resort: "Disney", park: "Magic Kingdom", holders: ["self"], existing: existing), .new)
        XCTAssertEqual(VisitRules.check(date: day, resort: "Universal", park: "Magic Kingdom", holders: ["self"], existing: existing), .new)
    }

    /// One person was logged already; adding the other mustn't count the first again
    func testSomeoneJoiningAddsOnlyThemselves() {
        let check = VisitRules.check(date: day, resort: "Disney", park: "EPCOT", holders: ["self", "guest:Sam"],
                                     existing: [visit("1", park: "EPCOT")])
        XCTAssertEqual(check, .joining(logged: ["self"], hopping: [], visitId: "1"))
        let plan = VisitRules.plan(holders: ["self", "guest:Sam"], admission: 150, method: .published, parking: 0, parkingHolders: [],
                                   check: check, countHopAdmission: false)
        XCTAssertEqual(plan.map(\.holders), [["guest:Sam"]])
        XCTAssertEqual(plan.sum(\.total), 150)
    }

    /// Me at EPCOT, Sam at Magic Kingdom, then both at EPCOT: nobody's ticket counts twice
    func testSomeoneHoppingInAddsNoSecondTicket() {
        let existing = [visit("1", park: "EPCOT"), visit("2", park: "Magic Kingdom", holders: ["guest:Sam"])]
        let check = VisitRules.check(date: day, resort: "Disney", park: "EPCOT", holders: ["self", "guest:Sam"], existing: existing)
        XCTAssertEqual(check, .joining(logged: ["self"], hopping: ["guest:Sam"], visitId: "1"))
        let plan = VisitRules.plan(holders: ["self", "guest:Sam"], admission: 150, method: .published, parking: 0, parkingHolders: [],
                                   check: check, countHopAdmission: false)
        XCTAssertEqual(plan.map(\.holders), [["guest:Sam"]])
        XCTAssertEqual(plan.sum(\.total), 0)
    }

    func testSecondParkIsAHop() {
        let existing = [visit("a", park: "EPCOT")]
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "Hollywood Studios", holders: ["self", "guest:Sam"], existing: existing),
                       .parkHop(holders: ["self"], visitId: "a"))
        let uncounted = [visit("a", park: "EPCOT", admission: 0)]
        XCTAssertEqual(VisitRules.check(date: day, resort: "Disney", park: "Hollywood Studios", holders: ["self"], existing: uncounted), .new,
                       "nothing counted yet today, so this one can be")
    }

    func testSplitForAPartialHop() {
        let split = VisitRules.split(holders: ["self", "guest:Sam"], alreadyCounted: ["self"])
        XCTAssertEqual(split.counted, ["guest:Sam"])
        XCTAssertEqual(split.hopping, ["self"])
    }

    func testAdmissionPreferences() {
        XCTAssertEqual(AdmissionPreference().value(published: 184).amount, 184)
        XCTAssertEqual(AdmissionPreference().value(published: nil).method, .unknown, "no price: nothing is made up")
        XCTAssertEqual(AdmissionPreference().value(published: nil).amount, 0)
        let multi = AdmissionPreference(method: .multiDay, multiDayTotal: 500, multiDayDays: 4)
        XCTAssertEqual(multi.value(published: 184).amount, 125)
        XCTAssertEqual(multi.value(published: 184).method, .multiDay)
        XCTAssertEqual(AdmissionPreference(method: .multiDay).value(published: 184).method, .published, "not filled in yet")
        XCTAssertEqual(AdmissionPreference(method: .custom, customValue: 75).value(published: 184).amount, 75)
        XCTAssertEqual(AdmissionPreference(method: .excluded).value(published: 184).amount, 0)
    }
}

final class ActivityFeedTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private func date(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    private func item(_ id: String, _ kind: ActivityItem.Kind, _ when: Date, park: String = "EPCOT", title: String = "Lunch",
                      note: String = "", holders: [String] = ["self"], spent: Decimal = 0, saved: Decimal = 0) -> ActivityItem {
        ActivityItem(id: id, kind: kind, date: when, resort: "Disney", park: park, title: title, note: note, holders: holders,
                     spent: spent, saved: saved)
    }

    func testGroupsByDayNewestFirstWithTotals() {
        let groups = ActivityFeed.groups([item("a", .dining, date(6, 1, 9), spent: 10, saved: 1), item("b", .dining, date(6, 1, 18), spent: 20, saved: 2),
                                          item("c", .visit, date(6, 2), saved: 150)], by: .day, calendar: calendar)
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["c"], ["b", "a"]])
        XCTAssertEqual(groups[1].spent, 30)
        XCTAssertEqual(groups[1].saved, 3)
    }

    func testTripsSplitOnALongGap() {
        let groups = ActivityFeed.groups([item("a", .visit, date(1, 1)), item("b", .visit, date(1, 4)), item("c", .visit, date(3, 1))],
                                         by: .trip, calendar: calendar)
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["c"], ["b", "a"]])
    }

    func testFilters() {
        let dinner = item("a", .dining, date(6, 1), title: "Sci-Fi Dine-In", note: "Birthday")
        let ride = item("b", .ride, date(6, 2), park: "Magic Kingdom", title: "Space Mountain", holders: [])
        XCTAssertTrue(ActivityFilter().matches(dinner))
        XCTAssertFalse(ActivityFilter(kinds: [.ride]).matches(dinner))
        XCTAssertTrue(ActivityFilter(search: "sci birthday").matches(dinner), "location and note")
        XCTAssertFalse(ActivityFilter(search: "churro").matches(dinner))
        XCTAssertFalse(ActivityFilter(holders: ["guest:Sam"]).matches(dinner))
        XCTAssertTrue(ActivityFilter(holders: ["guest:Sam"]).matches(ride), "rides aren't tied to a person")
        XCTAssertFalse(ActivityFilter(parks: ["EPCOT"]).matches(ride))
        XCTAssertFalse(ActivityFilter(from: date(6, 2, 0)).matches(dinner))
        XCTAssertFalse(ActivityFilter(to: date(6, 2, 0)).matches(ride))
        XCTAssertEqual(ActivityFilter(kinds: [.ride], from: date(6, 1)).activeCount, 2)
    }

    func testSpendingKinds() {
        XCTAssertEqual(ActivityItem.Kind(spending: "Food"), .dining)
        XCTAssertEqual(ActivityItem.Kind(spending: "Hotel"), .hotel)
        XCTAssertEqual(ActivityItem.Kind(spending: "Lightning Lane"), .other)
    }
}
