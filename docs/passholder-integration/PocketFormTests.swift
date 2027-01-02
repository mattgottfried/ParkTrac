import SwiftData
import XCTest
@testable import ParkTrac

/// The half of the passholder tools that depends on Quick Log and the savings ledger
/// (`PocketForms.swift`, `PocketRows.swift`).
@MainActor
final class PocketFormTests: XCTestCase {
    private let sam = PassHolders.guestKey("Sam")
    private let noon = PocketMath.calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!

    /// From text, as the app reads what's typed. A literal goes through Double, and 33.33 can come out as 33.3299…
    private func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    private func quote(_ subtotal: String, _ percent: String) throws -> PocketQuote {
        try XCTUnwrap(PocketMath.quote(subtotal: decimal(subtotal), percent: decimal(percent), excluded: 10, tax: decimal("4.16"), tip: 2))
    }

    /// What Quick Log works out from a calculator quote has to be what the calculator showed
    func testCalculatorAndQuickLogAgreeToTheCent() throws {
        for (subtotal, percent) in [("79.99", "20"), ("12.53", "20"), ("12.49", "15"), ("33.33", "30"), ("0.99", "10"), ("45.67", "12.5"), ("20", "100")] {
            let quote = try quote(subtotal, percent)
            let prefill = PocketPurchaseDraft.quote(quote, resort: .disney, category: "Merchandise", rates: .none).prefill
            var draft = PurchaseDraft(resort: ParkGroup.disney.rawValue, category: "")
            draft.fill(from: prefill)
            XCTAssertEqual(draft.breakdown.discount, quote.saved, "\(subtotal) at \(percent)%")
            XCTAssertEqual(draft.breakdown.original, quote.subtotal, "\(subtotal) at \(percent)%")
            XCTAssertEqual(draft.breakdown.paid, quote.total, "\(subtotal) at \(percent)%")
            XCTAssertEqual(draft.category, "Merchandise")
            XCTAssertNil(draft.problem)
            XCTAssertEqual(draft.basis, .suggested, "only a receipt confirms a discount")
        }
    }

    /// The calculator and Discounts Near Me show what that place gives, not the pass's general rate
    func testAPlaceShowsItsOwnDiscount() throws {
        func percent(_ name: String, _ resort: ParkGroup, _ tier: PocketPassCard.Tier) throws -> Int {
            let place = try XCTUnwrap(PocketCatalog.places(resort).first { $0.name == name }, name)
            return PocketCatalog.offer(at: place, resort: resort, tier: tier).percent
        }
        XCTAssertEqual(try percent("The LEGO Store", .disney, .disney(.sorcerer)), 10)
        XCTAssertEqual(try percent("World of Disney", .disney, .disney(.sorcerer)), 20)
        XCTAssertEqual(try percent("Bigfire", .universal, .universal(.seasonal)), 0)
        XCTAssertEqual(try percent("The Kitchen", .universal, .universal(.seasonal)), 10)
        XCTAssertEqual(try percent("Bièraubeurre", .universal, .universal(.premier)), 15, "stands are listed here too")
        XCTAssertEqual(try percent("Bigfire", .universal, .universal(.power)), 0)
        XCTAssertEqual(try percent("Mythos Restaurant", .universal, .universal(.premier)), 15)
        for resort in ParkGroup.allCases {
            for place in PocketCatalog.places(resort) { XCTAssertFalse(PocketCatalog.basis(place, resort: resort).isEmpty) }
        }
    }

    func testPlacesAndVisitsPrefill() {
        let lunch = PocketPurchaseDraft(resort: .disney, category: "Food", place: "Le Cellier", holder: sam, date: noon).prefill
        XCTAssertEqual(lunch.location, "Le Cellier")
        XCTAssertEqual(lunch.holder, sam)
        XCTAssertEqual(lunch.date, noon)
        XCTAssertNil(lunch.amount, "the price is never guessed")
        XCTAssertNil(lunch.rate, "the form suggests the discount itself")
        let visit = PocketVisitDraft(resort: .universal, park: "Universal Epic Universe").prefill
        XCTAssertEqual(visit.resort, ParkGroup.universal.rawValue)
        XCTAssertEqual(visit.park, "Universal Epic Universe")
    }

    func testRecordsShowTheLedgersFigures() {
        let receipt = PurchaseLog(amount: 90, category: "Food", resort: ParkGroup.disney.rawValue, note: "Dinner", passHolder: sam)
        receipt.discountAmount = 10
        receipt.discountBasis = DiscountBasis.confirmed.rawValue
        let refund = PurchaseLog(amount: -90, category: "Food", resort: ParkGroup.disney.rawValue, note: "Dinner", passHolder: sam)
        refund.discountAmount = -10
        refund.discountBasis = DiscountBasis.suggested.rawValue
        let perk = PurchaseLog(amount: 0, category: SpendCategory.perk, resort: ParkGroup.disney.rawValue, note: "Free magnet")
        perk.discountAmount = 5
        perk.discountBasis = DiscountBasis.suggested.rawValue
        let book = PocketBook(visits: [], purchases: [receipt, refund, perk], rides: [], passes: [], me: "Me")
        XCTAssertEqual(book.ledger.totals.discounts, 5, accuracy: 0.001)
        XCTAssertEqual(book.ledger.totals.confirmed, 10, accuracy: 0.001)
        XCTAssertEqual(book.ledger.totals.spent, 0, accuracy: 0.001)
    }

    func testVisitsKeepTheirParkAndEveryCar() {
        let visit = VisitSaving(date: noon, resort: ParkGroup.disney.rawValue, gateValue: 150, note: "Rainy", parkingValue: 30,
                                holderKeys: [PassHolders.me, sam])
        visit.park = "EPCOT"
        visit.parkingHolder = PassHolders.encode([PassHolders.me, sam])
        let row = PocketVisit(visit, ref: 0)
        XCTAssertEqual(row.place, "EPCOT")
        XCTAssertEqual(row.value, visit.totalValue)
    }

    func testLayoutsArrangeHome() {
        XCTAssertEqual(PocketPreset.passholder.home, HomeLayout())
        XCTAssertNil(PocketPreset.custom.home, "a home screen set up by hand stays")
        for preset in PocketPreset.allCases {
            guard let home = preset.home else { continue }
            XCTAssertEqual(Set(home.order), Set(HomeSection.allCases), preset.title)
            XCTAssertEqual(home.order.count, HomeSection.allCases.count, preset.title)
            XCTAssertTrue(home.visible.contains(.today), preset.title)
        }
        XCTAssertEqual(PocketPreset.minimal.home?.visible, [.today, .quickLog])
    }

    func testParkNamesFindTheirPark() {
        XCTAssertEqual(PocketGatePark.match("Magic Kingdom Park", resort: .disney)?.name, "Magic Kingdom")
        XCTAssertEqual(PocketGatePark.match("Universal Epic Universe", resort: .universal)?.name, "Epic Universe")
        XCTAssertNil(PocketGatePark.match("Disney Springs", resort: .disney))
    }
}
