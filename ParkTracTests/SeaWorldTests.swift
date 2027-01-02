import XCTest
@testable import ParkTrac

/// SeaWorld Orlando (SeaWorld, Aquatica, Discovery Cove).
final class SeaWorldTests: XCTestCase {

    private func hours(_ open: String, _ close: String) -> ParkScheduleDay {
        ParkScheduleDay(date: String(open.prefix(10)), openingTime: open, closingTime: close,
                        type: "OPERATING", description: nil)
    }

    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testResortBasics() {
        XCTAssertEqual(ParkGroup.seaworld.timeZone.identifier, "America/New_York")
        XCTAssertEqual(ParkGroup.seaworld.apiSlug, "seaworldorlandoresort")
    }

    // MARK: Annual pass

    /// Persisted in iCloud and SwiftData.
    func testPassTierRawValuesNeverChange() {
        XCTAssertEqual(SeaWorldPassTier.allCases.map(\.rawValue),
                       ["None", "Bronze Pass", "Silver Pass", "Gold Pass", "Platinum Pass"])
    }

    func testOnlyBronzeHasBlockouts() {
        XCTAssertTrue(BlockOutService.isBlockedOut(day(2027, 7, 4), seaworld: .bronze))
        XCTAssertTrue(BlockOutService.isBlockedOut(day(2027, 12, 25), seaworld: .bronze))
        XCTAssertFalse(BlockOutService.isBlockedOut(day(2027, 7, 5), seaworld: .bronze))
        for tier in SeaWorldPassTier.allCases where tier != .bronze {
            XCTAssertFalse(BlockOutService.isBlockedOut(day(2027, 7, 4), seaworld: tier), tier.rawValue)
        }
    }

    func testAquaticaHasItsOwnBlockouts() {
        XCTAssertTrue(BlockOutService.isAquaticaBlockedOut(day(2027, 5, 30), seaworld: .bronze))
        XCTAssertFalse(BlockOutService.isBlockedOut(day(2027, 5, 30), seaworld: .bronze))
        XCTAssertFalse(BlockOutService.isAquaticaBlockedOut(day(2027, 5, 30), seaworld: .gold))
    }

    func testDiscountsAndPricesRiseWithTier() {
        let tiers: [SeaWorldPassTier] = [.bronze, .silver, .gold, .platinum]
        XCTAssertEqual(tiers.map(PassDiscountRates.seaworldMerchRate), [0.05, 0.10, 0.20, 0.30])
        XCTAssertEqual(tiers.map(PassDiscountRates.seaworldFoodRate), [0, 0.05, 0.10, 0.15])
        let prices = tiers.compactMap { PassDiscountRates.referencePrice($0) }
        XCTAssertEqual(prices, [198, 279, 315, 549], "seaworld.com's regular prices, January 2, 2027")
        XCTAssertNil(PassDiscountRates.referencePrice(SeaWorldPassTier.none))
    }

    func testUpgradeLadder() {
        XCTAssertEqual(PassUpgradeAdvisor.nextTier(SeaWorldPassTier.bronze), .silver)
        XCTAssertEqual(PassUpgradeAdvisor.nextTier(SeaWorldPassTier.gold), .platinum)
        XCTAssertNil(PassUpgradeAdvisor.nextTier(SeaWorldPassTier.platinum))
        XCTAssertNil(PassUpgradeAdvisor.nextTier(SeaWorldPassTier.none))
    }

    func testOffersUnlockByTier() {
        func titles(_ tier: SeaWorldPassTier) -> [String] {
            allAPOffers.filter { $0.resort == ParkGroup.seaworld.rawValue
                && $0.isUnlocked(disneyTier: .incredi, universalTier: .premier, seaworldTier: tier) }.map(\.id)
        }
        XCTAssertEqual(titles(.none), [])
        XCTAssertEqual(titles(.bronze), ["seaworld_merch"])
        XCTAssertTrue(titles(.silver).contains("seaworld_parking"))
        XCTAssertFalse(titles(.silver).contains("seaworld_preferred"))
        XCTAssertTrue(titles(.platinum).contains("seaworld_vip"))
        // A SeaWorld pass unlocks nothing elsewhere
        XCTAssertFalse(allAPOffers.contains { $0.resort != ParkGroup.seaworld.rawValue
            && $0.isUnlocked(disneyTier: .none, universalTier: .none, seaworldTier: .platinum) })
    }

    func testGuestPassLookup() {
        let guest = Guest(name: "Sam", hasSeaWorldPass: true)
        XCTAssertTrue(guest.hasPass(at: .seaworld))
        XCTAssertFalse(guest.hasPass(at: .universal))
        XCTAssertFalse(guest.hasPassTier(at: .seaworld), "no tier picked yet")
        guest.seaworldPassTier = SeaWorldPassTier.silver.rawValue
        XCTAssertTrue(guest.hasPassTier(at: .seaworld))
    }

    // MARK: RAP

    func testRAPReturnsAfterThePostedWait() {
        XCTAssertEqual(AccessPass.rap.returnDelayMinutes(postedWait: 45), 45)
        XCTAssertFalse(AccessPass.rap.isBookedInApp)
        XCTAssertTrue(AccessPass.das.isBookedInApp)
        XCTAssertEqual(AccessPass.rap.alertSentence(postedWait: 0),
                       "Take your RAP sheet to the ride entrance now to return right away.")
        XCTAssertEqual(AccessPass.das.alertSentence(postedWait: 0), "Book your DAS now to return right away.")
    }

    func testRAPOnlyWhenTurnedOn() {
        let ud = UserDefaults.standard, saved = ud.object(forKey: "hasRAP")
        defer { ud.set(saved, forKey: "hasRAP") }
        ud.set(false, forKey: "hasRAP")
        XCTAssertNil(AccessPass.held(at: .seaworld))
        ud.set(true, forKey: "hasRAP")
        XCTAssertEqual(AccessPass.held(at: .seaworld), .rap)
    }

    /// Quick Queue is SeaWorld's own product and has no return times.
    func testQuickQueueNotLightningLane() {
        let names = ParkGroup.seaworld.returnPassNames
        XCTAssertEqual([names.free, names.paid, names.section], ["Quick Queue", "Quick Queue", "Quick Queue"])
        XCTAssertFalse(ReturnTimeAvailability.showsReturnTime(resort: .seaworld, expressType: .none))
        XCTAssertFalse(ReturnTimeAvailability.showsReturnTime(resort: .seaworld, expressType: .expressNow))
    }

    func testHeightsMatchLiveNames() {
        XCTAssertEqual(RideMetadata.info(for: "Mako®", resort: .seaworld)?.heightInches, 54)
        XCTAssertEqual(RideMetadata.info(for: "Infinity Falls®", resort: .seaworld)?.heightInches, 42)
        XCTAssertEqual(RideMetadata.info(for: "Expedition Odyssey Fire & Ice", resort: .seaworld)?.heightInches, 39)
        XCTAssertEqual(RideMetadata.info(for: "Ihu's Breakaway Falls", resort: .seaworld)?.heightInches, 48)
        XCTAssertEqual(RideMetadata.info(for: "Whanau Way", resort: .seaworld)?.isHeightConfirmed, false, "SeaWorld's pages disagree")
        XCTAssertNil(RideMetadata.info(for: "Mako", resort: .universal))
        XCTAssertFalse(RideMetadata.hasSingleRider(name: "Mako", resort: .seaworld))
        XCTAssertTrue(RideMetadata.isIndoor(name: "Expedition Odyssey Fire & Ice", resort: .seaworld))
    }

    func testCoasterCollection() {
        let all = ["Mako®", "Manta", "Kraken®", "Pipeline: The Surf Coaster", "Ice Breaker", "Penguin Trek"]
        XCTAssertTrue(RideMetadata.hasAllCoasters(for: .seaworld, riddenNames: all))
        XCTAssertFalse(RideMetadata.hasAllCoasters(for: .seaworld, riddenNames: Array(all.dropLast())))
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
    }

    func testHotelsAndCharactersAreSeeded() {
        let hotels = allSeedHotels.filter { $0.resort == ParkGroup.seaworld.rawValue }
        XCTAssertEqual(hotels.count, 20)
        XCTAssertEqual(Set(hotels.map(\.tier)), ["Official Hotel", "Hotel Partner"])
        XCTAssertEqual(Set(allSeedHotels.map(\.name)).count, allSeedHotels.count, "names are the seed key")
        XCTAssertEqual(allCharacterAppearances.filter { $0.resort == ParkGroup.seaworld.rawValue }.count, 5)
        XCTAssertTrue(RideSensory.flags(for: "Kraken®").contains(.suddenMoment))
    }

    func testRestaurantsAreSeeded() {
        let seeds = allSeedRestaurants.filter { $0.resort == ParkGroup.seaworld.rawValue }
        XCTAssertEqual(seeds.count, 43)
        XCTAssertEqual(Set(seeds.map(\.park)), ["SeaWorld Orlando", "Aquatica Orlando", "Discovery Cove Orlando"])
    }
}
