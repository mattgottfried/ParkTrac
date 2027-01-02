import XCTest
@testable import ParkTrac

/// Which days are "this trip".
final class TripWindowTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private func day(_ d: Int, hour: Int = 12, month: Int = 3) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: d, hour: hour))!
    }
    private func window(planned: (start: Date, end: Date)? = nil, _ dates: [Date], now: Date) -> TripWindow? {
        TripWindow.current(planned: planned, loggedDates: dates, now: now, calendar: calendar)
    }

    func testPlannedTripCoversItsLastDay() {
        let w = window(planned: (start: day(8, hour: 15), end: day(12, hour: 9)), [], now: day(12, hour: 22))
        XCTAssertEqual(w, TripWindow(start: day(8, hour: 0), end: day(13, hour: 0)))
        XCTAssertNil(window(planned: (start: day(8), end: day(12)), [], now: day(13)), "over, and nothing logged")
        XCTAssertNil(window(planned: (start: day(20), end: day(24)), [], now: day(13)), "not started")
    }

    func testLoggedDaysMakeATripWithoutAPlan() {
        // The 4th and 5th are rest days; January is another trip
        let w = window([day(2), day(3), day(6), day(6, hour: 20), day(5, month: 1)], now: day(7))
        XCTAssertEqual(w?.start, day(2, hour: 0))
        XCTAssertEqual(w?.end, day(8, hour: 0))
    }

    func testBetweenTripsThereIsNone() {
        XCTAssertNil(window([day(2), day(3)], now: day(20)))
        XCTAssertNil(window([], now: day(20)))
        XCTAssertNil(window([day(25)], now: day(20)), "a future date isn't a trip under way")
    }
}

/// What another tier would have saved on this year's spending.
final class UpgradeMathTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func d(_ text: String) -> Decimal { Decimal(string: text)! }
    private func book(food: Decimal, merch: Decimal, _ purchases: [LedgerPurchase]) -> SavingsBook {
        SavingsBook(visits: [], purchases: purchases,
                    passes: [LedgerPass(id: "p", resort: "Universal Orlando", holder: "self", cost: 500, foodRate: food, merchRate: merch)])
    }
    private func purchase(_ category: String, paid: Decimal, discount: Decimal?) -> LedgerPurchase {
        LedgerPurchase(id: UUID().uuidString, date: now.addingTimeInterval(-86_400), resort: "Universal Orlando", category: category, paid: paid,
                       discount: discount, basis: discount == nil ? .none : .confirmed, holder: "self")
    }
    private func extra(_ book: SavingsBook, food: Decimal, merch: Decimal) -> Decimal {
        book.extraDiscount(resort: "Universal Orlando", holder: "self", foodRate: food, merchRate: merch, now: now)
    }

    func testADiscountThatWasAlreadyBetterAddsNothing() {
        // 20% off at a place where the pass usually gives 10%. 15% would have been worse.
        let b = book(food: d("0.1"), merch: d("0.1"), [purchase(SpendCategory.food, paid: 80, discount: 20)])
        XCTAssertEqual(extra(b, food: d("0.15"), merch: d("0.15")), 0)
    }

    func testTaxAndTipWouldNotHaveBeenDiscounted() {
        var lunch = purchase(SpendCategory.food, paid: d("37.95"), discount: nil)   // $30 + $1.95 tax + $6 tip
        lunch.extras = d("7.95")
        XCTAssertEqual(extra(book(food: 0, merch: 0, [lunch]), food: d("0.1"), merch: d("0.1")), 3)
    }

    func testComparesPricesBeforeTheDiscount() {
        // $100 of food at 10% → $90 paid. At 15% it's $5 more.
        let b = book(food: d("0.1"), merch: d("0.1"), [purchase(SpendCategory.food, paid: 90, discount: 10)])
        XCTAssertEqual(extra(b, food: d("0.15"), merch: d("0.15")), 5)
    }

    func testPassWithNoDiscountCountsWhatWasPaid() {
        let b = book(food: 0, merch: 0, [purchase(SpendCategory.merchandise, paid: 40, discount: 0)])
        XCTAssertEqual(extra(b, food: 0, merch: d("0.1")), 4)
    }

    func testLeavesOutWhatDoesNotQualify() {
        let b = book(food: d("0.1"), merch: d("0.1"), [
            purchase(SpendCategory.food, paid: 50, discount: 0),      // this place gives no discount
            purchase(SpendCategory.hotel, paid: 300, discount: nil),  // rates here don't follow the tier
        ])
        XCTAssertEqual(extra(b, food: d("0.2"), merch: d("0.2")), 0)
    }
}

/// Reading amounts off a receipt.
final class ReceiptParserTests: XCTestCase {
    private func d(_ text: String) -> Decimal { Decimal(string: text)! }

    func testRestaurantReceipt() {
        let figures = ReceiptParser.parse([
            "LE CELLIER STEAKHOUSE", "2 Filet Mignon 118.00", "1 Poutine 14.00", "Subtotal 132.00",
            "Annual Pass 10% -13.20", "Sales Tax 7.72", "Tip 24.00", "Total 150.52",
        ])
        XCTAssertEqual(figures, ReceiptFigures(total: d("150.52"), tax: d("7.72"), tip: 24, discount: d("13.20")))
    }

    func testAmountOnTheNextLine() {
        XCTAssertEqual(ReceiptParser.parse(["TOTAL", "$1,204.15"]).total, d("1204.15"))
    }

    func testSeveralDiscountsAddUp() {
        XCTAssertEqual(ReceiptParser.parse(["Passholder Disc 2.50-", "Passholder Disc 4.00-"]).discount, d("6.50"))
    }

    func testIgnoresSuggestedTipsAndSubtotals() {
        let figures = ReceiptParser.parse(["SUB TOTAL 40.00", "Suggested tip 20% 8.00", "Total 42.60"])
        XCTAssertNil(figures.tip)
        XCTAssertEqual(figures.total, d("42.60"))
    }

    func testNothingReadable() {
        XCTAssertTrue(ReceiptParser.parse([]).isEmpty)
        XCTAssertTrue(ReceiptParser.parse(["Thank you!", "12/24/2026 18:05", "Table 14"]).isEmpty)
    }
}

/// Every screen asks the ledger for totals while drawing, so it has to stay quick after years of use.
final class LedgerSpeedTests: XCTestCase {
    func testTenYearsOfRecords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let visits = (0..<1_500).map { i in
            LedgerVisit(id: "v\(i)", date: now.addingTimeInterval(Double(-i) * 2 * 86_400), resort: "Walt Disney World", park: "EPCOT", admission: 189,
                        admissionMethod: .published, holders: ["self", "guest:Sam"], parking: 30, parkingHolders: ["self"], title: "EPCOT")
        }
        let purchases = (0..<8_000).map { i in
            LedgerPurchase(id: "p\(i)", date: now.addingTimeInterval(Double(-i) * 0.4 * 86_400), resort: "Walt Disney World", category: SpendCategory.food,
                           paid: 45, discount: 5, basis: .confirmed, holder: "self", title: "Lunch")
        }
        let passes = ["self", "guest:Sam"].map { LedgerPass(id: $0, resort: "Walt Disney World", holder: $0, cost: 1099) }
        let book = SavingsBook(visits: visits, purchases: purchases, passes: passes)
        let start = Date()
        let summary = book.summary(SavingsQuery(scope: .lifetime), now: now)
        let seconds = Date().timeIntervalSince(start)
        XCTAssertEqual(summary.totalValue, 1_500 * (189 * 2 + 30) + 8_000 * 5)
        print("LEDGER SPEED: 1,500 visits and 8,000 purchases summed in \(Int(seconds * 1_000)) ms")
        XCTAssertLessThan(seconds, 2, "even in an unoptimized test build")
    }
}
