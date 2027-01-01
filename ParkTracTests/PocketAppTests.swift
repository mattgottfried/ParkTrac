import CoreLocation
import SwiftData
import XCTest
@testable import ParkTrac

/// Passholder tools where they meet the app's own records, passes and links. The math itself is in
/// `PocketEngineTests`.
@MainActor
final class PocketAppTests: XCTestCase {
    private let sam = PassHolders.guestKey("Sam")
    private let noon = PocketMath.calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!

    static func makeContainer() throws -> ModelContainer {
        let schema = Schema(PersistenceController.userModels)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
    }

    private func card(_ resort: ParkGroup, _ holder: String = PassHolders.me, tier: PocketPassCard.Tier, cost: Double = 0,
                      yearStart: Date? = nil) -> PocketPassCard {
        PocketPassCard(resort: resort, holder: holder, holderName: holder, tier: tier, cost: cost, expiry: nil, yearStart: yearStart)
    }

    private func purchase(_ amount: Double, _ place: String, holder: String = PassHolders.me, category: String = "Food",
                          resort: ParkGroup = .disney, date: Date? = nil) -> PurchaseLog {
        let log = PurchaseLog(amount: amount, category: category, resort: resort.rawValue, note: place, passHolder: holder)
        log.date = date ?? noon
        return log
    }

    // MARK: Records → ledger

    func testTicketCountsForEachHolderAndParkingOnce() {
        let visit = VisitSaving(date: noon, resort: ParkGroup.disney.rawValue, gateValue: 150, parkingValue: 30, parkingType: "Standard",
                                holderKeys: [PassHolders.me, sam], parkingHolder: PassHolders.me)
        let cards = [card(.disney, tier: .disney(.sorcerer), cost: 1000), card(.disney, sam, tier: .disney(.pirate), cost: 800)]
        let book = PocketBook(visits: [visit], purchases: [], rides: [], passes: cards, me: "Me")
        XCTAssertEqual(book.ledger.totals.value, visit.totalValue, "same total as Pass Savings")
        XCTAssertEqual(book.recovery(cards[0]).value, 180)
        XCTAssertEqual(book.recovery(cards[1]).value, 150, "one car, credited to one person")
    }

    func testDiscountUsesTheRateOfWhoeversPassItWas() {
        let cards = [card(.universal, tier: .universal(.premier)), card(.universal, sam, tier: .universal(.power))]
        let book = PocketBook(visits: [], purchases: [purchase(85, "Shop", category: "Merchandise", resort: .universal),
                                                      purchase(85, "Shop", holder: sam, category: "Merchandise", resort: .universal)],
                              rides: [], passes: cards, me: "Me")
        XCTAssertEqual(book.recovery(cards[0]).value, 15, accuracy: 0.01)
        XCTAssertEqual(book.recovery(cards[1]).value, PocketMath.estimatedDiscount(paid: 85, rate: PassDiscountRates.universalMerchRate(.power)), accuracy: 0.01)
    }

    func testRenewalStartsANewCount() {
        let renewed = noon.addingTimeInterval(-24 * 3600)
        let before = VisitSaving(date: renewed.addingTimeInterval(-60), resort: ParkGroup.disney.rawValue, gateValue: 100)
        let onTheMoment = VisitSaving(date: renewed, resort: ParkGroup.disney.rawValue, gateValue: 120)
        let pass = card(.disney, tier: .disney(.pirate), cost: 800, yearStart: renewed)
        let book = PocketBook(visits: [before, onTheMoment], purchases: [], rides: [], passes: [pass], me: "Me")
        XCTAssertEqual(book.recovery(pass).value, 120, "the renewal itself is the first moment of the new year")
        XCTAssertEqual(book.ledger.totals.value, 220, "lifetime still has both")
    }

    func testOldResortsAndDeletedRecordsAreLeftOut() throws {
        let container = try Self.makeContainer()
        let kept = purchase(10, "Kept"), deleted = purchase(20, "Deleted"), japan = purchase(30, "Tokyo")
        japan.resort = "Tokyo Disney Resort"
        [kept, deleted, japan].forEach(container.mainContext.insert)
        try container.mainContext.save()
        let book = PocketBook(visits: [], purchases: [kept, deleted, japan], rides: [], passes: [], me: "Me", hidden: [deleted.persistentModelID])
        XCTAssertEqual(book.ledger.purchases.map(\.place), ["Kept"])
        XCTAssertEqual(book.selection(PocketEntries(book.ledger)).purchases, [kept.persistentModelID], "rows lead back to the right records")
    }

    func testSomeoneNoLongerInThePartyKeepsTheirName() {
        let visit = VisitSaving(date: noon, resort: ParkGroup.disney.rawValue, gateValue: 100, holderKeys: [sam])
        let book = PocketBook(visits: [visit], purchases: [], rides: [], passes: [], me: "Me")
        XCTAssertEqual(book.holders.map(\.name), ["Me", "Sam"])
    }

    // MARK: Saving

    func testSaveUndoEdit() throws {
        let container = try Self.makeContainer(), context = container.mainContext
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
        let container = try Self.makeContainer(), context = container.mainContext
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

    // MARK: Drafts from around the app

    func testOffersWithMoneyBehindThemCanBeLogged() {
        for offer in allAPOffers {
            let draft = PocketPurchaseDraft.redeemed(offer)
            let isPurchase = offer.id.contains("dining") || offer.id.contains("merch") || offer.id.contains("springs")
            XCTAssertEqual(draft != nil, isPurchase, offer.id)
            XCTAssertEqual(draft.map { $0.category == "Merchandise" }, isPurchase ? offer.id.contains("merch") : nil, offer.id)
        }
    }

    func testParkedCarSuggestsTheVisit() {
        func spot(_ resort: ParkGroup, lot: String?, section: String? = nil, saved: Date? = nil) -> ParkingSpot {
            ParkingSpot(latitude: nil, longitude: nil, note: "", resortRaw: resort.rawValue, savedAt: saved ?? noon, lot: lot, section: section)
        }
        let magic = PocketVisitDraft.parked(spot(.disney, lot: "Magic Kingdom"), now: noon)
        XCTAssertEqual(magic?.park, "Magic Kingdom")
        XCTAssertEqual(magic?.parkingType, "Standard")
        XCTAssertEqual(PocketVisitDraft.parked(spot(.seaworld, lot: "SeaWorld Orlando", section: "Preferred"), now: noon)?.parkingType, "Preferred")
        XCTAssertNil(PocketVisitDraft.parked(spot(.disney, lot: "Disney Springs"), now: noon), "no ticket there")
        XCTAssertNil(PocketVisitDraft.parked(spot(.universal, lot: "CityWalk Garages"), now: noon), "could be either park")
        XCTAssertNil(PocketVisitDraft.parked(spot(.disney, lot: "EPCOT", saved: noon.addingTimeInterval(-24 * 3600)), now: noon))
    }

    func testParkNamesFindTheirTicket() {
        XCTAssertEqual(PocketGatePark.match("Magic Kingdom Park", resort: .disney), .disney(.magicKingdom))
        XCTAssertEqual(PocketGatePark.match("Universal Islands of Adventure", resort: .universal), .universal(.studiosOrIOA))
        XCTAssertEqual(PocketGatePark.match("Universal Epic Universe", resort: .universal), .universal(.epicUniverse))
        XCTAssertEqual(PocketGatePark.match("SeaWorld Orlando", resort: .seaworld), .seaworld(.seaworld))
        XCTAssertNil(PocketGatePark.match("Disney's Typhoon Lagoon Water Park", resort: .disney))
    }

    // MARK: Benefits

    func testBenefitsNameRealTiersAndOfficialPages() {
        let ids = PocketBenefits.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for benefit in PocketBenefits.all {
            switch benefit.resort {
            case .disney:    XCTAssertNotNil(DisneyPassTier(rawValue: benefit.minimumTier), benefit.id)
            case .universal: XCTAssertNotNil(UniversalPassTier(rawValue: benefit.minimumTier), benefit.id)
            case .seaworld:  XCTAssertNotNil(SeaWorldPassTier(rawValue: benefit.minimumTier), benefit.id)
            }
            for old in ["Premier", "Preferred Pass", "Power", "Seasonal"] where benefit.resort == .universal {
                XCTAssertFalse((benefit.title + benefit.detail).contains(old), "\(benefit.id) uses a retired tier name")
            }
            if let link = benefit.link {
                XCTAssertEqual(link.scheme, "https", benefit.id)
                let hosts = ["disneyworld.disney.go.com", "www.universalorlando.com", "seaworld.com"]
                XCTAssertTrue(hosts.contains(link.host() ?? ""), benefit.id)
            } else {
                XCTAssertNotEqual(benefit.check.short, "Seen in search", "\(benefit.id) says it was found somewhere but links nowhere")
            }
        }
        for resort in ParkGroup.allCases {
            XCTAssertEqual(Set(PocketBenefits.all.filter { $0.resort == resort }.map(\.kind)), Set(PocketBenefit.Kind.allCases), "a gap should say so")
        }
    }

    func testBenefitsFollowTheTier() throws {
        let hhn = try XCTUnwrap(PocketBenefits.all.first { $0.id == "universal-hhn" })
        XCTAssertTrue(hhn.isIncluded(in: card(.universal, tier: .universal(.premier))))
        XCTAssertFalse(hhn.isIncluded(in: card(.universal, tier: .universal(.preferred))))
        XCTAssertFalse(hhn.isIncluded(in: card(.disney, tier: .disney(.incredi))))
        let lounge = try XCTUnwrap(PocketBenefits.all.first { $0.id == "disney-lounges" })
        XCTAssertFalse(lounge.isIncluded(in: card(.disney, tier: .disney(.incredi))), "nothing on file is never a perk you have")
    }

    func testOffersEndAfterTheirLastDay() throws {
        let rooms = try XCTUnwrap(PocketBenefits.all.first { $0.id == "disney-hotels-spring-2027" })
        func evening(_ day: Int) -> Date { PocketMath.calendar.date(from: DateComponents(year: 2027, month: 4, day: day, hour: 23))! }
        XCTAssertTrue(rooms.isCurrent(now: evening(29)))
        XCTAssertFalse(rooms.isCurrent(now: evening(30)))
    }

    func testBlockedDaysJoinIntoRanges() {
        let calendar = PocketMath.calendar
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: PocketMath.day(noon))! }
        let blocked: Set<Date> = [day(0), day(1), day(2), day(5), day(9)]
        let ranges = PocketBlockouts.upcoming(from: noon, limit: 2) { blocked.contains(PocketMath.day($0)) }
        XCTAssertEqual(ranges.map(\.start), [day(0), day(5)])
        XCTAssertEqual(ranges.map(\.end), [day(2), day(5)])
    }

    // MARK: Map

    func testPinsFoundTwiceShowOnce() {
        let place = PocketPlace(name: "Emporium", park: "Magic Kingdom", category: "Merchandise", eligible: true)
        func pin(_ latitude: Double) -> PocketPin { PocketPin(place: place, resort: .disney, latitude: latitude, longitude: -81.5812) }
        let first = PocketPin.merge([], [pin(28.4177), pin(28.41772)])
        XCTAssertEqual(first.count, 1, "two meters apart is the same shop")
        XCTAssertEqual(PocketPin.merge(first, [pin(28.4300)]).count, 2, "a second location keeps its own pin")
    }

    // MARK: Links

    func testToolLinks() {
        for tool in PocketTool.allCases {
            XCTAssertEqual(DeepLink(url: DeepLink.tools(tool).url), .tools(tool))
        }
        XCTAssertEqual(DeepLink(url: DeepLink.tools(nil).url), .tools(nil))
        XCTAssertEqual(DeepLink(url: URL(string: "thrilltrack://tools/something-new")!), .tools(nil), "an unknown tool opens the main screen")
    }

    func testLeavingWaitsForTheSheetToClose() {
        let router = PocketRouter.shared
        defer { router.route = nil; router.didClose() }
        var ran = 0
        router.leave { ran += 1 }
        XCTAssertEqual(ran, 1, "pushed inside a tab, there's nothing to wait for")
        router.open(.search)
        router.leave { ran += 1 }
        XCTAssertNil(router.route)
        XCTAssertEqual(ran, 1)
        router.didClose()
        XCTAssertEqual(ran, 2)
        router.didClose()
        XCTAssertEqual(ran, 2, "once only")
    }
}
