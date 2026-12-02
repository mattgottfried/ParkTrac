import XCTest
import MapKit
@testable import ParkTrac

final class IllustratedMapTests: XCTestCase {
    func testFlatMicroDegreesDecodeToCoordinates() {
        let coords = ParkMapGeometry.coordinates([28_471_000, -81_468_500, 28_472_250, -81_467_000])
        XCTAssertEqual(coords.count, 2)
        XCTAssertEqual(coords[0].latitude, 28.471, accuracy: 1e-9)
        XCTAssertEqual(coords[1].longitude, -81.467, accuracy: 1e-9)
        XCTAssertTrue(ParkMapGeometry.coordinates([1]).isEmpty, "an odd stray value is ignored")
    }

    func testDecodesTheGeneratorFormat() throws {
        let json = """
        {"v":1,"attribution":"© OpenStreetMap contributors","parks":[{"name":"Test Park","resort":"Universal Orlando",
         "boundary":[[1,2,3,4,5,6,1,2]],
         "features":[{"k":"path","w":4,"g":[[1,2,3,4]]},{"k":"land","n":"Toon Lagoon","g":[[1,2,3,4,5,6,1,2]]},{"k":"mystery","g":[[1,2,3,4]]}],
         "labels":[{"t":"Toon Lagoon","lat":3,"lon":4,"kind":"land"}]}]}
        """
        let file = try XCTUnwrap(IllustratedMapStore.decode(Data(json.utf8)))
        XCTAssertEqual(file.parks.first?.features.count, 3)
        let overlay = IllustratedParkOverlay(park: file.parks[0])
        XCTAssertEqual(overlay.shapes.map(\.kind), [.path, .land], "unknown kinds are skipped, not fatal")
        XCTAssertEqual(overlay.shapes.first?.widthMeters, 4)
        XCTAssertEqual(overlay.labels.first?.text, "Toon Lagoon")
    }

    func testBundledMapCoversUniversalOrlando() {
        let store = IllustratedMapStore.shared
        XCTAssertTrue(store.hasMap(for: .universal))
        XCTAssertFalse(store.overlays.isEmpty)
        XCTAssertTrue(store.overlays.allSatisfy { !$0.boundary.isEmpty && !$0.boundingMapRect.isNull })
    }

    func testLandColorsAreStableAndCurated() {
        XCTAssertEqual(IllustratedMapStyle.stableHash("Seuss Landing"), IllustratedMapStyle.stableHash("Seuss Landing"))
        XCTAssertEqual(IllustratedMapStyle.landColor("Seuss Landing"),
                       IllustratedMapStyle.curatedLands.first { $0.0 == "seuss" }!.1)
        // Uncurated names still get a color, and the same one every time
        XCTAssertEqual(IllustratedMapStyle.landColor("Somewhere New"), IllustratedMapStyle.landColor("Somewhere New"))
    }

    func testZoomRules() {
        XCTAssertTrue(ParkMapZoomRules.showsLandLabels(metersPerPoint: 2))
        XCTAssertFalse(ParkMapZoomRules.showsLandLabels(metersPerPoint: 20), "hidden zoomed out to the whole area")
        XCTAssertFalse(ParkMapZoomRules.showsTrack(metersPerPoint: 5))
        XCTAssertEqual(ParkMapZoomRules.pathWidthPoints(widthMeters: 4, metersPerPoint: 0.5), 8)
        XCTAssertEqual(ParkMapZoomRules.pathWidthPoints(widthMeters: 4, metersPerPoint: 10), 1.2, "never thinner than a hairline")
    }

    func testMapStyleChoice() {
        XCTAssertEqual(MapStyleChoice.current(satellite: true, illustrated: true), .satellite)
        XCTAssertEqual(MapStyleChoice.current(satellite: false, illustrated: true), .illustrated)
        XCTAssertEqual(MapStyleChoice.current(satellite: false, illustrated: false), .standard)
    }
}
