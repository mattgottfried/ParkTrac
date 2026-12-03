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
}
