import XCTest
@testable import ParkTrac

final class LaunchSpeedTests: XCTestCase {
    func testParkListCacheRoundTrip() {
        let defaults = UserDefaults(suiteName: "LaunchSpeedTests")!
        defaults.removePersistentDomain(forName: "LaunchSpeedTests")
        XCTAssertNil(ParkListCache.load(for: .disney, defaults: defaults))

        let parks = [
            ParkEntity(id: "mk", name: "Magic Kingdom", entityType: "PARK",
                       location: LocationData(latitude: 28.41, longitude: -81.58)),
            ParkEntity(id: "ep", name: "EPCOT", entityType: "PARK", location: nil),
        ]
        ParkListCache.save(parks, for: .disney, defaults: defaults)
        XCTAssertEqual(ParkListCache.load(for: .disney, defaults: defaults), parks)
        XCTAssertNil(ParkListCache.load(for: .universal, defaults: defaults))
    }

    func testEmptyParkListIsNotCached() {
        let defaults = UserDefaults(suiteName: "LaunchSpeedTests2")!
        defaults.removePersistentDomain(forName: "LaunchSpeedTests2")
        ParkListCache.save([], for: .disney, defaults: defaults)
        XCTAssertNil(ParkListCache.load(for: .disney, defaults: defaults))
    }

    func testSeedSignatureIsStable() {
        let a = BucketListService.seedSignature()
        XCTAssertEqual(a, BucketListService.seedSignature())
        XCTAssertFalse(a.isEmpty)
    }
}
