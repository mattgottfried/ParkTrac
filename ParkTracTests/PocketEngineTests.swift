import XCTest
@testable import ParkTrac

/// The passholder tools' arithmetic, calendars, records, drafts and search (ParkTrac/Pocket).
/// Pure values only, so these run without a database or a simulator screen.
final class PocketEngineTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let germany = Locale(identifier: "de_DE")
    private let disney = ParkGroup.disney.rawValue
    private let universal = ParkGroup.universal.rawValue

    /// An Orlando date and time
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        PocketMath.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    // MARK: Amounts

    func testHandoffExample() throws {
        let subtotal = try XCTUnwrap(PocketMath.amount("79.99", locale: us))
        let quote = try XCTUnwrap(PocketMath.quote(subtotal: subtotal, percent: 20))
        XCTAssertEqual(quote.saved, 16)
        XCTAssertEqual(quote.paid, decimal("63.99"))
    }

    func testRoundsHalfACentUp() throws {
        // 15% of 0.10 is 1.5 cents; 15% of 24.90 is 3.735
        XCTAssertEqual(PocketMath.quote(subtotal: decimal("0.10"), percent: 15)?.saved, decimal("0.02"))
        XCTAssertEqual(PocketMath.quote(subtotal: decimal("24.90"), percent: 15)?.saved, decimal("3.74"))
    }

    func testTaxTipAndExcludedItemsNeverChangeTheDiscount() throws {
        let plain = try XCTUnwrap(PocketMath.quote(subtotal: 100, percent: 20))
        let full = try XCTUnwrap(PocketMath.quote(subtotal: 100, percent: 20, excluded: 30, tax: decimal("7.15"), tip: 18))
        XCTAssertEqual(full.saved, plain.saved)
        XCTAssertEqual(full.paid, 80)
        XCTAssertEqual(full.extras, decimal("55.15"))
        XCTAssertEqual(full.total, decimal("135.15"))
    }

    func testQuoteRefusesNumbersThatMakeNoSense() {
        XCTAssertNil(PocketMath.quote(subtotal: 0, percent: 20))
        XCTAssertNil(PocketMath.quote(subtotal: 10, percent: -1))
        XCTAssertNil(PocketMath.quote(subtotal: 10, percent: 101))
        XCTAssertNil(PocketMath.quote(subtotal: 10, percent: 10, tip: -1))
        XCTAssertEqual(PocketMath.quote(subtotal: 10, percent: 100)?.paid, 0)
        XCTAssertEqual(PocketMath.quote(subtotal: 10, percent: 0)?.saved, 0)
    }

    func testAmountsReadTheWayTheyAreWrittenHere() {
        XCTAssertEqual(PocketMath.amount("$1,234.50", locale: us), decimal("1234.5"))
        XCTAssertEqual(PocketMath.amount(" 12 ", locale: us), 12)
        XCTAssertEqual(PocketMath.amount(".99", locale: us), decimal("0.99"))
        XCTAssertEqual(PocketMath.amount("5.", locale: us), 5)
        XCTAssertEqual(PocketMath.amount("1.234,50", locale: germany), decimal("1234.5"))
        XCTAssertEqual(PocketMath.amount("79,99", locale: germany), decimal("79.99"))
        XCTAssertEqual(PocketMath.amount("٧٩", locale: us), 79)
    }

    func testUnclearAmountsAreRefusedNotGuessed() {
        for text in ["", " ", "$", ".", "abc", "12a", "-5", "1,50", "12,34,567", "1.2.3", "9.999", "1000000", "½"] {
            XCTAssertNil(PocketMath.amount(text, locale: us), text)
        }
        XCTAssertNil(PocketMath.amount("79.99", locale: germany))
    }

    func testTypedAmountsReadBack() {
        for locale in [us, germany, Locale(identifier: "fr_FR"), Locale(identifier: "en_IN")] {
            for value in ["0.5", "23.99", "1234.5", "88"] {
                let text = PocketMath.typed(decimal(value), locale: locale)
                XCTAssertEqual(PocketMath.amount(text, locale: locale), decimal(value), "\(locale.identifier) \(text)")
            }
        }
        XCTAssertEqual(PocketMath.typed(63.99, locale: us), "63.99")
    }

    func testEstimatedDiscountMatchesPassSavingsFormula() {
        XCTAssertEqual(PocketMath.estimatedDiscount(paid: 80, rate: 0.2), 20, accuracy: 0.0001)
        XCTAssertEqual(PocketMath.estimatedDiscount(paid: 80, rate: 0), 0)
        XCTAssertEqual(PocketMath.estimatedDiscount(paid: 80, rate: 1), 0)
    }

    func testHiddenAmountsShowNoDigits() {
        XCTAssertEqual(PocketMath.money(1234.5, hidden: true), PocketMath.hiddenAmount)
        XCTAssertNil(PocketMath.money(decimal("12.34"), hidden: true).rangeOfCharacter(from: .decimalDigits))
    }

    // MARK: Ledger

    private func sample() -> PocketLedger {
        let guest = PassHolders.guestKey("Sam")
        return PocketLedger(
            visits: [
                PocketVisit(ref: 0, date: at(2026, 12, 31, 22), resort: disney, place: "EPCOT", gate: 180,
                            holders: [PassHolders.me, guest], parking: 35, parkingType: "Standard", parkingHolders: [PassHolders.me]),
                PocketVisit(ref: 1, date: at(2027, 1, 1, 9), resort: universal, place: "Epic Universe", gate: 150,
                            holders: [guest], parking: 32, parkingType: "Standard", parkingHolders: [guest]),
            ],
            purchases: [
                PocketPurchase(ref: 0, date: at(2026, 12, 31, 23, 30), resort: disney, category: "Merchandise",
                               place: "MouseGear", amount: 80, eligible: true),
                PocketPurchase(ref: 1, date: at(2027, 1, 1, 0, 30), resort: disney, category: "Food",
                               place: "Popcorn", amount: 6),
                PocketPurchase(ref: 2, date: at(2027, 1, 1, 13), resort: universal, category: "Food",
                               place: "Mythos", amount: 85, eligible: true, holder: guest),
            ],
            rides: [
                PocketRide(ref: 0, date: at(2026, 12, 31, 20), resort: disney, name: "Test Track", park: "EPCOT"),
                PocketRide(ref: 1, date: at(2026, 12, 31, 21, 30), resort: disney, name: "Soarin'", park: "EPCOT"),
            ],
            rates: [PocketLedger.rateKey(resort: disney, holder: PassHolders.me): PocketRates(food: 0.1, merch: 0.2),
                    PocketLedger.rateKey(resort: universal, holder: guest): PocketRates(food: 0.15, merch: 0.15)])
    }

    func testHouseholdTotalsCountEveryTicketAndParkingOnce() {
        let totals = sample().totals
        XCTAssertEqual(totals.gate, 180 * 2 + 150, accuracy: 0.001)
        XCTAssertEqual(totals.parking, 67, accuracy: 0.001)
        XCTAssertEqual(totals.discounts, 20 + 15, accuracy: 0.001)
        XCTAssertEqual(totals.spent, 171, accuracy: 0.001)
        XCTAssertEqual(totals.visits, 2)
    }

    func testOnePersonGetsTheirTicketAndOnlyTheirParking() {
        let guest = PassHolders.guestKey("Sam")
        let mine = sample().filtered(resort: disney, holder: PassHolders.me).totals
        XCTAssertEqual(mine.gate, 180)
        XCTAssertEqual(mine.parking, 35)
        XCTAssertEqual(mine.discounts, 20, accuracy: 0.001)
        let theirs = sample().filtered(resort: disney, holder: guest).totals
        XCTAssertEqual(theirs.gate, 180)
        XCTAssertEqual(theirs.parking, 0)
        XCTAssertEqual(theirs.purchases, 0)
        // Everyone's shares add back up to the household total
        let all = sample().filtered(resort: disney).totals
        XCTAssertEqual(mine.gate + theirs.gate, all.gate, accuracy: 0.001)
        XCTAssertEqual(mine.parking + theirs.parking, all.parking, accuracy: 0.001)
    }

    func testParkingCanBeCreditedToMoreThanOnePass() {
        let sam = PassHolders.guestKey("Sam")
        let visit = PocketVisit(ref: 0, date: .now, resort: disney, place: "EPCOT", gate: 100,
                                holders: [PassHolders.me, sam], parking: 35, parkingHolders: [PassHolders.me, sam])
        let ledger = PocketLedger(visits: [visit], purchases: [], rides: [], rates: [:])
        XCTAssertEqual(ledger.totals.parking, 70)
        XCTAssertEqual(ledger.filtered(holder: sam).totals.value, 135)
    }

    func testASavedDiscountIsUsedInsteadOfTheEstimate() {
        let rates = [PocketLedger.rateKey(resort: disney, holder: PassHolders.me): PocketRates(food: 0.1, merch: 0.2)]
        let guess = PocketPurchase(ref: 0, date: .now, resort: disney, category: "Merchandise", place: "", amount: 80, eligible: true)
        var receipt = guess
        receipt.savedDiscount = 12.5
        receipt.isConfirmed = true
        var none = guess
        none.savedDiscount = 0
        let totals = PocketLedger(visits: [], purchases: [guess, receipt, none], rides: [], rates: rates).totals
        XCTAssertEqual(totals.discounts, 32.5, accuracy: 0.001)
        XCTAssertEqual(totals.confirmed, 12.5, accuracy: 0.001)
    }

    func testParkingOnAnotherPersonsVisitStillCounts() {
        let visit = PocketVisit(ref: 0, date: at(2027, 1, 2), resort: disney, place: "EPCOT", gate: 180,
                                holders: [PassHolders.guestKey("Sam")], parking: 35, parkingHolders: [PassHolders.me])
        let mine = PocketLedger(visits: [visit]).filtered(holder: PassHolders.me).totals
        XCTAssertEqual(mine.visits, 1)
        XCTAssertEqual(mine.gate, 0)
        XCTAssertEqual(mine.parking, 35)
    }

    func testDaysSplitAtMidnightInOrlandoAcrossTheYear() throws {
        let days = sample().days()
        XCTAssertEqual(days.count, 2)
        let eve = try XCTUnwrap(days[at(2026, 12, 31, 0)]), newYear = try XCTUnwrap(days[at(2027, 1, 1, 0)])
        XCTAssertEqual(eve.visits.count, 1)
        XCTAssertEqual(eve.purchases.map(\.ref), [0])
        XCTAssertEqual(eve.rides.count, 2)
        XCTAssertEqual(newYear.purchases.map(\.ref), [1, 2])
        XCTAssertEqual(newYear.resorts, [.disney, .universal])
        XCTAssertEqual(eve.rideSpan ?? 0, 5400, accuracy: 0.1)
    }

    func testPurchaseOrRideWithoutAVisitStillMakesADay() {
        let only = PocketLedger(purchases: [PocketPurchase(ref: 0, date: at(2026, 5, 5), resort: disney, category: "Food", place: "Churro", amount: 7)])
        XCTAssertEqual(only.days()[at(2026, 5, 5, 0)]?.totals.entries, 1)
    }

    func testParkHoppingIsOneVisitAndTwoResortsAreTwo() {
        func visit(_ ref: Int, _ day: Int, _ resort: String, _ park: String, gate: Double = 0) -> PocketVisit {
            PocketVisit(ref: ref, date: at(2027, 1, day, 9 + ref), resort: resort, place: park, gate: gate, holders: [PassHolders.me])
        }
        let ledger = PocketLedger(visits: [visit(0, 2, disney, "EPCOT", gate: 180), visit(1, 2, disney, "Magic Kingdom"),
                                           visit(2, 2, universal, "Epic Universe", gate: 150), visit(3, 3, disney, "EPCOT", gate: 170)])
        XCTAssertEqual(ledger.totals.visits, 3)
        XCTAssertEqual(ledger.filtered(resort: disney).totals.visits, 2)
        XCTAssertEqual(ledger.days()[at(2027, 1, 2, 0)]?.totals.visits, 2)
        XCTAssertEqual(ledger.totals.gate, 500)
    }

    func testEditingARecordMovesItsDay() {
        var ledger = sample()
        ledger.purchases[0] = PocketPurchase(ref: 0, date: at(2026, 11, 2), resort: disney, category: "Merchandise",
                                             place: "MouseGear", amount: 40, eligible: false)
        XCTAssertEqual(ledger.days()[at(2026, 12, 31, 0)]?.purchases.count, 0)
        XCTAssertEqual(ledger.days()[at(2026, 11, 2, 0)]?.totals.spent, 40)
        XCTAssertEqual(ledger.filtered(resort: disney).totals.discounts, 0)
    }

    func testRenewalDayBelongsToTheNewPassYear() {
        let ledger = sample()
        let renewed = PocketMath.day(at(2027, 1, 1))
        XCTAssertEqual(ledger.filtered(from: renewed).totals.visits, 1)
        XCTAssertEqual(ledger.filtered(to: renewed).totals.visits, 1)
    }

    @MainActor func testFavoriteRestaurantIsTheOneYouRated() {
        let rated = BucketRestaurant(name: "Space 220", park: "EPCOT", resort: ParkGroup.disney.rawValue, category: "Table Service",
                                     isVisited: true, mattRating: 5, wifeRating: 4)
        let ratings = PocketRecords.ratings([rated])
        XCTAssertEqual(ratings.first?.rating, 4.5)
        XCTAssertTrue(PocketRecords.ratings([rated], resort: ParkGroup.universal.rawValue).isEmpty)
        XCTAssertEqual(PocketRecords.favoriteRestaurant(ratings, ledger: PocketLedger(visits: [], purchases: [], rides: [])).text, "Space 220")
    }

    func testEmptyLedger() {
        let empty = PocketLedger()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.totals, PocketTotals())
        XCTAssertTrue(empty.days().isEmpty)
        XCTAssertTrue(PocketRecords.build(ledger: empty).allSatisfy { !$0.hasValue && !$0.detail.isEmpty })
        XCTAssertTrue(PocketCharts.cumulativeValue(ledger: empty).isEmpty)
        XCTAssertFalse(PocketYearComparison.build(ledger: empty).hasPrevious)
    }

    // MARK: Calendar

    func testMonthGridLinesUp() {
        // January 2027 starts on a Friday
        let sunday = PocketCalendarModel.grid(month: at(2027, 1, 15), firstWeekday: 1)
        XCTAssertEqual(sunday.prefix { $0 == nil }.count, 5)
        XCTAssertEqual(sunday.compactMap { $0 }.count, 31)
        XCTAssertEqual(PocketCalendarModel.grid(month: at(2027, 1, 15), firstWeekday: 2).prefix { $0 == nil }.count, 4)
        XCTAssertEqual(PocketCalendarModel.grid(month: at(2028, 2, 1), firstWeekday: 1).compactMap { $0 }.count, 29)
    }

    func testMonthsThatChangeClocksKeepWholeDays() {
        for month in [at(2026, 3, 1), at(2026, 11, 1)] {
            let days = PocketCalendarModel.grid(month: month, firstWeekday: 1).compactMap { $0 }
            XCTAssertEqual(Set(days.map(PocketMath.day)).count, days.count)
            XCTAssertTrue(days.allSatisfy { PocketMath.day($0) == $0 })
        }
    }

    func testMonthTotalsStopAtTheMonth() {
        let days = sample().days()
        XCTAssertEqual(PocketCalendarModel.totals(month: at(2026, 12, 5), days: days).spent, 80)
        XCTAssertEqual(PocketCalendarModel.totals(month: at(2027, 1, 5), days: days).spent, 91)
        XCTAssertEqual(PocketCalendarModel.totals(month: at(2027, 2, 5), days: days), PocketTotals())
    }

    func testHeatmapYear() {
        let year = PocketCalendarModel.heatYear(2026, days: sample().days(), firstWeekday: 1)
        XCTAssertEqual(year.count, 12)
        XCTAssertEqual(year.last?.activeDays, 1)
        XCTAssertEqual(year.last?.entries, 4)
        XCTAssertEqual([0, 1, 2, 3, 4, 7, 8].map(PocketCalendarModel.heat), [0, 1, 2, 2, 3, 3, 4])
        XCTAssertEqual(PocketCalendarModel.years(days: sample().days(), now: at(2027, 1, 1)), [2027, 2026])
    }

    // MARK: Records

    func testRecords() throws {
        let records = Dictionary(uniqueKeysWithValues: PocketRecords.build(
            ledger: sample(), restaurants: [.init(name: "Le Cellier", rating: 4.5), .init(name: "Unrated", rating: 0)],
            passes: [.init(name: "Incredi-Pass", value: 235), .init(name: "Gold Pass", value: 197)],
            now: at(2027, 1, 1, 15)).map { ($0.kind, $0) })
        XCTAssertEqual(records.count, PocketRecord.Kind.allCases.count)
        XCTAssertEqual(records[.topPark]?.text, "EPCOT")
        XCTAssertEqual(records[.topPark]?.entries, PocketEntries(visits: [0], rides: [0, 1]))
        XCTAssertEqual(records[.favoriteRestaurant]?.text, "Le Cellier")
        XCTAssertEqual(try XCTUnwrap(records[.biggestSpendingDay]?.money), 91, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(records[.biggestSavingsDay]?.money), 415, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(records[.averageSpend]?.money), 85.5, accuracy: 0.001)
        XCTAssertEqual(records[.loggedHours]?.text, "1.5 h")
        XCTAssertEqual(records[.monthlyStreak]?.text, "2 months")
        XCTAssertEqual(records[.bestPass]?.money, 235)
    }

    func testAOneParkTicketForEitherUniversalParkNamesNeither() {
        XCTAssertNil(PocketRecords.park(in: "Studios / Islands of Adventure"))
        XCTAssertEqual(PocketRecords.park(in: "Disney's Animal Kingdom Theme Park"), "Animal Kingdom")
        XCTAssertNil(PocketRecords.park(in: "Christmas party"))
    }

    func testStreakSurvivesAMonthThatHasOnlyJustStarted() {
        let active: Set<Date> = [at(2026, 11, 1, 0), at(2026, 12, 1, 0), at(2026, 9, 1, 0)]
        XCTAssertEqual(PocketRecords.streak(active, now: at(2027, 1, 1)).count, 2)
        XCTAssertEqual(PocketRecords.streak(active, now: at(2027, 2, 1)).count, 0)
    }

    func testYearOverYearComparesTheSameStretch() {
        func buy(_ ref: Int, _ date: Date) -> PocketPurchase {
            PocketPurchase(ref: ref, date: date, resort: disney, category: "Food", place: "", amount: 10)
        }
        let ledger = PocketLedger(purchases: [buy(0, at(2027, 2, 10, 20)), buy(1, at(2026, 2, 10, 20)),
                                              buy(2, at(2026, 2, 11)), buy(3, at(2026, 12, 25)), buy(4, at(2025, 2, 1))])
        let comparison = PocketYearComparison.build(ledger: ledger, now: at(2027, 2, 10, 21))
        XCTAssertEqual(comparison.year, 2027)
        XCTAssertEqual(comparison.current.spent, 10)
        XCTAssertEqual(comparison.previous.spent, 10)
    }

    func testCumulativeValueStartsAtZeroAndOnlyRises() {
        let points = PocketCharts.cumulativeValue(ledger: sample(), from: at(2026, 12, 1), now: at(2027, 1, 2))
        XCTAssertEqual(points.first?.value, 0)
        XCTAssertEqual(points.last?.value ?? 0, sample().totals.value, accuracy: 0.001)
        XCTAssertTrue(zip(points, points.dropFirst()).allSatisfy { $0.value <= $1.value && $0.date < $1.date })
    }

    func testMonthsIncludeEmptyOnes() {
        let months = PocketCharts.months(ledger: sample(), count: 3, now: at(2027, 1, 1))
        XCTAssertEqual(months.map { PocketMath.calendar.component(.month, from: $0.id) }, [11, 12, 1])
        XCTAssertEqual(months.map(\.totals.spent), [0, 80, 91])
    }

    func testCategoriesAddUpToSpending() {
        let slices = PocketCharts.categories(ledger: sample())
        XCTAssertEqual(slices.map(\.category), ["Food", "Merchandise"])
        XCTAssertEqual(slices.reduce(0) { $0 + $1.amount }, sample().totals.spent, accuracy: 0.001)
    }

    func testRecoveryNeedsACost() throws {
        let totals = PocketTotals(gate: 300, parking: 35, discounts: 15)
        XCTAssertNil(PocketRecovery(totals: totals, cost: 0).fraction)
        let half = PocketRecovery(totals: totals, cost: 700)
        XCTAssertEqual(try XCTUnwrap(half.fraction), 0.5, accuracy: 0.001)
        XCTAssertEqual(half.remaining, 350)
        XCTAssertFalse(half.isPaidOff)
        XCTAssertTrue(PocketRecovery(totals: totals, cost: 350).isPaidOff)
    }

    func testExpiryCountdownUsesWholeDays() {
        let now = at(2027, 1, 1, 23)
        XCTAssertEqual(PocketRecovery.countdown(expiry: nil, now: now), "No expiry date set")
        XCTAssertEqual(PocketRecovery.countdown(expiry: at(2026, 12, 31), now: now), "Expired")
        XCTAssertEqual(PocketRecovery.countdown(expiry: at(2027, 1, 1, 1), now: now), "Expires today")
        XCTAssertEqual(PocketRecovery.countdown(expiry: at(2027, 1, 2, 1), now: now), "1 day left")
        XCTAssertEqual(PocketRecovery.countdown(expiry: at(2027, 3, 31), now: now), "89 days left")
        XCTAssertEqual(PocketRecovery.yearElapsed(start: nil, expiry: at(2027, 7, 2), now: at(2027, 1, 1)) ?? 0, 0.5, accuracy: 0.01)
    }

    // MARK: Drafts

    func testOnlyThePassesOwnRateIsSavedAsEligible() throws {
        let rates = PocketRates(food: 0.1, merch: 0.2)
        let quote = try XCTUnwrap(PocketMath.quote(subtotal: 100, percent: 20, tax: 6))
        let merch = PocketPurchaseDraft.quote(quote, resort: .disney, category: "Merchandise", rates: rates)
        XCTAssertTrue(merch.eligible)
        XCTAssertEqual(merch.amount, 80)
        XCTAssertEqual(merch.extras, 6)
        // 20% isn't the food rate, a custom percent is nobody's, and a pass without discounts has none
        XCTAssertFalse(PocketPurchaseDraft.quote(quote, resort: .disney, category: "Food", rates: rates).eligible)
        XCTAssertFalse(PocketPurchaseDraft.quote(quote, resort: .disney, category: "Merchandise", rates: .none).eligible)
        XCTAssertFalse(PocketPurchaseDraft.quote(quote, resort: .disney, category: "Merchandise", rates: rates, placeEligible: false).eligible)
        let none = try XCTUnwrap(PocketMath.quote(subtotal: 100, percent: 0))
        XCTAssertFalse(PocketPurchaseDraft.quote(none, resort: .disney, category: "Merchandise", rates: .none).eligible)
    }

    func testSavedQuoteEstimatesBackToTheSameDiscount() throws {
        let quote = try XCTUnwrap(PocketMath.quote(subtotal: decimal("79.99"), percent: 20))
        let paid = NSDecimalNumber(decimal: quote.paid).doubleValue
        XCTAssertEqual(PocketMath.estimatedDiscount(paid: paid, rate: 0.2), 16, accuracy: 0.01)
    }

    func testRepeatingAPurchaseFromARemovedResortIsRefused() {
        let old = PocketPurchase(ref: 0, date: at(2026, 1, 1), resort: "Tokyo Disney Resort", category: "Food", place: "Popcorn", amount: 5)
        XCTAssertNil(PocketPurchaseDraft.repeating(old))
    }

    func testFrequentPurchasesUseTheLatestPrice() {
        func buy(_ ref: Int, _ day: Int, _ place: String, _ amount: Double) -> PocketPurchase {
            PocketPurchase(ref: ref, date: at(2026, 12, day), resort: disney, category: "Food", place: place, amount: amount)
        }
        let frequent = PocketSuggestions.frequent([buy(0, 1, "Popcorn", 6), buy(1, 9, "popcorn", 7), buy(2, 5, "Churro", 7)], resort: disney)
        XCTAssertEqual(frequent.map(\.last.ref), [1])
        XCTAssertEqual(frequent.first?.count, 2)
    }

    func testVisitSuggestionStopsOnceAVisitIsSaved() {
        let day = PocketMath.day(at(2027, 1, 1))
        let ride = PocketRide(ref: 0, date: at(2027, 1, 1, 10), resort: disney, name: "Test Track", park: "EPCOT")
        XCTAssertNil(PocketSuggestions.visit(today: nil, resort: .disney, atPark: nil))
        XCTAssertEqual(PocketSuggestions.visit(today: nil, resort: .disney, atPark: "Magic Kingdom Park")?.park, "Magic Kingdom Park")
        XCTAssertEqual(PocketSuggestions.visit(today: PocketDay(id: day, rides: [ride]), resort: .disney, atPark: nil)?.park, "EPCOT")
        // Park hopping: a saved visit already has the day's ticket value, so a second park isn't offered
        let visit = PocketVisit(ref: 0, date: day, resort: disney, place: "EPCOT", gate: 180, holders: [PassHolders.me])
        XCTAssertNil(PocketSuggestions.visit(today: PocketDay(id: day, visits: [visit], rides: [ride]), resort: .disney, atPark: "Magic Kingdom Park"))
    }

    func testDuplicateWarnings() {
        let guest = PassHolders.guestKey("Sam")
        let visit = PocketVisit(ref: 3, date: at(2027, 1, 1, 9), resort: disney, place: "EPCOT", gate: 180, holders: [PassHolders.me])
        XCTAssertEqual(PocketDuplicates.visit(resort: disney, date: at(2027, 1, 1, 22), holders: [PassHolders.me, guest], in: [visit])?.ref, 3)
        XCTAssertNil(PocketDuplicates.visit(resort: disney, date: at(2027, 1, 1, 22), holders: [guest], in: [visit]))
        XCTAssertNil(PocketDuplicates.visit(resort: universal, date: at(2027, 1, 1, 22), holders: [PassHolders.me], in: [visit]))
        XCTAssertNil(PocketDuplicates.visit(resort: disney, date: at(2027, 1, 2), holders: [PassHolders.me], in: [visit]))

        let buy = PocketPurchase(ref: 1, date: at(2027, 1, 1, 9), resort: disney, category: "Food", place: "Popcorn", amount: 6.5)
        XCTAssertNotNil(PocketDuplicates.purchase(resort: disney, category: "Food", place: "Popcorn", amount: 6.5, date: at(2027, 1, 1, 9, 5), in: [buy]))
        XCTAssertNil(PocketDuplicates.purchase(resort: disney, category: "Food", place: "Popcorn", amount: 6.5, date: at(2027, 1, 1, 9, 11), in: [buy]))
    }

    // MARK: Active day

    func testActiveDay() throws {
        let now = at(2027, 1, 1, 15)
        XCTAssertNil(PocketActiveDay.current(today: nil, resort: .disney, now: now))

        let dinner = PocketPurchase(ref: 0, date: at(2027, 1, 1, 13), resort: disney, category: "Food", place: "The Boathouse", amount: 90)
        XCTAssertNil(PocketActiveDay.current(today: PocketDay(id: PocketMath.day(now), purchases: [dinner]), resort: .disney, now: now))

        let ride = PocketRide(ref: 0, date: at(2027, 1, 1, 12, 48), resort: disney, name: "Test Track", park: "EPCOT")
        let day = PocketDay(id: PocketMath.day(now), rides: [ride])
        let active = try XCTUnwrap(PocketActiveDay.current(today: day, resort: .disney, now: now))
        XCTAssertEqual(active.park, "EPCOT")
        XCTAssertEqual(active.elapsedText(now: now), "2h 12m since first ride")
        XCTAssertTrue(active.needsVisit)
        XCTAssertNil(PocketActiveDay.current(today: day, resort: .disney, endedOn: now, now: now))

        // Yesterday's arrival and yesterday's "End Visit" say nothing about today
        XCTAssertNil(PocketActiveDay.current(today: nil, resort: .disney, arrivedAt: at(2026, 12, 31, 9), now: now))
        XCTAssertNotNil(PocketActiveDay.current(today: day, resort: .disney, endedOn: at(2026, 12, 31, 22), now: now))

        let arrived = PocketActiveDay.current(today: day, resort: .disney, arrivedAt: at(2027, 1, 1, 9, 30), now: now)
        XCTAssertEqual(arrived?.elapsedText(now: now), "5h 30m here")
        // In a park by location alone: no time is claimed
        let located = PocketActiveDay.current(today: nil, resort: .disney, atPark: "EPCOT", now: now)
        XCTAssertNotNil(located)
        XCTAssertNil(located?.elapsedText(now: now))
    }

    // MARK: Search

    private let items: [PocketSearchItem] = [
        PocketSearchItem(id: "1", kind: .ride, title: "Casey Jr. Splash 'N' Soak Station", subtitle: "Magic Kingdom Park"),
        PocketSearchItem(id: "2", kind: .restaurant, title: "Casey's Corner", subtitle: "Magic Kingdom · Quick Service"),
        PocketSearchItem(id: "3", kind: .restaurant, title: "50's Prime Time Café", subtitle: "Hollywood Studios"),
        PocketSearchItem(id: "4", kind: .purchase, title: "Popcorn", subtitle: "Food · EPCOT"),
        PocketSearchItem(id: "5", kind: .setting, title: "Annual Passes", subtitle: "Settings", keywords: "AP renew expiry"),
    ]

    func testSearchIgnoresAccentsAndPunctuation() {
        XCTAssertEqual(PocketSearch.run("prime time cafe", in: items).first?.items.map(\.title), ["50's Prime Time Café"])
        XCTAssertEqual(PocketSearch.run("50s", in: items).first?.items.count, 1)
        XCTAssertEqual(PocketSearch.run("caseys", in: items).first?.items.first?.title, "Casey's Corner")
    }

    func testSearchNeedsEveryWordAndRanksTitlesFirst() {
        XCTAssertTrue(PocketSearch.run("casey epcot", in: items).isEmpty)
        XCTAssertEqual(PocketSearch.run("magic casey", in: items).flatMap(\.items).count, 2)
        XCTAssertEqual(PocketSearch.run("renew", in: items).first?.kind, .setting)
        XCTAssertTrue(PocketSearch.run("  ", in: items).isEmpty)
        XCTAssertTrue(PocketSearch.run("™", in: items).isEmpty)
        XCTAssertEqual(PocketSearch.run("casey", in: items, kinds: [.ride]).map(\.kind), [.ride])
    }

    func testSearchKeepsNewestFirstAndCapsEachGroup() {
        let many = (0..<20).map { PocketSearchItem(id: "\($0)", kind: .purchase, title: "Popcorn", subtitle: "\($0)") }
        XCTAssertEqual(PocketSearch.run("popcorn", in: many, limit: 3).first?.items.map(\.subtitle), ["0", "1", "2"])
        XCTAssertEqual(PocketSearch.run("popcorn", in: many, limit: nil).first?.items.count, 20)
    }

    // MARK: Places

    func testCatalogKeepsTheLocationPickersRules() {
        func eligible(_ name: String, _ park: String, _ category: String, _ resort: ParkGroup) -> Bool? {
            PocketCatalog.isEligible(location: name, park: park, category: category, resort: resort.rawValue)
        }
        XCTAssertEqual(eligible(PocketCatalog.outdoorCart, "EPCOT", "Food", .disney), false)
        XCTAssertEqual(eligible("1900 Park Fare", "Grand Floridian Resort", "Food", .disney), true)
        XCTAssertEqual(eligible("ABC Commissary", "Hollywood Studios", "Food", .disney), false)
        XCTAssertEqual(eligible("Chick-fil-A", "SeaWorld Orlando", "Food", .seaworld), false)
        XCTAssertNil(eligible("A Place Nobody Listed", "EPCOT", "Food", .disney))
        XCTAssertNil(eligible("", "EPCOT", "Food", .universal))
        for resort in ParkGroup.allCases {
            let places = PocketCatalog.places(resort)
            XCTAssertTrue(places.contains { $0.category == "Food" } && places.contains { $0.category == "Merchandise" })
            XCTAssertEqual(Set(places.map(\.id)).count, places.count, "\(resort.rawValue) lists a place twice")
        }
    }

    func testMapNamesMatchOnlyWhenClear() {
        let places = [PocketPlace(name: "The Emporium", park: "Magic Kingdom", category: "Merchandise", eligible: true),
                      PocketPlace(name: "Canada — Northwest Mercantile", park: "EPCOT", category: "Merchandise", eligible: true),
                      PocketPlace(name: "Be Our Guest Restaurant", park: "Magic Kingdom", category: "Food", eligible: true),
                      PocketPlace(name: "World of Disney", park: "Disney Springs", category: "Merchandise", eligible: true),
                      PocketPlace(name: "World of Disney Kids", park: "Disney Springs", category: "Merchandise", eligible: true)]
        XCTAssertEqual(PocketMatcher.match("Emporium", in: places)?.name, "The Emporium")
        XCTAssertEqual(PocketMatcher.match("Northwest Mercantile", in: places)?.park, "EPCOT")
        XCTAssertEqual(PocketMatcher.match("Be Our Guest", in: places)?.name, "Be Our Guest Restaurant")
        XCTAssertEqual(PocketMatcher.match("World of Disney", in: places)?.name, "World of Disney")
        XCTAssertNil(PocketMatcher.match("World", in: places))
        XCTAssertNil(PocketMatcher.match("Emporium Shoe Repair", in: places))
    }

    // MARK: Layout

    func testLayoutFollowsThePassUntilOneIsChosen() {
        var layout = PocketLayout()
        XCTAssertEqual(layout.sections(hasPass: true), PocketPreset.passholder.sections)
        XCTAssertEqual(layout.sections(hasPass: false), PocketPreset.inThePark.sections)
        layout.customize(hasPass: true) { $0.removeAll { $0 == .records } }
        XCTAssertEqual(layout.preset, .custom)
        XCTAssertFalse(layout.sections(hasPass: false).contains(.records))
    }

    func testLayoutSurvivesUnknownValues() throws {
        let data = Data(#"{"preset":"someday","custom":["today","holograms","records"]}"#.utf8)
        let layout = PocketLayout.decode(data)
        XCTAssertNil(layout.preset)
        XCTAssertEqual(layout.custom, [.today, .records])
        XCTAssertEqual(PocketLayout.decode(Data("nope".utf8)), PocketLayout())
        var saved = PocketLayout()
        saved.preset = .planning
        XCTAssertEqual(PocketLayout.decode(try JSONEncoder().encode(saved)), saved)
    }

    func testPreferencesAreRemembered() throws {
        let store = try XCTUnwrap(UserDefaults(suiteName: "PocketEngineTests"))
        store.removePersistentDomain(forName: "PocketEngineTests")
        let first = PocketPreferences(store: store)
        XCTAssertTrue(first.showsBar)
        first.hidesAmounts = true
        first.layout.preset = .minimal
        first.passColors["a"] = "teal"
        first.arrive(at: disney, now: at(2027, 1, 1, 9))
        first.arrive(at: universal, now: at(2027, 1, 1, 15))
        first.endVisit(at: disney, now: at(2027, 1, 1, 14))
        let second = PocketPreferences(store: store)
        XCTAssertTrue(second.hidesAmounts)
        XCTAssertEqual(second.layout.preset, .minimal)
        XCTAssertEqual(second.passColors, ["a": "teal"])
        XCTAssertEqual(second.arrivals, [universal: at(2027, 1, 1, 15)])
        XCTAssertEqual(second.ends, [disney: at(2027, 1, 1, 14)])
        store.removePersistentDomain(forName: "PocketEngineTests")
    }
}
