import SwiftData
import XCTest
@testable import ParkTrac

/// One ride, one permanent ID: the catalog's facts, and old records under former names and ids.
@MainActor
final class RideCatalogTests: XCTestCase {
    private let disney = ParkGroup.disney.rawValue, universal = ParkGroup.universal.rawValue
    // Today's live feed ids
    private let jungleCruise = "796b0a25-c51e-456e-9bb8-50a324e301b3"
    private let tianas = "73cb9445-0695-47a3-87ce-d08ae36b5f3c"
    private let spaceMountain = RideCatalog.ride(named: "Space Mountain")!.feedIds[0]
    // Made up: a feed id the ride "used to have"
    private let oldJungleCruise = "test-former-jungle-cruise"

    private func log(_ id: String, _ name: String, resort: String? = nil, park: String = "Magic Kingdom") -> RideLog {
        RideLog(rideId: id, rideName: name, parkId: "p", parkName: park, resort: resort ?? disney)
    }

    private func live(_ id: String, _ name: String, wait: Int? = nil) -> DisplayRide {
        DisplayRide(catalogId: id, name: name, parkId: "p", location: nil)
    }

    private func learnOldJungleCruise() {
        RideAliases.shared.learn([(feedId: oldJungleCruise, name: "Jungle Cruise", resortRaw: disney)])
    }

    // MARK: The catalog

    func testNoDuplicateIdsOrNames() {
        let rides = RideCatalog.rides
        XCTAssertGreaterThan(rides.count, 160)
        XCTAssertEqual(Set(rides.map(\.id)).count, rides.count)
        let feedIds = rides.flatMap(\.feedIds)
        XCTAssertEqual(Set(feedIds).count, feedIds.count)
        var owner: [String: String] = [:]
        for ride in rides {
            for name in ride.names {
                let key = RideCatalog.nameKey(name)
                XCTAssertFalse(key.isEmpty, ride.id)
                XCTAssertEqual(owner[key] ?? ride.id, ride.id, "\(name) belongs to two rides")
                owner[key] = ride.id
            }
        }
        XCTAssertTrue(RideCatalogData.badgeCoasters.isSubset(of: rides.map(\.id)))
        XCTAssertEqual(RideMetadata.resortCoasters.mapValues(\.count), [.disney: 8, .universal: 7, .seaworld: 6])
    }

    /// Every attraction themeparks.wiki listed in Orlando on 2 Jan 2027 is a ride in the catalog or
    /// knowingly left out.
    func testEveryLiveRideResolves() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "live-roster-2027-01-02", withExtension: "json"))
        let roster = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(roster.count, 200)
        for row in roster {
            let (resort, id, name) = (row[0], row[1], row[2])
            if RideCatalog.isKnownNotARide(name) { XCTAssertNil(RideCatalog.ride(feedId: id), name); continue }
            let byId = try XCTUnwrap(RideCatalog.ride(feedId: id), name)
            XCTAssertEqual(byId.resort.rawValue, resort, name)
            XCTAssertEqual(RideCatalog.ride(named: name, at: byId.resort)?.id, byId.id, name)
        }
    }

    func testCorrectedHeights() {
        let expected: [(String, ParkGroup, Int)] = [
            ("TRON Lightcycle / Run", .disney, 48), ("Big Thunder Mountain Railroad", .disney, 38),
            ("Tomorrowland Speedway", .disney, 32), ("Guardians of the Galaxy: Cosmic Rewind", .disney, 42),
            ("Star Wars: Rise of the Resistance", .disney, 40),
            ("TRANSFORMERS™: The Ride-3D", .universal, 40), ("Despicable Me Minion Mayhem", .universal, 40),
            ("Race Through New York Starring Jimmy Fallon", .universal, 40), ("E.T. Adventure", .universal, 34),
            ("MEN IN BLACK™ Alien Attack™", .universal, 42),
            ("Hagrid's Magical Creatures Motorbike Adventure™", .universal, 48), ("Curse of the Werewolf", .universal, 40),
        ]
        for (name, resort, inches) in expected {
            XCTAssertEqual(RideMetadata.info(for: name, resort: resort)?.heightInches, inches, name)
        }
        XCTAssertEqual(RideMetadata.info(for: "Tomorrowland Speedway", resort: .disney)?.aloneInches, 54)
    }

    func testAnUnconfirmedHeightIsNeverRideable() {
        for name in ["Tassie's Underwater Twist", "Whanau Way"] {
            let info = RideMetadata.info(for: name, resort: .seaworld)
            XCTAssertEqual(info?.isHeightConfirmed, false, name)
            XCTAssertEqual(info?.allows(heightCm: 180), false, name)
        }
        let check = HeightCheck(resort: .seaworld, listed: ["Brand New Ride", "Walkabout Waters"], heightCm: 180)
        XCTAssertTrue(Set(check.notConfirmed.map(\.name)).isSuperset(of: ["Whanau Way", "Brand New Ride"]))
        XCTAssertFalse(check.canRide.contains { ["Whanau Way", "Brand New Ride"].contains($0.name) })
        XCTAssertFalse((check.canRide + check.cannotRide + check.notConfirmed).contains { $0.name == "Walkabout Waters" })
    }

    func testHeightCheckerLeavesOutClosedAndUnopenedRides() {
        let check = HeightCheck(resort: .disney, listed: [], heightCm: 120 * 2.54)
        let names = Set((check.canRide + check.cannotRide + check.notConfirmed).map(\.name))
        XCTAssertTrue(names.contains("Jungle Cruise"))
        for closed in ["Splash Mountain", "DINOSAUR", "TriceraTop Spin", "Cars Ridge Run Rally"] { XCTAssertFalse(names.contains(closed), closed) }
        // Still known, for the records that have it
        XCTAssertEqual(RideCatalog.ride(named: "Splash Mountain")?.status, .closedForGood)
    }

    func testAMaximumHeightCounts() {
        let falls = RideMetadata.info(for: "Infinity Falls", resort: .seaworld)
        XCTAssertEqual(falls?.allows(heightCm: 77 * 2.54), true)
        XCTAssertEqual(falls?.allows(heightCm: 78 * 2.54), false)
        // Over 56 in, Pteranodon Flyers wants a child along; it isn't a ban
        let pteranodon = RideMetadata.info(for: "Pteranodon Flyers", resort: .universal)
        XCTAssertEqual(pteranodon?.allows(heightCm: 60 * 2.54), true)
        XCTAssertEqual(pteranodon?.allows(heightCm: 35 * 2.54), false)
        XCTAssertNotNil(pteranodon?.heightNote)
    }

    func testCentimetersNeverMakeAChildTallEnough() {
        // Universal's guide prints these
        for (inches, cm) in [(34, 87), (36, 92), (40, 102), (48, 122), (52, 133), (54, 138)] { XCTAssertEqual(HeightFormat.centimetres(atLeast: inches), cm) }
        XCTAssertEqual(HeightFormat.centimetres(atMost: 77), 195)
        for cm in 60...205 {
            let shown = HeightFormat.shown(cm: Double(cm), metric: false)
            XCTAssertLessThanOrEqual(Double(shown) * 2.54, Double(cm) + 0.01, "\(cm) cm")
            XCTAssertEqual(HeightFormat.shown(cm: Double(cm), metric: true), cm)
        }
        for inches in 24...80 {
            let cm = Double(inches) * 2.54
            XCTAssertEqual(HeightFormat.shown(cm: cm, metric: false), inches)
            XCTAssertEqual(HeightFormat.shown(cm: cm, metric: true), HeightFormat.centimetres(atLeast: inches))
        }
    }

    /// The feed can rename a ride and keep its id
    func testAKnownIdWithANewNameKeepsItsFacts() throws {
        let id = try XCTUnwrap(RideCatalog.ride(named: "Space Mountain")?.feedIds.first)
        let ride = DisplayRide(catalogId: id, name: "Space Mountain: Holiday Flight", parkId: "p", location: nil)
        XCTAssertEqual(ride.officialName, "Space Mountain")
        XCTAssertEqual(RideMetadata.info(for: ride.officialName, resort: .disney)?.heightInches, 44)
    }

    /// A closed ride's id can go to the ride that replaces it
    func testAClosedRidesIdUnderANewNameIsNotTheClosedRide() {
        let defaults = UserDefaults(suiteName: "closed-ride-ids")!
        defaults.removePersistentDomain(forName: "closed-ride-ids")
        let aliases = RideAliases(defaults: defaults)
        aliases.learn([(feedId: "dino-id", name: "DINOSAUR", resortRaw: disney)])
        XCTAssertEqual(aliases.permanentId(for: "dino-id"), "ak.dinosaur")
        let id = "test-\(UUID().uuidString)"
        RideAliases.shared.learn([(feedId: id, name: "DINOSAUR", resortRaw: disney)])
        XCTAssertEqual(RideCatalog.ride(feedId: id, name: "DINOSAUR", resortRaw: disney)?.id, "ak.dinosaur")
        XCTAssertNil(RideCatalog.ride(feedId: id, name: "Some New Ride", resortRaw: disney))
        RideAliases.shared.learn([(feedId: id, name: "Kilimanjaro Safaris", resortRaw: disney)])
        XCTAssertEqual(RideCatalog.ride(feedId: id)?.name, "Kilimanjaro Safaris")
    }

    func testAnUnknownRideIsNotGuessed() {
        XCTAssertNil(RideCatalog.ride(feedId: "nope", name: "Space Mountain Junior", resortRaw: disney))
        XCTAssertNil(RideMetadata.info(for: "The Haunted Mansion Parlor", resort: .disney))
        XCTAssertEqual(RideCatalog.officialName(feedId: "nope", name: "Brand New Ride", resortRaw: disney), "Brand New Ride")
        XCTAssertEqual(RideCatalog.feedIds(of: "nope"), ["nope"])
    }

    // MARK: Shared and separate counts

    func testHolidayAndNewThemesShareOneCount() {
        let same = [["Jungle Cruise", "Jingle Cruise"],
                    ["Rock 'n' Roller Coaster Starring Aerosmith", "Rock ’n’ Roller Coaster Starring The Muppets"],
                    ["Soarin' Around the World", "Soarin' Across America — New!"],
                    ["Living with the Land", "Living with the Land – Glimmering Greenhouses"]]
        for names in same {
            XCTAssertEqual(Set(names.map { RideCatalog.ride(named: $0)?.id }).count, 1, names[0])
            XCTAssertNotNil(RideCatalog.ride(named: names[0]))
        }
    }

    func testADifferentRideInTheSameSpotStartsItsOwn() {
        XCTAssertNotEqual(log("old", "Splash Mountain").officialName, log(tianas, "Tiana's Bayou Adventure").officialName)
        XCTAssertNotEqual(RideCatalog.ride(named: "DINOSAUR")?.id, RideCatalog.ride(named: "Indiana Jones and the Myth of the Jade Serpent")?.id)
        // Even if the feed handed the old ride's id to the new one
        XCTAssertEqual(log(tianas, "Splash Mountain").officialName, "Splash Mountain")
    }

    func testRemovedResortsNeverMatchAnOrlandoRide() {
        let tokyo = log("tokyo-space", "Space Mountain", resort: "Tokyo Disney Resort")
        XCTAssertEqual(tokyo.rideKey, "tokyo-space")
        XCTAssertFalse(tokyo.isOf(rideId: spaceMountain, named: "Space Mountain"))
    }

    func testWaitsRecordedInJapanTeachNothing() {
        let waits = [(feedId: "test-tokyo-space", name: "Space Mountain", parkId: "tokyo-disneyland"),
                     (feedId: "test-former-space", name: "Space Mountain", parkId: "mk")]
        RideAliases.shared.learnFromWaits(waits, resortsByPark: ["mk": .disney])
        XCTAssertNil(RideCatalog.ride(feedId: "test-tokyo-space"))
        XCTAssertEqual(RideCatalog.ride(feedId: "test-former-space")?.id, "mk.space-mountain")
        XCTAssertFalse(RideCatalog.feedIds(of: spaceMountain).contains("test-tokyo-space"))
    }

    // MARK: Old saved records

    func testOldLogsStillCountUnderFormerNamesAndIds() {
        let logs = [log("gone-id", "Jungle Cruise"), log(jungleCruise, "Jingle Cruise"), log("", "Jungle Cruise")]
        XCTAssertEqual(Dictionary(logs.map { ($0.officialName, 1) }, uniquingKeysWith: +), ["Jungle Cruise": 3])
        XCTAssertTrue(logs.allSatisfy { $0.isOf(rideId: jungleCruise, named: "Jingle Cruise") })
        XCTAssertEqual(logs.map(\.rideName), ["Jungle Cruise", "Jingle Cruise", "Jungle Cruise"], "the records themselves don't change")
        let badge = allBadges.first { $0.id == "ride_repeat" }
        let ten = (0..<5).map { _ in log("gone-id", "Jungle Cruise") } + (0..<5).map { _ in log(jungleCruise, "Jingle Cruise") }
        XCTAssertEqual(badge?.isEarned([], [], ten), true)
        XCTAssertEqual(badge?.isEarned([], [], Array(ten.dropLast())), false)
    }

    func testAnUnknownRidesLogsKeepCounting() {
        let logs = [log("x1", "Some Old Ride"), log("x1", "Some Old Ride")]
        XCTAssertEqual(Set(logs.map(\.officialName)), ["Some Old Ride"])
        XCTAssertTrue(logs[0].isOf(rideId: "x1", named: "Some Old Ride"))
        XCTAssertFalse(logs[0].isOf(rideId: jungleCruise, named: "Jingle Cruise"))
    }

    func testBingoCountsAHolidayVersion() {
        let progress = ParkBingo.progress(roster: ["Jingle Cruise", "Haunted Mansion"], riddenThisTrip: ["Jungle Cruise"])
        XCTAssertEqual(progress.ridden, ["Jungle Cruise"])
        XCTAssertEqual(progress.remaining, ["Haunted Mansion"])
    }

    func testAFormerIdIsLearnedFromARecordAndFindsTodaysRide() {
        learnOldJungleCruise()
        XCTAssertTrue(RideCatalog.isSame(oldJungleCruise, jungleCruise))
        XCTAssertEqual(RideCatalog.live(oldJungleCruise, in: [live(jungleCruise, "Jingle Cruise")])?.id, jungleCruise)
        // An unknown name teaches nothing
        RideAliases.shared.learn([(feedId: "test-unknown", name: "Brand New Ride", resortRaw: disney)])
        XCTAssertNil(RideCatalog.ride(feedId: "test-unknown"))
    }

    func testRecordsOnThePhoneTeachFormerIdsAndStayAsTheyWere() async throws {
        let container = try PocketAppTests.makeContainer()
        container.mainContext.insert(log("test-former-splash", "Splash Mountain"))
        try container.mainContext.save()
        await RideAliases.shared.learnFromRecords(in: container)
        XCTAssertEqual(RideCatalog.ride(feedId: "test-former-splash")?.name, "Splash Mountain")
        let saved = try container.mainContext.fetch(FetchDescriptor<RideLog>())
        XCTAssertEqual(saved.map(\.rideId), ["test-former-splash"])
        XCTAssertEqual(saved.map(\.rideName), ["Splash Mountain"])
    }

    /// The same questions the ride's page asks the database
    func testARidesPageFindsRecordsUnderEveryIdAndName() throws {
        learnOldJungleCruise()
        let container = try PocketAppTests.makeContainer(), context = container.mainContext
        for log in [log(oldJungleCruise, "Jungle Cruise"), log("gone-id", "Jungle Cruise"), log(jungleCruise, "Jingle Cruise"),
                    log("tokyo", "Jungle Cruise", resort: "Tokyo Disney Resort"), log(spaceMountain, "Space Mountain")] { context.insert(log) }
        context.insert(PlanItem(title: "Jungle Cruise", kind: "ride", rideId: oldJungleCruise))
        context.insert(PlanItem(title: "A note"))
        context.insert(RideAlert(rideId: oldJungleCruise, rideName: "Jungle Cruise", thresholdMinutes: 20))
        try context.save()
        let ids = RideCatalog.feedIds(of: jungleCruise), optionalIds = ids.map(Optional.some), raw = disney
        let names = RideCatalog.ride(feedId: jungleCruise)?.names ?? []
        XCTAssertEqual(try context.fetch(FetchDescriptor<RideLog>(predicate: #Predicate {
            ids.contains($0.rideId) || ($0.resort == raw && names.contains($0.rideName)) })).count, 3)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlanItem>(predicate: #Predicate { optionalIds.contains($0.rideId) && !$0.isDone })).count, 1)
        try RideActions.clearAlert(jungleCruise, context: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<RideAlert>()).map(\.isActive), [false])
    }

    func testPredictionsReadWaitsUnderEveryId() throws {
        learnOldJungleCruise()
        let schema = Schema(PersistenceController.telemetryModels)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        let context = container.mainContext, start = Date.now.addingTimeInterval(-600)
        context.insert(DowntimeRecord(rideId: oldJungleCruise, rideName: "Jungle Cruise", parkId: "p", downStart: start))
        try context.save()
        let found = WaitTimePredictionService.predict(rideId: jungleCruise, parkGroup: .disney, currentStatus: "DOWN", context: context)
        XCTAssertEqual(found.closureElapsedMinutes, 10)
    }

    func testRecordedWaitsUnderAFormerIdAreTheRidesHistory() {
        learnOldJungleCruise()
        var history = WaitHistory()
        let now = Date.now
        history.add(rideId: jungleCruise, date: now.addingTimeInterval(-60), wait: 30, status: "OPERATING")
        history.add(rideId: oldJungleCruise, date: now.addingTimeInterval(-3600), wait: 50, status: "OPERATING")
        history.add(rideId: spaceMountain, date: now, wait: 90, status: "OPERATING")
        let samples = history.samples(for: [jungleCruise], since: now.addingTimeInterval(-7200))
        XCTAssertEqual(samples[jungleCruise]?.map(\.wait), [50, 30])
        let timed = (0..<2).map { _ in WaitReality.Timed(rideId: oldJungleCruise, posted: 40, actual: 20) }
        XCTAssertEqual(WaitReality.adjustment(for: jungleCruise, timed: timed)?.basis, .thisRide(2))
    }

    // MARK: Must-Dos

    func testAnOldStarLightsUpTodaysRideAndCanBeCleared() {
        learnOldJungleCruise()
        let state = AppState(), before = state.savedWishes
        defer { state.savedWishes = before }
        state.savedWishes = [oldJungleCruise, spaceMountain]
        XCTAssertTrue(state.wishList.contains(jungleCruise))
        XCTAssertEqual(state.mustDos(in: [live(jungleCruise, "Jingle Cruise"), live(tianas, "Tiana's Bayou Adventure")]).map(\.id), [jungleCruise])
        state.toggleWish(jungleCruise)
        XCTAssertFalse(state.wishList.contains(jungleCruise))
        XCTAssertEqual(state.savedWishes, [spaceMountain], "the former id is gone too")
        state.toggleWish(jungleCruise)
        XCTAssertEqual(state.savedWishes, [spaceMountain, jungleCruise])
    }

    /// The railroad is one ride with three stations in the feed: one star, one alert.
    func testARideListedTwiceIsOneMustDo() {
        let stations = RideCatalog.ride(named: "Walt Disney World Railroad")!.feedIds
        XCTAssertEqual(stations.count, 3)
        let rides = stations.map { live($0, "Walt Disney World Railroad") }
        XCTAssertEqual(RideCatalog.todaysRides(for: [stations[1]], in: rides).map(\.id), [stations[1]])
        RideAliases.shared.learn([(feedId: "test-former-station", name: "Walt Disney World Railroad", resortRaw: disney)])
        XCTAssertEqual(RideCatalog.todaysRides(for: ["test-former-station"], in: rides).count, 1)
    }

    // MARK: Alerts

    func testTheServerGetsTodaysFeedId() {
        learnOldJungleCruise()
        RideAliases.shared.noteLive([live(jungleCruise, "Jingle Cruise")], resort: .disney)
        let day = Calendar.current.startOfDay(for: .now)
        let reopen = ReopenWatch(rideId: oldJungleCruise, rideName: "Jungle Cruise", parkId: "mk", parkName: "Magic Kingdom", resortRaw: disney, day: day)
        let unknown = ReopenWatch(rideId: "new-ride", rideName: "Brand New Ride", parkId: "mk", parkName: "Magic Kingdom", resortRaw: disney, day: day)
        let sent = InstantAlertsPayload.watches(ll: [], alerts: [], reopen: [reopen, unknown], accessPass: { _ in nil })
        XCTAssertEqual(sent.map(\.rideId), [jungleCruise, "new-ride"])
        XCTAssertEqual(sent.map(\.id), [reopen.id.uuidString, unknown.id.uuidString])
    }

    func testAPlanPickedUnderAFormerIdIsDone() {
        learnOldJungleCruise()
        var plan = DayItinerary(day: .now, resortRaw: disney, rides: [.init(id: oldJungleCruise, name: "Jungle Cruise", parkId: "p"),
                                                                     .init(id: spaceMountain, name: "Space Mountain", parkId: "p")],
                                shows: [], interests: [], notes: "", aiOrder: [], aiSummary: nil, extras: [])
        plan.doneIds = [jungleCruise]
        XCTAssertEqual(plan.remainingRides.map(\.id), [spaceMountain])
        // Done is kept under the id it was picked with, so logging the ride too doesn't count it twice
        XCTAssertEqual(plan.pickedIds(for: jungleCruise), [oldJungleCruise])
        XCTAssertEqual(plan.pickedIds(for: tianas), [tianas])
    }

    // MARK: Milestones

    /// Combining a ride's old and new counts mustn't set off a milestone it passed long ago.
    func testNoMilestoneForACountThatWasAlreadyThere() throws {
        let key = "milestoneCount_\(universal)_ioa.hulk", defaults = UserDefaults.standard
        defaults.removeObject(forKey: key)
        defer { defaults.removeObject(forKey: key); defaults.removeObject(forKey: "milestoneCount_overall_\(universal)") }
        let container = try PocketAppTests.makeContainer(), context = container.mainContext
        let hulk = RideCatalog.ride(named: "The Incredible Hulk Coaster")!.feedIds[0]
        for id in ["former", "former", hulk] { context.insert(log(id, "The Incredible Hulk Coaster®", resort: universal)) }
        try context.save()
        RideMilestoneService.checkMilestones(rideId: hulk, rideName: "The Incredible Hulk Coaster®", resort: universal, context: context)
        XCTAssertEqual(defaults.integer(forKey: key), 3)
        XCTAssertNil(RideMilestone.crossed(oldCount: 11, newCount: 12))
    }

    // MARK: Speed

    func testLookupsAreFast() {
        let names = RideCatalog.rides.flatMap(\.names), ids = RideCatalog.rides.flatMap(\.feedIds)
        let logs = (0..<5_000).map { log(ids[$0 % ids.count], names[$0 % names.count]) }
        let saved = Set(ids.prefix(40))
        let start = ContinuousClock.now
        var found = 0
        for log in logs where !log.officialName.isEmpty { found += 1 }
        for id in ids { for _ in 0..<50 where RideCatalog.ride(feedId: id) != nil { found += 1 } }
        for _ in 0..<50 { found += RideCatalog.withAllIds(saved).count }
        let took = start.duration(to: .now)
        XCTAssertGreaterThan(found, 10_000)
        XCTAssertLessThan(took, .seconds(1), "a debug build on a busy Mac; a scan of the table takes far longer")
    }
}
