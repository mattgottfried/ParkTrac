import XCTest
@testable import ParkTrac

/// Ride heights, name matching, single rider, rest stops, sensory flags.
final class RideHeightTests: XCTestCase {

    func testLookupIsPunctuationInsensitive() {
        // API names carry ®/™ and different dashes
        XCTAssertEqual(RideMetadata.info(for: "Jurassic World VelociCoaster®", resort: .universal)?.heightInches, 51)
        XCTAssertNil(RideMetadata.info(for: "Some New Ride", resort: .universal))
    }

    func testFormattingBothWays() throws {
        let slinky = try XCTUnwrap(RideMetadata.info(for: "Slinky Dog Dash", resort: .disney))
        XCTAssertEqual(HeightFormat.short(slinky, metric: false), "38\"")
        XCTAssertEqual(HeightFormat.short(slinky, metric: true), "97 cm")
        XCTAssertEqual(HeightFormat.spoken(slinky, metric: true), "97 centimeters")
        let noReq = try XCTUnwrap(RideMetadata.info(for: "Haunted Mansion", resort: .disney))
        XCTAssertNil(HeightFormat.short(noReq, metric: true))
    }

    func testGuestHeight() {
        XCTAssertEqual(HeightFormat.guest(cm: 48 * 2.54, metric: false), "4' 0\"")
        XCTAssertEqual(HeightFormat.guest(cm: 121.9, metric: true), "122 cm")
    }

    func testEligibility() throws {
        // TRON is 48", not the 40" the app once had
        let tron = try XCTUnwrap(RideMetadata.info(for: "TRON Lightcycle / Run", resort: .disney))
        XCTAssertFalse(tron.allows(heightCm: 40 * 2.54))
        XCTAssertTrue(tron.allows(heightCm: 48 * 2.54))
        XCTAssertTrue(RideInfo(heightInches: nil, thrill: .family, type: .family, lightningLane: false).allows(heightCm: 60))
    }

    // MARK: Single rider / alternate ride suggestion

    func testSingleRiderFollowsTheParksLists() {
        XCTAssertTrue(RideMetadata.hasSingleRider(name: "The Incredible Hulk Coaster", resort: .universal))
        XCTAssertTrue(RideMetadata.hasSingleRider(name: "Revenge of the Mummy™", resort: .universal), "punctuation-insensitive")
        XCTAssertFalse(RideMetadata.hasSingleRider(name: "Jurassic World VelociCoaster", resort: .universal), "Universal says it has none")
        for name in ["Test Track", "Remy's Ratatouille Adventure", "Star Wars: Rise of the Resistance",
                     "Millennium Falcon: Smugglers Run", "Rock 'n' Roller Coaster Starring The Muppets"] {
            XCTAssertTrue(RideMetadata.hasSingleRider(name: name, resort: .disney), name)
        }
        XCTAssertFalse(RideMetadata.hasSingleRider(name: "Space Mountain", resort: .disney))
        XCTAssertFalse(RideMetadata.hasSingleRider(name: "Big Thunder Mountain Railroad", resort: .disney), "no single rider line")
    }

    func testAlternateSuggestionPrefersSingleRiderOverASimilarRide() {
        let kind = AlternateRideSuggestion.suggest(
            rideName: "The Incredible Hulk Coaster", waitMinutes: 60, isOperating: true,
            candidates: [(name: "Jurassic World VelociCoaster", waitMinutes: 20, isOperating: true)],
            resort: .universal)
        XCTAssertEqual(kind, .singleRider)
    }

    func testAlternateSuggestionFindsASimilarShorterRide() {
        let kind = AlternateRideSuggestion.suggest(
            rideName: "Space Mountain", waitMinutes: 80, isOperating: true,
            candidates: [
                (name: "Big Thunder Mountain Railroad", waitMinutes: 30, isOperating: true),  // same type (coaster), short enough
                (name: "Haunted Mansion", waitMinutes: 10, isOperating: true),                // different type
                (name: "Seven Dwarfs Mine Train", waitMinutes: 75, isOperating: true),        // same type but not short enough
            ], resort: .disney)
        XCTAssertEqual(kind, .similarRide(name: "Big Thunder Mountain Railroad", waitMinutes: 30))
    }

    func testNoSuggestionBelowTheBusyThreshold() {
        XCTAssertNil(AlternateRideSuggestion.suggest(rideName: "Space Mountain", waitMinutes: 20, isOperating: true,
                                                      candidates: [], resort: .disney))
    }

    func testNoSuggestionWhenNothingIsActuallyShorter() {
        let kind = AlternateRideSuggestion.suggest(
            rideName: "Space Mountain", waitMinutes: 50, isOperating: true,
            candidates: [(name: "Big Thunder Mountain Railroad", waitMinutes: 40, isOperating: true)],
            resort: .disney)
        XCTAssertNil(kind)
    }

    // MARK: Rest stop suggestion

    func testRestStopPrefersAShowStartingSoon() {
        let kind = RestStopSuggestion.pick(
            shows: [(name: "Country Bear Jamboree", isOperating: true, startsInMinutes: 10)],
            rides: [(name: "Living with the Land", isOperating: true, waitMinutes: 5)],
            resort: .disney)
        XCTAssertEqual(kind, .show(name: "Country Bear Jamboree", startsInMinutes: 10))
    }

    func testRestStopFallsBackToShortestIndoorRide() {
        let kind = RestStopSuggestion.pick(
            shows: [],
            rides: [
                (name: "Living with the Land", isOperating: true, waitMinutes: 5),
                (name: "Jungle Cruise", isOperating: true, waitMinutes: 2),  // not indoor
            ],
            resort: .disney)
        XCTAssertEqual(kind, .ride(name: "Living with the Land", waitMinutes: 5))
    }

    func testRestStopIgnoresShowsFartherOutThanTheLeadTime() {
        let kind = RestStopSuggestion.pick(
            shows: [(name: "Country Bear Jamboree", isOperating: true, startsInMinutes: 90)],
            rides: [(name: "Living with the Land", isOperating: true, waitMinutes: 5)],
            resort: .disney)
        XCTAssertEqual(kind, .ride(name: "Living with the Land", waitMinutes: 5))
    }

    func testNoRestStopWhenNothingIndoorIsAvailable() {
        XCTAssertNil(RestStopSuggestion.pick(
            shows: [(name: "Country Bear Jamboree", isOperating: false, startsInMinutes: 10)],
            rides: [(name: "Jungle Cruise", isOperating: true, waitMinutes: 2)],
            resort: .disney))
    }

    // MARK: Sensory heads-up

    func testSensoryFlagsForAKnownRide() {
        let flags = RideSensory.flags(for: "Space Mountain")
        XCTAssertEqual(flags.labels, ["Loud", "Dark", "Sudden moments"])
    }

    func testSensoryFlagsMatchAnApiNameVariant() {
        XCTAssertTrue(RideSensory.flags(for: "Rock 'n' Roller Coaster Starring Aerosmith Presented by Firehouse Rocks")
            .contains(.loud))
    }

    func testNoSensoryFlagsForAGentleRide() {
        XCTAssertTrue(RideSensory.flags(for: "Dumbo the Flying Elephant").isEmpty)
    }

    // MARK: Ride-type completion challenge

    func testTypeBingoGroupsAndCountsByType() {
        let roster: [(name: String, type: RideType)] = [
            ("Space Mountain", .coaster), ("Big Thunder", .coaster), ("Haunted Mansion", .darkRide),
        ]
        let progress = TypeBingo.progress(roster: roster, riddenThisTrip: ["Space Mountain"])
        let coaster = progress.first { $0.type == .coaster }
        let darkRide = progress.first { $0.type == .darkRide }
        XCTAssertEqual(coaster?.ridden, 1)
        XCTAssertEqual(coaster?.total, 2)
        XCTAssertEqual(darkRide?.ridden, 0)
        XCTAssertEqual(darkRide?.total, 1)
    }

    func testTypeBingoEmptyWithNoRoster() {
        XCTAssertTrue(TypeBingo.progress(roster: [], riddenThisTrip: []).isEmpty)
    }

    // MARK: Thrill-level completion challenge

    func testThrillBingoOrdersFamilyToExtreme() {
        let roster: [(name: String, level: ThrillLevel)] = [
            ("A", .extreme), ("B", .family), ("C", .thrilling),
        ]
        let progress = ThrillBingo.progress(roster: roster, riddenThisTrip: ["A"])
        XCTAssertEqual(progress.map(\.level), [.family, .thrilling, .extreme])
        XCTAssertEqual(progress.first { $0.level == .extreme }?.ridden, 1)
    }

    func testThrillBingoEmptyWithNoRoster() {
        XCTAssertTrue(ThrillBingo.progress(roster: [], riddenThisTrip: []).isEmpty)
    }
}
