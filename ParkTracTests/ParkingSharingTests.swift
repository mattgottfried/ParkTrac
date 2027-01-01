import XCTest
import CoreLocation
@testable import ParkTrac

/// "Help Map This Lot" sends nothing until someone has said yes, and averages work as well as
/// single saves did for guessing a row.
@MainActor
final class ParkingSharingTests: XCTestCase {

    private var defaults: UserDefaults!
    private let sample = ParkingSample(lot: "Magic Kingdom", section: "Simba", row: "118", latitude: 28.405, longitude: -81.579,
                                       savedAt: Date(timeIntervalSince1970: 1_800_000_000))

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: "ParkingSharingTests")
        defaults = UserDefaults(suiteName: "ParkingSharingTests")
    }

    private func send(_ sent: @escaping (URLRequest) -> Void = { _ in }) async -> Bool {
        await ParkingSharing.share(sample, resort: .disney, defaults: defaults, send: { sent($0) })
    }

    func testOffUntilTurnedOn() async {
        XCTAssertFalse(ParkingSharing.isOn(defaults))
        let sent = await send { _ in XCTFail("nobody said yes") }
        XCTAssertFalse(sent)
    }

    /// It used to be on unless turned off, and someone may have switched it off and on again. Neither
    /// is a yes to what's explained now.
    func testEarlierVersionsSettingIsNotAYes() {
        for old in [true, false] {
            defaults.set(old, forKey: ParkingSharing.oldKey)
            XCTAssertFalse(ParkingSharing.isOn(defaults))
            ParkingSharing.forgetOldDefault(defaults)
            XCTAssertNil(defaults.object(forKey: ParkingSharing.oldKey))
            XCTAssertFalse(ParkingSharing.isOn(defaults))
        }
    }

    func testAYesToAnotherExplanationDoesntCount() {
        defaults.set(ParkingSharing.consentVersion + 1, forKey: ParkingSharing.consentKey)
        XCTAssertFalse(ParkingSharing.isOn(defaults))
    }

    func testSendsOnlyTheSpotAndTheConsent() async throws {
        ParkingSharing.setOn(true, defaults)
        var requests: [URLRequest] = []
        let sent = await send { requests.append($0) }
        XCTAssertTrue(sent)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["resort", "lot", "section", "row", "latitude", "longitude", "consent"])
        XCTAssertEqual(json["consent"] as? Int, 1)
    }

    /// Saved with sharing on, then turned off before the upload got to run.
    func testTurningItOffStopsAnUploadThatHasntStarted() async {
        ParkingSharing.setOn(true, defaults)
        let upload = Task { await send { _ in XCTFail("it was turned off") } }
        ParkingSharing.setOn(false, defaults)   // still on the main actor, so before the upload
        let sent = await upload.value
        XCTAssertFalse(sent)
    }

    func testAFailedUploadIsNotCounted() async {
        ParkingSharing.setOn(true, defaults)
        let sent = await ParkingSharing.share(sample, resort: .disney, defaults: defaults, send: { _ in throw URLError(.timedOut) })
        XCTAssertFalse(sent)
    }

    func testTheExplanationSaysWhatHappens() {
        for fact in ["GPS location", "90 days", "average", "three", "turn this off"] {
            XCTAssertTrue(ParkingSharing.explanation.contains(fact), fact)
        }
    }

    // MARK: Averages from the server

    private let base = CLLocationCoordinate2D(latitude: 28.4050, longitude: -81.5790)
    private func at(east: Double, north: Double = 0) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: base.latitude + north / 110_540,
                               longitude: base.longitude + east / (cos(base.latitude * .pi / 180) * 111_320))
    }
    private func position(_ row: String, east: Double, north: Double = 0) -> ParkingSample {
        let c = at(east: east, north: north)
        // Rounded like the server does
        return ParkingSample(lot: "Magic Kingdom", section: "Simba", row: row, latitude: (c.latitude * 1e5).rounded() / 1e5,
                             longitude: (c.longitude * 1e5).rounded() / 1e5, savedAt: .distantPast)
    }
    private let rows = (110...126).map(String.init)

    /// Rows 15 m apart. One position per row, and only for the few rows with three saves.
    func testAFewAveragedRowsStillGiveEveryRow() {
        let shared = [position("112", east: 30, north: 4), position("119", east: 135, north: -6), position("124", east: 210, north: 2)]
        for (index, row) in rows.enumerated() {
            XCTAssertEqual(ParkingGuess.learnedRow(at: at(east: Double(index) * 15), rows: rows, samples: shared), row)
        }
    }

    func testOneAveragedRowIsOnlyUsedNextToIt() {
        let shared = [position("118", east: 120)]
        XCTAssertEqual(ParkingGuess.learnedRow(at: at(east: 121), rows: rows, samples: shared), "118")
        XCTAssertNil(ParkingGuess.learnedRow(at: at(east: 20), rows: rows, samples: shared))
    }
}
