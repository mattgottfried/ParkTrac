import XCTest
@testable import ParkTrac

/// Universal's Dec 1, 2026 pass change: renamed tiers, Epic Universe add-on, mid-year upgrades.
final class EpicPassTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testRenamedTiersKeepPersistedRawValues() {
        XCTAssertEqual(UniversalPassTier.premier.displayName, "Platinum Pass")
        XCTAssertEqual(UniversalPassTier.preferred.displayName, "Gold Pass")
        XCTAssertEqual(UniversalPassTier.power.displayName, "Silver Pass")
        XCTAssertEqual(UniversalPassTier.seasonal.displayName, "Bronze Pass")
        // Stored values (iCloud KVS, PassPeriod.tier) must still decode.
        XCTAssertEqual(UniversalPassTier(rawValue: "Premier Pass"), .premier)
        XCTAssertEqual(UniversalPassTier.displayName(forRaw: "Power Pass"), "Silver Pass")
        XCTAssertEqual(UniversalPassTier.displayName(forRaw: "Something Else"), "Something Else")
    }

    func testPickerHidesRetiredSelectUnlessHeld() {
        XCTAssertFalse(UniversalPassTier.pickerOptions(current: .power).contains(.select))
        XCTAssertTrue(UniversalPassTier.pickerOptions(current: .select).contains(.select))
        XCTAssertEqual(PassUpgradeAdvisor.nextTier(UniversalPassTier.seasonal), .power)
        XCTAssertEqual(PassUpgradeAdvisor.nextTier(UniversalPassTier.preferred), .premier)
        XCTAssertNil(PassUpgradeAdvisor.nextTier(UniversalPassTier.premier))
    }

    func testReferencePricesFollowAddOns() {
        XCTAssertEqual(PassDiscountRates.referencePrice(UniversalPassTier.seasonal), 329.99)
        XCTAssertEqual(PassDiscountRates.referencePrice(UniversalPassTier.seasonal, epic: true), 449.99)
        XCTAssertEqual(PassDiscountRates.referencePrice(UniversalPassTier.premier, epic: true, volcanoBay: true), 1389.99)
        XCTAssertEqual(PassDiscountRates.referencePrice(UniversalPassTier.preferred, volcanoBay: true), 659.99)
        XCTAssertNil(PassDiscountRates.referencePrice(UniversalPassTier.none, epic: true))
    }

    func testEpicBlockouts() {
        // No Epic add-on → never in.
        XCTAssertTrue(BlockOutService.isEpicBlockedOut(date(2027, 2, 2), universal: .premier, hasEpic: false))
        // No pass visits before reservations start Jan 4, 2027, even for Platinum.
        XCTAssertTrue(BlockOutService.isEpicBlockedOut(date(2026, 12, 20), universal: .premier, hasEpic: true))
        XCTAssertTrue(BlockOutService.isEpicBlockedOut(date(2027, 1, 2), universal: .premier, hasEpic: true))
        // Platinum has no blockouts after that.
        XCTAssertFalse(BlockOutService.isEpicBlockedOut(date(2027, 2, 2), universal: .premier, hasEpic: true))
    }

    func testEpicStatusText() {
        XCTAssertNil(EpicUniverseAccess.status(on: date(2026, 12, 2), tier: .none, hasEpic: false))
        let waiting = EpicUniverseAccess.status(on: date(2026, 12, 2), tier: .seasonal, hasEpic: false)!
        XCTAssertTrue(waiting.contains("Bronze Pass members can upgrade"), waiting)
        let booked = EpicUniverseAccess.status(on: date(2026, 12, 2), tier: .power, hasEpic: true)!
        XCTAssertTrue(booked.contains("for visits from"), booked)
        let later = EpicUniverseAccess.status(on: date(2027, 3, 1), tier: .power, hasEpic: true)!
        XCTAssertFalse(later.contains("for visits from"), later)
    }

    func testUpgradeExtendsTwelveMonthsFromUpgradeDate() {
        let expiry = PassUpgrade.newExpiry(upgradeDate: date(2026, 12, 6))
        let c = Calendar.current.dateComponents([.year, .month, .day], from: expiry)
        XCTAssertEqual([c.year, c.month, c.day], [2027, 12, 6])
    }
}
