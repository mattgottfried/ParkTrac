import XCTest
import CoreLocation
@testable import ParkTrac

/// Launch screen suggests the resort you're at, else the one you used last.
final class LaunchResortTests: XCTestCase {
    func testSuggestsResortYoureAt() {
        let epcotGate = CLLocationCoordinate2D(latitude: 28.3747, longitude: -81.5494)
        XCTAssertEqual(LaunchResort.suggested(last: .universal, location: epcotGate), .disney)
    }

    /// SeaWorld and Universal are within 10 km of each other — the nearer one wins.
    func testTellsSeaWorldFromUniversal() {
        let seaWorldGate = CLLocationCoordinate2D(latitude: 28.4115, longitude: -81.4632)
        XCTAssertEqual(LaunchResort.suggested(last: .disney, location: seaWorldGate), .seaworld)
        let cityWalk = CLLocationCoordinate2D(latitude: 28.4730, longitude: -81.4655)
        XCTAssertEqual(LaunchResort.suggested(last: .seaworld, location: cityWalk), .universal)
    }

    /// Epic Universe is a little nearer to SeaWorld than to the rest of Universal
    func testEpicUniverseIsUniversal() {
        let epic = CLLocationCoordinate2D(latitude: 28.4435, longitude: -81.4477)
        XCTAssertEqual(LaunchResort.suggested(last: .seaworld, location: epic), .universal)
    }

    func testFallsBackToLastUsed() {
        let home = CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)  // far from every resort
        XCTAssertEqual(LaunchResort.suggested(last: .seaworld, location: home), .seaworld)
        XCTAssertEqual(LaunchResort.suggested(last: .universal, location: nil), .universal)
    }
}
