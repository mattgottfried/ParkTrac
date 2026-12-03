import XCTest
@testable import ParkTrac

final class EpicReservationTests: XCTestCase {
    private let matt = EpicPassMember(key: EpicPassMember.selfKey, name: "Matt", tier: .premier, hasEpic: true)
    private let heather = EpicPassMember(key: EpicPassMember.guestKey("Heather"), name: "Heather", tier: .power, hasEpic: true)

    private func res(_ day: String, _ members: [EpicPassMember]) -> EpicReservation {
        EpicReservation(day: day, memberKeys: members.map(\.key), memberNames: members.map(\.name))
    }

    func testDayKeysRoundTrip() {
        let date = EpicDay.date("2027-03-15")!
        XCTAssertEqual(EpicDay.key(date), "2027-03-15")
        XCTAssertNil(EpicDay.date("nope"))
    }

    func testPlatinumHasNoEpicBlockoutsSilverDoes() {
        XCTAssertFalse(EpicBlockouts.isBlocked("2027-03-20", tier: .premier))
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-03-20", tier: .power), "Silver: Mar 15 – 27")
        XCTAssertFalse(EpicBlockouts.isBlocked("2027-02-10", tier: .power))
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-12-20", tier: .power), "Silver: Dec 18 – 31, 2027")
        XCTAssertFalse(EpicBlockouts.isBlocked("2027-12-17", tier: .power))
        XCTAssertFalse(EpicBlockouts.isBlocked("2027-07-15", tier: .power), "Silver is open all summer")
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-07-04", tier: .seasonal), "Bronze: all of July")
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-01-17", tier: .seasonal), "Bronze: MLK weekend")
        XCTAssertFalse(EpicBlockouts.isBlocked("2027-01-17", tier: .power), "Silver isn't")
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-04-02", tier: .seasonal), "Bronze: Mar 15 – Apr 3")
        XCTAssertTrue(EpicBlockouts.isBlocked("2027-01-02", tier: .premier), "nobody before Jan 4, 2027")
    }

    func testUpcomingBlockoutsAreClippedAndReadable() {
        let silver = EpicBlockouts.upcoming(for: .power, from: "2027-03-20")
        XCTAssertEqual(silver, [EpicBlockouts.Range(start: "2027-03-20", end: "2027-03-27"),
                                EpicBlockouts.Range(start: "2027-12-18", end: "2027-12-31")])
        XCTAssertEqual(EpicBlockouts.text(EpicBlockouts.Range(start: "2027-03-15", end: "2027-03-27"), today: "2027-01-10"),
                       "Mar 15 – 27")
        XCTAssertTrue(EpicBlockouts.upcoming(for: .premier, from: "2027-01-10").isEmpty)
    }

    func testHeldCountsOnlyUpcomingVisitsForThatMember() {
        let all = [res("2027-01-10", [matt, heather]), res("2027-02-01", [matt]), res("2027-01-05", [heather])]
        XCTAssertEqual(EpicReservationRules.held(by: matt.key, in: all, today: "2027-01-08"), 2)
        XCTAssertEqual(EpicReservationRules.held(by: heather.key, in: all, today: "2027-01-08"), 1,
                       "the Jan 5 visit has passed and no longer counts")
    }

    func testIssuesWarnAboutLimitBlockoutAndMissingEpic() {
        let held = [res("2027-02-01", [heather]), res("2027-02-08", [heather])]
        let issues = EpicReservationRules.issues(day: "2027-03-20", members: [matt, heather],
                                                 reservations: held, today: "2027-01-08")
        XCTAssertTrue(issues.contains(.blockedOut("Heather")))
        XCTAssertTrue(issues.contains(.atLimit("Heather")))
        XCTAssertFalse(issues.contains(.blockedOut("Matt")))

        let noEpic = EpicPassMember(key: "guest:Sam", name: "Sam", tier: .preferred, hasEpic: false)
        XCTAssertEqual(EpicReservationRules.issues(day: "2027-02-01", members: [noEpic], reservations: [], today: "2027-01-08"),
                       [.noEpic("Sam")])
        XCTAssertTrue(EpicReservationRules.issues(day: "2027-01-02", members: [matt], reservations: [], today: "2026-12-03")
            .contains(.beforeOpening))
    }

    func testEditingAReservationDoesNotCountAgainstItself() {
        let a = res("2027-02-01", [heather]), b = res("2027-02-08", [heather])
        let issues = EpicReservationRules.issues(day: "2027-02-10", members: [heather], reservations: [a, b],
                                                 today: "2027-01-08", editing: b.id)
        XCTAssertFalse(issues.contains(.atLimit("Heather")))
    }

    // MARK: Siri + watch list

    func testSpokenNamesMatchMembers() {
        let members = [matt, heather, EpicPassMember(key: "guest:Sam", name: "Sam", tier: .preferred, hasEpic: false)]
        XCTAssertEqual(EpicPassMembers.match([], in: members).map(\.name), ["Matt", "Heather"], "empty means everyone with Epic")
        XCTAssertEqual(EpicPassMembers.match(["both"], in: members).map(\.name), ["Matt", "Heather"])
        XCTAssertEqual(EpicPassMembers.match(["me"], in: members).map(\.name), ["Matt"])
        XCTAssertEqual(EpicPassMembers.match(["heather"], in: members).map(\.name), ["Heather"])
        XCTAssertTrue(EpicPassMembers.match(["Sam"], in: members).isEmpty, "no Epic on Sam's pass")
    }

    func testMembersBuildFromSettingsPassAndGuests() {
        let built = EpicPassMembers.build(selfName: "Matt", selfTier: .premier, selfEpic: true, guests: [
            .init(name: " Heather ", hasUniversalPass: true, tierRaw: "Power Pass", hasEpic: true),
            .init(name: "Grandma", hasUniversalPass: false, tierRaw: "", hasEpic: false),
        ])
        XCTAssertEqual(built.map(\.name), ["Matt", "Heather"])
        XCTAssertEqual(built.last?.tier, .power)
        XCTAssertEqual(built.last?.key, EpicPassMember.guestKey("Heather"))
    }

    func testSiriSummaries() {
        let r = [res("2027-03-06", [matt, heather])]
        let next = EpicReservationRules.nextSummary(reservations: r, members: [matt, heather], today: "2027-02-01")
        XCTAssertTrue(next.contains("March 6"), next)
        XCTAssertTrue(next.contains("Heather 1 of 2"), next)
        XCTAssertTrue(EpicReservationRules.nextSummary(reservations: [], members: [matt], today: "2027-02-01")
            .contains("No Epic Universe reservations"))
        let logged = EpicReservationRules.loggedSummary(day: "2027-03-20", names: ["Matt", "Heather"],
                                                       issues: [.blockedOut("Heather")])
        XCTAssertTrue(logged.contains("Heather's pass may be blocked out"), logged)
    }

    // MARK: Live availability (Parky)

    func testSegmentsForEachTier() {
        XCTAssertEqual(EpicAvailability.segment(for: .power), "ap_silver_pass_usf_ioa_epic")
        XCTAssertEqual(EpicAvailability.segment(for: .premier, volcanoBay: true), "ap_platinum_pass_usf_ioa_epic_vb")
        XCTAssertEqual(EpicAvailability.segment(for: .seasonal), "ap_bronze_pass_usf_ioa_epic")
        XCTAssertNil(EpicAvailability.segment(for: .none))
    }

    func testParsesParkyResponseForEpicUniverseOnly() {
        let json = """
        {"days":[{"date":"2027-01-16","parks":[
          {"park_key":"epic-universe","segments":[
            {"segment":"ap_silver_pass_usf_ioa_epic","available":true,"fully_booked":null,"blocked":false},
            {"segment":"ap_bronze_pass_usf_ioa_epic","available":false,"fully_booked":false,"blocked":true},
            {"segment":"ap_gold_pass_usf_ioa_epic","available":false,"fully_booked":true,"blocked":false}]},
          {"park_key":"islands-of-adventure","segments":[{"segment":"ap_silver_pass_usf_ioa","available":true,"blocked":false}]}]}],
         "attribution":{"text":"Live data from parkypass.com","url":"https://parkypass.com/parks","required":true}}
        """
        let table = EpicAvailability.parse(Data(json.utf8))
        XCTAssertEqual(table["2027-01-16"]?["ap_silver_pass_usf_ioa_epic"], .open)
        XCTAssertEqual(table["2027-01-16"]?["ap_bronze_pass_usf_ioa_epic"], .blocked)
        XCTAssertEqual(table["2027-01-16"]?["ap_gold_pass_usf_ioa_epic"], .full)
        XCTAssertNil(table["2027-01-16"]?["ap_silver_pass_usf_ioa"], "other parks are ignored")
        XCTAssertTrue(EpicAvailability.parse(Data("nope".utf8)).isEmpty)
    }

    func testGroupStatusNeedsEveryoneOpen() {
        let table: [String: [String: EpicAvailability.Status]] = ["2027-03-06": ["p": .open, "s": .full, "g": .open]]
        XCTAssertEqual(EpicAvailability.combined(day: "2027-03-06", segments: ["p", "g"], table: table), .open)
        XCTAssertEqual(EpicAvailability.combined(day: "2027-03-06", segments: ["p", "s"], table: table), .full)
        XCTAssertEqual(EpicAvailability.combined(day: "2027-05-01", segments: ["p"], table: table), .unknown,
                       "beyond the calendar")
    }

    func testRequestWindowsStayWithin31Days() {
        let w = EpicAvailability.windows(for: ["2027-01-10", "2027-01-05", "2027-02-04", "2027-02-06", "2027-01-05"])
        XCTAssertEqual(w.map(\.start), ["2027-01-05", "2027-02-06"])
        XCTAssertEqual(w.first?.count, 31, "Jan 5 through Feb 4")
        XCTAssertEqual(w.last?.count, 1)
    }

    func testAlertsOnlyWhenADayOpens() {
        XCTAssertTrue(EpicAvailability.shouldAlert(previous: .full, now: .open))
        XCTAssertTrue(EpicAvailability.shouldAlert(previous: nil, now: .open))
        XCTAssertFalse(EpicAvailability.shouldAlert(previous: .open, now: .open))
        XCTAssertFalse(EpicAvailability.shouldAlert(previous: .open, now: .full))
    }

    func testEpicWatchesGoToTheServerUntilTheDayEnds() {
        let wish = EpicWatchSnapshot(wishId: UUID(), day: "2027-03-06", segments: ["ap_silver_pass_usf_ioa_epic"],
                                     names: ["Matt", "Heather"])
        let before = EpicDay.date("2027-03-01")!
        let watches = InstantAlertsPayload.watches(ll: [], alerts: [], reopen: [], epic: [wish],
                                                   accessPass: { _ in nil }, now: before)
        XCTAssertEqual(watches.count, 1)
        XCTAssertEqual(watches.first?.kind, .epic)
        XCTAssertEqual(watches.first?.id, wish.watchId)
        XCTAssertEqual(watches.first?.day, "2027-03-06")
        XCTAssertEqual(watches.first?.names, "Matt & Heather")
        let after = EpicDay.date("2027-03-07")!
        XCTAssertTrue(InstantAlertsPayload.watches(ll: [], alerts: [], reopen: [], epic: [wish],
                                                   accessPass: { _ in nil }, now: after).isEmpty)
    }
}
