import XCTest
@testable import ParkTrac

/// SeaWorld Orlando (SeaWorld, Aquatica, Discovery Cove).
final class SeaWorldTests: XCTestCase {

    private func hours(_ open: String, _ close: String) -> ParkScheduleDay {
        ParkScheduleDay(date: String(open.prefix(10)), openingTime: open, closingTime: close,
                        type: "OPERATING", description: nil)
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testResortBasics() {
        XCTAssertTrue(ParkGroup.seaworld.isOrlando)
        XCTAssertFalse(ParkGroup.seaworld.hasPassTools)
        XCTAssertEqual(ParkGroup.seaworld.timeZone.identifier, "America/New_York")
        XCTAssertEqual(ParkGroup.seaworld.currencyCode, "USD")
        XCTAssertEqual(ParkGroup.seaworld.apiSlug, "seaworldorlandoresort")
        XCTAssertFalse(RideMetadata.prefersMetric(.seaworld))
    }

    /// Quick Queue is SeaWorld's own product and has no return times.
    func testQuickQueueNotLightningLane() {
        let names = ParkGroup.seaworld.returnPassNames
        XCTAssertEqual([names.free, names.paid, names.section], ["Quick Queue", "Quick Queue", "Quick Queue"])
        XCTAssertFalse(ReturnTimeAvailability.showsReturnTime(resort: .seaworld, expressType: .none))
        XCTAssertFalse(ReturnTimeAvailability.showsReturnTime(resort: .seaworld, expressType: .expressNow))
        XCTAssertNil(AccessPass.held(at: .seaworld))
    }

    func testHeightsMatchLiveNames() {
        XCTAssertEqual(RideMetadata.info(for: "Mako®", resort: .seaworld)?.heightInches, 54)
        XCTAssertEqual(RideMetadata.info(for: "Infinity Falls®", resort: .seaworld)?.heightInches, 42)
        XCTAssertEqual(RideMetadata.info(for: "Expedition Odyssey Fire & Ice", resort: .seaworld)?.heightInches, 39)
        XCTAssertEqual(RideMetadata.info(for: "Ihu's Breakaway Falls", resort: .seaworld)?.heightInches, 48)
        XCTAssertNil(RideMetadata.info(for: "Whanau Way", resort: .seaworld), "height not confirmed — shown as unknown")
        XCTAssertNil(RideMetadata.info(for: "Mako", resort: .universal))
        XCTAssertFalse(RideMetadata.hasSingleRider(name: "Mako", resort: .seaworld))
        XCTAssertTrue(RideMetadata.isIndoor(name: "Expedition Odyssey Fire & Ice", resort: .seaworld))
    }

    func testCoasterCollection() {
        let all = ["Mako®", "Manta", "Kraken®", "Pipeline: The Surf Coaster", "Ice Breaker", "Penguin Trek"]
        XCTAssertTrue(RideMetadata.hasAllCoasters(for: .seaworld, riddenNames: all))
        XCTAssertFalse(RideMetadata.hasAllCoasters(for: .seaworld, riddenNames: Array(all.dropLast())))
    }

    /// Adding SeaWorld must not change who has the World Traveler badge.
    func testSeaWorldDoesNotCountTowardWorldTraveler() {
        XCTAssertFalse(LifetimeChallengeRules.isWorldTraveler(
            resorts: ["Walt Disney World", "Universal Orlando", "Tokyo Disney Resort", "SeaWorld Orlando"]))
    }

    // MARK: Rides the live feed doesn't mention

    func testOtherResortsStillShowMissingRidesClosed() {
        XCTAssertEqual(MissingRide.status(resort: .disney, feedHasRides: true, schedule: []), "CLOSED")
        XCTAssertEqual(MissingRide.status(resort: .universal, feedHasRides: false, schedule: []), "CLOSED")
    }

    /// Howl-O-Scream houses and unopened rides are in SeaWorld's catalog but not its feed.
    func testSeaWorldLeavesOutRidesItsFeedDoesNotList() {
        XCTAssertNil(MissingRide.status(resort: .seaworld, feedHasRides: true, schedule: []))
    }

    func testWaterParkRidesAreUnpostedWhileOpenAndClosedAfter() {
        let day = [hours("2026-12-29T10:30:00-05:00", "2026-12-29T17:00:00-05:00")]
        XCTAssertEqual(MissingRide.status(resort: .seaworld, feedHasRides: false, schedule: day,
                                          now: date("2026-12-29T18:00:00Z")), DisplayRide.unposted)
        XCTAssertEqual(MissingRide.status(resort: .seaworld, feedHasRides: false, schedule: day,
                                          now: date("2026-12-29T23:00:00Z")), "CLOSED")
        XCTAssertEqual(MissingRide.status(resort: .seaworld, feedHasRides: false, schedule: []), DisplayRide.unposted)
    }

    // MARK: Trip, bucket list

    func testTripResortsCanBeChangedButNotEmptied() {
        var trip = Trip(name: "Orlando", startDate: .now, endDate: .now,
                        resortsRaw: [ParkGroup.disney.rawValue], checklist: [])
        trip.setResort(.seaworld, included: true)
        trip.setResort(.seaworld, included: true)
        XCTAssertEqual(trip.resorts, [.disney, .seaworld])
        trip.setResort(.disney, included: false)
        trip.setResort(.seaworld, included: false)
        XCTAssertEqual(trip.resorts, [.seaworld])
        XCTAssertFalse(trip.isJapan)
    }

    func testRestaurantsAreSeeded() {
        let seeds = allSeedRestaurants.filter { $0.resort == ParkGroup.seaworld.rawValue }
        XCTAssertEqual(seeds.count, 44)
        XCTAssertEqual(Set(seeds.map(\.park)), ["SeaWorld Orlando", "Aquatica Orlando", "Discovery Cove Orlando"])
    }
}
