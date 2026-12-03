import XCTest
@testable import ParkTrac

final class PassHoldersTests: XCTestCase {
    private let heather = PassHolders.guestKey("Heather")

    func testOldRecordsCountAsYours() {
        XCTAssertEqual(PassHolders.key(""), PassHolders.me)
        XCTAssertEqual(PassHolders.decode(""), [PassHolders.me])
        XCTAssertEqual(PassHolders.store(PassHolders.me), "", "stored as before for you")
        XCTAssertEqual(PassHolders.store(heather), "guest:Heather")
    }

    func testEncodeDecodeRoundTrip() {
        let keys = [PassHolders.me, heather]
        XCTAssertEqual(PassHolders.decode(PassHolders.encode(keys)), keys)
        XCTAssertEqual(PassHolders.encode([PassHolders.me]), "")
    }

    func testTicketCountsForEveryoneParkingForOne() {
        let visit = VisitSaving(resort: "Universal Orlando", gateValue: 150, parkingValue: 35, parkingType: "Standard",
                                holderKeys: [PassHolders.me, heather], parkingHolder: PassHolders.me)
        XCTAssertTrue(PassHolders.gateCounts(visit, for: PassHolders.me))
        XCTAssertTrue(PassHolders.gateCounts(visit, for: heather))
        XCTAssertTrue(PassHolders.parkingCounts(visit, for: PassHolders.me))
        XCTAssertFalse(PassHolders.parkingCounts(visit, for: heather), "one car, one person")
        XCTAssertEqual(visit.totalValue, 150 * 2 + 35)
    }

    func testOnlyHeatherWent() {
        let visit = VisitSaving(resort: "Universal Orlando", gateValue: 150, holderKeys: [heather])
        XCTAssertFalse(PassHolders.gateCounts(visit, for: PassHolders.me))
        XCTAssertTrue(PassHolders.gateCounts(visit, for: heather))
        XCTAssertFalse(PassHolders.parkingCounts(visit, for: PassHolders.me), "no parking logged")
    }
}
