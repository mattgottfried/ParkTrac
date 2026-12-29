import XCTest
@testable import ParkTrac

/// Multi-resort support (Orlando + Japan).
final class ResortTests: XCTestCase {

    /// Raw values are persisted in SwiftData and iCloud — changing one orphans saved data.
    func testPersistedRawValuesNeverChange() {
        XCTAssertEqual(ParkGroup.disney.rawValue, "Walt Disney World")
        XCTAssertEqual(ParkGroup.universal.rawValue, "Universal Orlando")
        XCTAssertEqual(ParkGroup.tokyoDisney.rawValue, "Tokyo Disney Resort")
        XCTAssertEqual(ParkGroup.universalJapan.rawValue, "Universal Studios Japan")
        XCTAssertEqual(ParkGroup.seaworld.rawValue, "SeaWorld Orlando")
    }

    func testBrandAndRegion() {
        XCTAssertEqual(ParkGroup.tokyoDisney.brand, .disney)
        XCTAssertEqual(ParkGroup.universalJapan.brand, .universal)
        XCTAssertTrue(ParkGroup.disney.isOrlando)
        XCTAssertFalse(ParkGroup.tokyoDisney.isOrlando)
        XCTAssertEqual(ParkGroup.orlando, [.disney, .universal, .seaworld])
        XCTAssertEqual(ParkGroup.passResorts, [.disney, .universal])
    }

    func testTimeZoneAndCurrency() {
        XCTAssertEqual(ParkGroup.disney.timeZone.identifier, "America/New_York")
        XCTAssertEqual(ParkGroup.universalJapan.timeZone.identifier, "Asia/Tokyo")
        XCTAssertEqual(ParkGroup.universal.currencyCode, "USD")
        XCTAssertEqual(ParkGroup.tokyoDisney.currencyCode, "JPY")
    }

    func testOnlyOrlandoHasHardcodedDestinationIds() {
        XCTAssertNotNil(ParkGroup.disney.destinationId)
        XCTAssertNotNil(ParkGroup.universal.destinationId)
        XCTAssertNotNil(ParkGroup.seaworld.destinationId)
        XCTAssertNil(ParkGroup.tokyoDisney.destinationId)
        XCTAssertNil(ParkGroup.universalJapan.destinationId)
    }

    /// "Today" for schedules must be the park's date, not UTC's or the phone's.
    func testDayStringUsesParkTimeZone() {
        // 16:00 UTC on Sep 26 = 1 AM Sep 27 in Tokyo, noon Sep 26 in Orlando
        let instant = ISO8601DateFormatter().date(from: "2026-09-26T16:00:00Z")!
        XCTAssertEqual(WaitTimesViewModel.dayString(instant, in: ParkGroup.tokyoDisney.timeZone), "2026-09-27")
        XCTAssertEqual(WaitTimesViewModel.dayString(instant, in: ParkGroup.disney.timeZone), "2026-09-26")
    }

    func testReturnPassNames() {
        XCTAssertEqual(ParkGroup.tokyoDisney.returnPassNames.free, "Priority Pass")
        XCTAssertEqual(ParkGroup.tokyoDisney.returnPassNames.paid, "Premier Access")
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
        XCTAssertTrue(ReturnTimeAvailability.showsReturnTime(resort: .tokyoDisney, expressType: .none))
        XCTAssertTrue(ReturnTimeAvailability.showsReturnTime(resort: .universalJapan, expressType: .none))
    }

    func testShortTextPrefix() throws {
        let info = LightningLaneInfo(try JSONDecoder().decode(ReturnTimeQueue.self, from: Data(#"{"state":"FINISHED"}"#.utf8)))
        XCTAssertEqual(info?.shortText(prefix: "PP"), "PP sold out")
        XCTAssertEqual(info?.shortText, "LL sold out")
    }

    func testDestinationsDecode() throws {
        let json = """
        {"destinations":[
          {"id":"aaa","name":"Walt Disney World® Resort","slug":"waltdisneyworldresort","parks":[]},
          {"id":"bbb","name":"Tokyo Disney Resort","slug":"tokyodisneyresort","parks":[{"id":"p1","name":"Tokyo Disneyland"}]},
          {"id":"ccc","name":"Universal Studios Japan","slug":"universalstudiosjapan"}
        ]}
        """
        let decoded = try JSONDecoder().decode(DestinationsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.destinations.first { $0.slug == ParkGroup.tokyoDisney.apiSlug }?.id, "bbb")
        XCTAssertEqual(decoded.destinations.first { $0.slug == ParkGroup.universalJapan.apiSlug }?.id, "ccc")
    }

    private func dest(_ id: String, _ name: String, _ slug: String?) -> DestinationsResponse.Destination {
        .init(id: id, name: name, slug: slug, parks: nil)
    }

    func testDestinationMatchExactSlugWins() {
        let list = [dest("x", "Tokyo Disney Something", "tokyodisneyother"),
                    dest("y", "Tokyo Disney Resort", "tokyodisneyresort")]
        XCTAssertEqual(DestinationsResponse.match(list, for: .tokyoDisney)?.id, "y")
    }

    func testDestinationMatchIsLoose() {
        // Different slug spelling / punctuation / trademark symbols still match by name
        XCTAssertEqual(DestinationsResponse.match([dest("a", "Tokyo Disney Resort®", "tokyo-disney-resort")],
                                                  for: .tokyoDisney)?.id, "a")
        XCTAssertEqual(DestinationsResponse.match([dest("b", "Universal Studios Japan", nil)],
                                                  for: .universalJapan)?.id, "b")
        XCTAssertEqual(DestinationsResponse.match([dest("c", "USJ", "usj")], for: .universalJapan)?.id, "c")
    }

    func testDestinationNoMatch() {
        let list = [dest("w", "Walt Disney World® Resort", "waltdisneyworldresort"),
                    dest("u", "Universal Orlando Resort", "universalorlando")]
        XCTAssertNil(DestinationsResponse.match(list, for: .tokyoDisney))
        XCTAssertNil(DestinationsResponse.match(list, for: .universalJapan))
    }

    /// Users created Shortcuts with these exact names — don't change them.
    func testOrlandoShortcutNamesUnchanged() {
        XCTAssertEqual(BookingApp.disney.shortcutName, "Open Disney App")
        XCTAssertEqual(BookingApp.universal.shortcutName, "Open Universal App")
        XCTAssertEqual(BookingApp.for(.tokyoDisney), .tokyoDisney)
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
