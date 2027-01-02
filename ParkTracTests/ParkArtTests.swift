import MapKit
import XCTest
@testable import ParkTrac

final class ParkArtTests: XCTestCase {
    private func art(_ file: String) throws -> ParkArt { try XCTUnwrap(ParkArt.load(file), "\(file) can't be read") }

    func testEveryDrawnParkCanBeRead() throws {
        for file in ParkArt.files {
            let art = try art(file)
            XCTAssertGreaterThan(art.layers.reduce(0) { $0 + $1.shapes.count }, 2500, file)
            XCTAssertGreaterThan(art.names.count, 1, file)
            XCTAssertFalse(art.landmarks.isEmpty, file)
            XCTAssertEqual(art.isBackdrop, file.hasSuffix("-back"), file)
            // What's around the parks only shows from far away
            if art.isBackdrop { XCTAssertTrue(art.restrooms.isEmpty, file) } else { XCTAssertGreaterThan(art.restrooms.count, 4, file) }
            for spot in art.landmarks { XCTAssertNotNil(UIImage(named: "Landmarks/" + spot.name), spot.name) }
        }
        XCTAssertNil(ParkArt(data: Data([1, 2, 3, 4, 5, 6])))
    }

    /// Each resort has its parks and one drawing of what's around them, which reaches past them all
    func testEveryResortIsDrawn() throws {
        let arts = try ParkArt.files.map(art)
        XCTAssertEqual(Set(arts.map(\.key)).count, arts.count)
        for resort in ParkGroup.allCases {
            let own = arts.filter { $0.resort == resort }, around = own.filter(\.isBackdrop)
            XCTAssertEqual(around.count, 1, resort.rawValue)
            for park in own where !park.isBackdrop { XCTAssertTrue(around[0].mapRect.contains(park.mapRect), park.name) }
        }
    }

    /// Names are the parks' own, without ™ or ®
    func testOfficialLandNames() throws {
        XCTAssertTrue(try art("mk").names.contains { $0.name == "Main Street, U.S.A." })
        XCTAssertTrue(try art("dhs").names.contains { $0.name.replacingOccurrences(of: "\n", with: " ") == "Star Wars: Galaxy's Edge" })
        for file in ParkArt.files { for name in try art(file).names { XCTAssertFalse(name.name.contains("™") || name.name.contains("®"), name.name) } }
    }

    /// The map uses a label again for another land; the old name's width broke the new one mid-word
    @MainActor
    func testANameIsAsWideAsItNeedsToBe() throws {
        let art = try art("mk")
        func label(_ name: String) throws -> ParkLabelAnnotation {
            ParkLabelAnnotation(.name, try XCTUnwrap(art.names.first { $0.name == name }), in: art)
        }
        let used = ParkLabelView(annotation: try label("Fantasyland"), reuseIdentifier: nil)
        used.annotation = try label("Main Street, U.S.A.")
        XCTAssertEqual(used.nameSize, ParkLabelView(annotation: try label("Main Street, U.S.A."), reuseIdentifier: nil).nameSize)
        XCTAssertLessThan(used.nameSize.height, 30, "on one line")
    }

    /// The drawing has to sit on the real place, or the ride pins would be off
    func testLandmarksAreWhereTheyReallyAre() throws {
        let real: [(String, String, CLLocationCoordinate2D)] = [
            ("epcot", "sphere", .init(latitude: 28.3753, longitude: -81.5494)),
            ("mk", "castle", .init(latitude: 28.4195, longitude: -81.5812)),
            ("universal", "hogwarts", .init(latitude: 28.4720, longitude: -81.4736)),
        ]
        for (file, name, place) in real {
            let art = try art(file), spot = try XCTUnwrap(art.landmarks.first { $0.name == name })
            XCTAssertLessThan(art.mapPoint(spot.x, spot.y).distance(to: MKMapPoint(place)), 40, name)
        }
    }

    /// Writes the pictures to a folder when PARK_ART_OUT is set, and times each map tile
    func testDrawsAtEveryZoom() throws {
        let out = ProcessInfo.processInfo.environment["PARK_ART_OUT"]
        for file in ParkArt.files {
            let art = try art(file)
            for (zoom, side) in [("whole", 1080.0), ("park", 400), ("land", 110), ("close", 30)] {
                for isNight in [false, true] {
                    let pixels = 768
                    let context = try XCTUnwrap(CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    let scale = Double(pixels) / side
                    context.translateBy(x: 0, y: CGFloat(pixels))
                    context.scaleBy(x: scale, y: -scale)
                    context.translateBy(x: side / 2, y: side / 2)
                    let start = Date()
                    art.draw(CGRect(x: -side / 2, y: -side / 2, width: side, height: side), isNight: isNight, in: context)
                    print("DRAW \(file) \(zoom) \(isNight ? "night" : "day") \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                    let image = try XCTUnwrap(context.makeImage())
                    if let out { try UIImage(cgImage: image).pngData()?.write(to: URL(fileURLWithPath: "\(out)/\(file)-\(zoom)-\(isNight ? "night" : "day").png")) }
                }
            }
        }
    }
}

final class ParkNameLayoutTests: XCTestCase {
    private typealias Layout = ParkNameLayout
    private let land = Layout.Name(id: "a", center: CGPoint(x: 200, y: 300), size: CGSize(width: 90, height: 18))

    func testStaysPutWhenNothingIsInTheWay() {
        XCTAssertEqual(Layout.places([land], around: [], width: 440, previous: [:])["a"], .init(offset: .zero, isShown: true))
    }

    func testSlidesOffAPin() throws {
        let pin = CGRect(x: 180, y: 290, width: 40, height: 28)
        let place = try XCTUnwrap(Layout.places([land], around: [.init(rect: pin, weight: 1)], width: 440, previous: [:])["a"])
        XCTAssertTrue(place.isShown)
        XCTAssertNotEqual(place.offset, .zero)
        let box = CGRect(x: 155 + place.offset.x, y: 291 + place.offset.y, width: 90, height: 18)
        XCTAssertLessThan(box.intersection(pin).isNull ? 0 : box.intersection(pin).height, 4)
    }

    func testHidesWhenThereIsNoRoom() {
        let wall = Layout.Obstacle(rect: CGRect(x: 0, y: 0, width: 440, height: 900), weight: 1)
        XCTAssertEqual(Layout.places([land], around: [wall], width: 440, previous: [:])["a"]?.isShown, false)
    }

    func testGoesBackOnceItsSpotIsClear() {
        XCTAssertEqual(Layout.places([land], around: [], width: 440, previous: ["a": CGPoint(x: 0, y: 34)])["a"]?.offset, .zero)
    }

    func testTwoNamesDontShareASpot() throws {
        let other = Layout.Name(id: "b", center: CGPoint(x: 205, y: 302), size: land.size)
        let places = Layout.places([land, other], around: [], width: 440, previous: [:])
        let b = try XCTUnwrap(places["b"])
        XCTAssertTrue(!b.isShown || abs(302 + b.offset.y - 300) > 12 || abs(5 + b.offset.x) > 70)
    }

    /// Its land is off the screen, so neither half of the name belongs on it
    func testNeverShowsHalfAName() {
        let off = Layout.Name(id: "o", center: CGPoint(x: 482, y: 300), size: CGSize(width: 120, height: 18))
        XCTAssertEqual(Layout.places([off], around: [], width: 440, previous: [:])["o"]?.isShown, false)
    }

    func testMovesInFromTheSideOfTheScreen() throws {
        let edge = Layout.Name(id: "e", center: CGPoint(x: 430, y: 300), size: land.size)
        let place = try XCTUnwrap(Layout.places([edge], around: [], width: 440, previous: [:])["e"])
        XCTAssertLessThanOrEqual(430 + place.offset.x + 45, 440)
    }
}
