import XCTest
@testable import ParkTrac

/// Multi-resort support (Walt Disney World, Universal Orlando, SeaWorld Orlando).
final class ResortTests: XCTestCase {

    /// Raw values are persisted in SwiftData and iCloud — changing one orphans saved data.
    func testPersistedRawValuesNeverChange() {
        XCTAssertEqual(ParkGroup.disney.rawValue, "Walt Disney World")
        XCTAssertEqual(ParkGroup.universal.rawValue, "Universal Orlando")
        XCTAssertEqual(ParkGroup.seaworld.rawValue, "SeaWorld Orlando")
    }

    /// Removed Dec 2026. Old logs keep these names, so they must read as "unknown", not crash.
    func testJapanResortsAreGone() {
        XCTAssertEqual(ParkGroup.allCases, [.disney, .universal, .seaworld])
        XCTAssertNil(ParkGroup(rawValue: "Tokyo Disney Resort"))
        XCTAssertNil(ParkGroup(rawValue: "Universal Studios Japan"))
    }

    func testEveryResortIsInOrlando() {
        for resort in ParkGroup.allCases {
            XCTAssertEqual(resort.timeZone.identifier, "America/New_York")
            XCTAssertEqual(resort.currencyCode, "USD")
            XCTAssertNotNil(UUID(uuidString: resort.destinationId))
        }
    }

    /// "Today" for schedules must be the park's date, not UTC's or the phone's.
    func testDayStringUsesParkTimeZone() {
        // 02:00 UTC on Sep 27 is still 10 PM Sep 26 in Orlando
        let instant = ISO8601DateFormatter().date(from: "2026-09-27T02:00:00Z")!
        XCTAssertEqual(WaitTimesViewModel.dayString(instant, in: ParkGroup.disney.timeZone), "2026-09-26")
    }

    func testReturnPassNames() {
        XCTAssertEqual(ParkGroup.disney.returnPassNames.free, "Multi Pass")
        XCTAssertEqual(ParkGroup.disney.returnPassNames.short, "LL")
    }

    /// Universal Orlando's product is Express Pass — "Lightning Lane"/"Multi Pass"/"Single
    /// Pass" are Disney-only branding and must never leak onto Universal screens.
    func testUniversalOrlandoUsesExpressPassNotLightningLane() {
        let names = ParkGroup.universal.returnPassNames
        XCTAssertEqual(names.free, "Express Pass")
        XCTAssertEqual(names.paid, "Express Pass")
        XCTAssertEqual(names.section, "Express Pass")
        XCTAssertNotEqual(names.section, "Lightning Lane")
    }

    /// Plain Universal Express Pass has no return time at all — only Express Now does. Every
    /// other resort's return pass is always reservation-based.
    func testReturnTimeOnlyAtUniversalWithExpressNow() {
        XCTAssertFalse(ReturnTimeAvailability.showsReturnTime(resort: .universal, expressType: .none))
        XCTAssertTrue(ReturnTimeAvailability.showsReturnTime(resort: .universal, expressType: .expressNow))
        XCTAssertTrue(ReturnTimeAvailability.showsReturnTime(resort: .disney, expressType: .none))
    }

    func testShortTextPrefix() throws {
        let info = LightningLaneInfo(try JSONDecoder().decode(ReturnTimeQueue.self, from: Data(#"{"state":"FINISHED"}"#.utf8)))
        XCTAssertEqual(info?.shortText(prefix: "PP"), "PP sold out")
        XCTAssertEqual(info?.shortText, "LL sold out")
    }

    /// Users created Shortcuts with these exact names — don't change them.
    func testOrlandoShortcutNamesUnchanged() {
        XCTAssertEqual(BookingApp.disney.shortcutName, "Open Disney App")
        XCTAssertEqual(BookingApp.universal.shortcutName, "Open Universal App")
    }

    /// Watches saved before passName/resortRaw existed must still load (as Walt Disney World).
    func testOldSavedWatchStillDecodes() throws {
        let old = """
        {"id":"\(UUID().uuidString)","rideId":"r","rideName":"Ride","parkId":"p",
         "day":0,"windowStart":0,"windowEnd":3600}
        """
        let watch = try JSONDecoder().decode(LightningLaneWatch.self, from: Data(old.utf8))
        XCTAssertNil(watch.passName)
        XCTAssertEqual(watch.resort, .disney)
    }
}
