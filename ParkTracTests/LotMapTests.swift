import CoreLocation
import MapKit
import SwiftUI
import XCTest
@testable import ParkTrac

/// The drawn lots: every section on them, every row on its line.
final class LotMapTests: XCTestCase {
    private let lots = ["Magic Kingdom", "EPCOT", "Hollywood Studios", "Animal Kingdom", "Epic Universe"]

    func testEveryLotIsDrawn() throws {
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name), name)
            XCTAssertGreaterThanOrEqual(map.sections.count, 4, name)
            for section in map.sections {
                XCTAssertTrue(section.outline.contains(section.middle), "\(name) \(section.name): its name is on it")
                XCTAssertFalse(section.lines.isEmpty, "\(name) \(section.name)")
                XCTAssertFalse(section.rows.isEmpty, "\(name) \(section.name)")
                XCTAssertEqual(map.section(at: map.coordinate(section.middle))?.name, section.name)
            }
        }
        XCTAssertNil(LotMap.named("SeaWorld Orlando"))
        XCTAssertNil(LotMap.named("CityWalk Garages"))
    }

    /// The main map draws only the lots of the resort you're looking at, each one whole
    func testLotsOnTheMainMap() throws {
        XCTAssertEqual(LotMap.drawn(at: .disney).map(\.lot.name), ["Animal Kingdom", "EPCOT", "Hollywood Studios", "Magic Kingdom"])
        XCTAssertEqual(LotMap.drawn(at: .universal).map(\.lot.name), ["Epic Universe"])
        XCTAssertTrue(LotMap.drawn(at: .seaworld).isEmpty)
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name)), overlay = LotOverlay(map)
            for section in map.sections {
                for corner in section.layout.outline {
                    XCTAssertTrue(overlay.boundingMapRect.contains(MKMapPoint(corner)), "\(name) \(section.name)")
                }
            }
            let labels = map.sections.map { ParkLabelAnnotation($0, in: map) }
            XCTAssertEqual(Set(labels.map(\.id)).count, map.sections.count, name)
            for (label, section) in zip(labels, map.sections) {
                XCTAssertEqual(map.section(at: label.coordinate)?.name, section.name)
                XCTAssertEqual(label.rows, section.range)
            }
        }
    }

    /// Pushed onto the next section, a name would be that one's. Checked against the map's own way
    /// of turning: what's right of the middle on a map turned to the east is south of it.
    func testANameStaysOnItsSection() throws {
        let map = try XCTUnwrap(LotMap.named("EPCOT")), moana = try XCTUnwrap(map.section("Moana")), dory = try XCTUnwrap(map.section("Dory"))
        let toDory = CGPoint(x: dory.middle.x - moana.middle.x, y: dory.middle.y - moana.middle.y)
        XCTAssertTrue(LotNames.isOnItsSection(moana, movedBy: .zero, perMeter: 1, heading: 0))
        XCTAssertTrue(LotNames.isOnItsSection(moana, movedBy: CGPoint(x: 5, y: 0), perMeter: 1, heading: 0))
        XCTAssertFalse(LotNames.isOnItsSection(moana, movedBy: toDory, perMeter: 1, heading: 0))
        XCTAssertTrue(LotNames.isOnItsSection(moana, movedBy: toDory, perMeter: 20, heading: 0), "close up, that's only a few meters")
        // North is left on a map turned to the east
        let north = hypot(toDory.x, toDory.y)
        XCTAssertFalse(LotNames.isOnItsSection(moana, movedBy: CGPoint(x: -north, y: 0), perMeter: 1, heading: 90))
        let onGround = CGPoint(x: 1, y: 0).applying(CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(onGround.y, 1, accuracy: 0.001, "right is south")
    }

    /// Something on a name's spot moves it to a clear place it's allowed, and one that can't show
    /// takes no room from its neighbor
    func testSectionNamesMakeRoom() {
        let size = CGSize(width: 50, height: 16), pin = ParkNameLayout.Obstacle(rect: CGRect(x: 180, y: 190, width: 40, height: 20), weight: 1.4)
        func name(_ id: String, _ x: CGFloat, _ allows: @escaping (CGPoint) -> Bool) -> ParkNameLayout.Name {
            .init(id: id, center: CGPoint(x: x, y: 200), size: size, allows: allows)
        }
        let down = ParkNameLayout.places([name("a", 200) { $0.y >= 0 && abs($0.x) < 5 }], around: [pin], width: 440, previous: ["a": CGPoint(x: 0, y: -30)])["a"]
        XCTAssertEqual(down?.isShown, true)
        XCTAssertGreaterThan(down?.offset.y ?? 0, 0, "only below is its own")
        let both = ParkNameLayout.places([name("a", 200) { $0 == .zero }, name("b", 250) { _ in true }], around: [pin], width: 440, previous: [:])
        XCTAssertEqual(both["a"]?.isShown, false)
        XCTAssertEqual(both["b"], .init(offset: .zero, isShown: true))
    }

    /// The renderer really paints: each section's middle has its own color, by day and by night
    func testTheMapRendererPaintsEverySection() throws {
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name)), overlay = LotOverlay(map)
            for isNight in [false, true] {
                // From far enough away that there are no row lines in the middle
                let across = Int(overlay.box.width * 0.15)
                let renderer = LotRenderer(overlay, isNight: isNight), all = renderer.rect(for: overlay.boundingMapRect)
                let zoom = CGFloat(across) / all.width, high = Int((all.height * zoom).rounded(.up))
                let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
                let context = try XCTUnwrap(CGContext(data: nil, width: across, height: high, bitsPerComponent: 8, bytesPerRow: across * 4, space: space,
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.scaleBy(x: zoom, y: zoom)
                context.translateBy(x: -all.minX, y: -all.minY)
                renderer.draw(overlay.boundingMapRect, zoomScale: zoom, in: context)
                let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                for section in map.sections {
                    let at = renderer.point(for: MKMapPoint(map.coordinate(section.middle)))
                    let x = Int((at.x - all.minX) * zoom), y = high - 1 - Int((at.y - all.minY) * zoom), first = y * across * 4 + x * 4
                    let wanted = LotMap.Ink.section(section.tint, isNight), alpha = Double(bytes[first + 3]) / 255
                    XCTAssertGreaterThan(alpha, 0.8, "\(name) \(section.name)")
                    for (index, shift) in [16, 8, 0].enumerated() {
                        let found = Double(bytes[first + index]) / max(alpha, 0.01), color = Double((wanted >> UInt32(shift)) & 255)
                        XCTAssertEqual(found, color, accuracy: 12, "\(name) \(section.name) night \(isNight)")
                    }
                }
            }
        }
    }

    /// A row's line on the ground reads back as that row, or the one beside it where a section
    /// has more rows than lines
    func testRowsAndLinesAgree() throws {
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name))
            for section in map.sections {
                let step = max(1, Int((Double(section.rows.count) / Double(section.lines.count)).rounded(.up)))
                for (index, row) in section.rows.enumerated() {
                    let line = try XCTUnwrap(map.line(of: row, in: section, samples: []), "\(name) \(section.name) \(row)")
                    let (a, b) = section.lines[line]
                    let middle = map.coordinate(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
                    let back = try XCTUnwrap(map.row(at: middle, in: section, samples: []).flatMap(section.rows.firstIndex(of:)))
                    XCTAssertLessThanOrEqual(abs(back - index), step, "\(name) \(section.name) \(row)")
                }
            }
        }
    }

    /// Spots you've saved decide which end counts first, on the drawing as in the guess
    func testSavedSpotsTurnTheNumbersAround() throws {
        let map = try XCTUnwrap(LotMap.named("EPCOT"))
        let section = try XCTUnwrap(map.section("Moana")), last = section.lines.count - 1
        let plain = try XCTUnwrap(map.line(of: section.rows[0], in: section, samples: []))
        XCTAssertTrue(plain == 0 || plain == last)
        let (a, b) = section.lines[plain == 0 ? last : 0]
        let c = map.coordinate(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
        let sample = ParkingSample(lot: "EPCOT", section: "Moana", row: section.rows[0], latitude: c.latitude, longitude: c.longitude, savedAt: .now)
        XCTAssertEqual(map.line(of: section.rows[0], in: section, samples: [sample]), plain == 0 ? last : 0)
    }

    func testFramesHoldEverything() throws {
        let size = CGSize(width: 408, height: 250)
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name))
            let whole = map.wholeFrame(CGSize(width: 440, height: 402), bottom: 44)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 440, height: 402).contains(whole.place(map.gate)), name)
            for section in map.sections {
                for (frame, size) in [(whole, CGSize(width: 440, height: 402)), (map.frame(section, size), size)] {
                    for corner in [CGPoint(x: section.box.minX, y: section.box.minY), CGPoint(x: section.box.maxX, y: section.box.maxY)] {
                        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame.place(corner)), "\(name) \(section.name)")
                        let back = frame.meters(frame.place(corner))
                        XCTAssertEqual(back.x, corner.x, accuracy: 0.01)
                        XCTAssertEqual(back.y, corner.y, accuracy: 0.01)
                    }
                }
            }
        }
    }

    func testTheCarIsOnItsRow() throws {
        let map = try XCTUnwrap(LotMap.named("EPCOT")), section = try XCTUnwrap(map.section("Moana"))
        let spot = ParkingDetails(lot: "EPCOT", section: "Moana", level: nil, row: section.rows[4])
        let line = section.lines[try XCTUnwrap(map.line(of: spot.row, in: section, samples: []))]
        func isOnLine(_ p: CGPoint) -> Bool {
            hypot(p.x - line.a.x, p.y - line.a.y) + hypot(p.x - line.b.x, p.y - line.b.y) - hypot(line.a.x - line.b.x, line.a.y - line.b.y) < 0.5
        }
        XCTAssertTrue(isOnLine(try XCTUnwrap(map.car(spot, at: nil, samples: []))))
        // A fix a row away still draws the car on the row you picked
        let near = map.coordinate(CGPoint(x: line.a.x + 6, y: line.a.y + 6))
        XCTAssertTrue(isOnLine(try XCTUnwrap(map.car(spot, at: near, samples: []))))
        // A fix from inside the park doesn't move it
        XCTAssertEqual(map.car(spot, at: CLLocationCoordinate2D(latitude: 28.3700, longitude: -81.5494), samples: []), map.car(spot, at: nil, samples: []))
        XCTAssertNil(map.car(ParkingDetails(lot: "Animal Kingdom", section: "Giraffe", level: nil, row: nil), at: nil, samples: []))
        XCTAssertNil(map.car(ParkingDetails(lot: "EPCOT", section: nil, level: nil, row: nil), at: nil, samples: []), "no section, no GPS")
    }

    func testNeighborsHaveTheirOwnColor() throws {
        for name in lots {
            let sections = try XCTUnwrap(LotMap.named(name)).sections
            for (i, a) in sections.enumerated() {
                for b in sections[(i + 1)...] where a.box.insetBy(dx: -25, dy: -25).intersects(b.box) && a.tint == b.tint {
                    XCTFail("\(name): \(a.name) and \(b.name) look the same")
                }
            }
        }
    }

    /// Writes every lot and section to a folder when PARK_ART_OUT is set
    @MainActor
    func testDrawsEveryLot() async throws {
        let out = ProcessInfo.processInfo.environment["PARK_ART_OUT"], arts = await ParkArt.all.value
        for name in lots {
            let map = try XCTUnwrap(LotMap.named(name))
            for isNight in [false, true] {
                func picture(_ file: String, _ frame: LotMap.Frame, _ section: LotMap.Section, _ row: Int, isClose: Bool) throws {
                    let start = Date(), ground = map.ground(frame, isNight: isNight, arts: arts, scale: 2)
                    let took = Date().timeIntervalSince(start)
                    let spot = ParkingDetails(lot: name, section: section.name, level: nil, row: section.rows[row])
                    let car = map.car(spot, at: nil, samples: []).map(frame.place)
                    let image = UIGraphicsImageRenderer(size: frame.size).image { context in
                        ground.draw(at: .zero)
                        map.drawMarks(frame, mine: section, line: map.line(of: spot.row, in: section, samples: []), pin: car, isClose: isClose, isNight: isNight, in: context.cgContext)
                        if let car, let pin = ImageRenderer(content: CarPin()).uiImage { pin.draw(at: CGPoint(x: car.x - pin.size.width / 2, y: car.y - pin.size.height)) }
                    }
                    XCTAssertEqual(image.size, frame.size)
                    print("LOT \(file) \(Int(took * 1000)) ms")
                    guard let out else { return }
                    let file = "lot-\(name)-\(file)-\(isNight ? "night" : "day")".replacingOccurrences(of: " ", with: "_")
                    try image.pngData()?.write(to: URL(fileURLWithPath: "\(out)/\(file).png"))
                }
                try picture("whole", map.wholeFrame(CGSize(width: 440, height: 402), bottom: 44), map.sections[map.sections.count / 2], 3, isClose: false)
                for section in out == nil ? Array(map.sections.prefix(1)) : map.sections {
                    try picture("close-\(section.name)", map.frame(section, CGSize(width: 408, height: 250)), section, section.rows.count / 3, isClose: true)
                }
            }
        }
    }
}

/// Garages as floors, from the same list the menus use.
final class GarageTests: XCTestCase {
    private func garages(_ lot: String) throws -> [Garage] { Garage.all(in: try XCTUnwrap(ParkingLots.lot(named: lot))) }

    func testNorthGarageHasOneCharacterPerFloor() throws {
        let north = try XCTUnwrap(garages("CityWalk Garages").first { $0.name == "North Garage" })
        XCTAssertEqual(north.floors.map(\.level), [5, 4, 3, 2, 1], "the top floor is drawn on top")
        XCTAssertEqual(north.floors.map { $0.blocks.map(\.name) }, [["Transformers"], ["Minions"], ["Shrek"], ["E.T."], ["Trolls"]])
    }

    func testSouthGarageFloorsSplitByCharacter() throws {
        let south = try XCTUnwrap(garages("CityWalk Garages").first { $0.name == "South Garage" })
        XCTAssertEqual(south.floors.map(\.level), [6, 5, 4, 3, 2, 1])
        for floor in south.floors {
            XCTAssertEqual(floor.blocks.count, 3)
            for block in floor.blocks { XCTAssertTrue(block.rows.allSatisfy { Garage.level($0) == floor.level }, block.section) }
        }
    }

    func testDisneySpringsHasThreeGaragesOfFive() throws {
        let garages = try garages("Disney Springs")
        XCTAssertEqual(garages.map(\.name), ["Orange Garage", "Lime Garage", "Grapefruit Garage"])
        XCTAssertTrue(garages.allSatisfy { $0.floors.map(\.level) == [5, 4, 3, 2, 1] })
    }

    /// Nothing the menus offer is missing from the picture
    func testEveryNumberIsOnAFloor() throws {
        let lot = try XCTUnwrap(ParkingLots.lot(named: "CityWalk Garages"))
        let drawn = Set(Garage.all(in: lot).flatMap(\.floors).flatMap(\.blocks).flatMap(\.rows))
        XCTAssertEqual(drawn, Set(lot.groups.flatMap(\.sections).flatMap(\.rows)))
    }

    func testLotsWithoutFloors() throws {
        for lot in ["EPCOT", "SeaWorld Orlando", "Typhoon Lagoon"] { XCTAssertTrue(try garages(lot).isEmpty, lot) }
    }

    func testWhichFloorASpotIsOn() throws {
        let citywalk = try garages("CityWalk Garages"), springs = try garages("Disney Springs")
        func spot(_ lot: String, _ section: String, _ level: Int?, _ row: String?) -> ParkingDetails { ParkingDetails(lot: lot, section: section, level: level, row: row) }
        XCTAssertEqual(citywalk[0].level(of: spot("CityWalk Garages", "Shrek 3", nil, nil)), 3, "the sign says it")
        XCTAssertEqual(citywalk[1].level(of: spot("CityWalk Garages", "Spider-Man", nil, "512")) ?? 5, 5)
        XCTAssertEqual(citywalk[1].level(of: spot("CityWalk Garages", "Spider-Man", 4, nil)), 4)
        XCTAssertNil(citywalk[1].level(of: spot("CityWalk Garages", "Spider-Man", nil, nil)))
        XCTAssertNil(citywalk[0].level(of: spot("CityWalk Garages", "Spider-Man", 4, nil)), "that's the other garage")
        XCTAssertEqual(springs[1].level(of: spot("Disney Springs", "Lime Garage", 2, nil)), 2)
    }

    func testGPSFindsTheGarage() {
        let all = ParkGroup.allCases.flatMap(ParkingLots.lots(for:))
        func at(_ latitude: Double, _ longitude: Double) -> String? { Garage.at(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), in: all)?.name }
        XCTAssertEqual(at(28.4759, -81.4608), "North Garage")
        XCTAssertEqual(at(28.4721, -81.4621), "South Garage")
        XCTAssertEqual(at(28.3688, -81.5210), "Orange Garage")
        XCTAssertEqual(at(28.3698, -81.5154), "Lime Garage")
        XCTAssertEqual(at(28.3685, -81.5145), "Grapefruit Garage")
        XCTAssertNil(at(28.4743, -81.4683), "inside Universal Studios")
    }
}

/// What fills in the spot, and what may be saved with it.
@MainActor
final class SpotEditorTests: XCTestCase {
    private let parking = ParkingService.shared
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "SpotEditorTests")
        defaults.removePersistentDomain(forName: "SpotEditorTests")
        for resort in ParkGroup.allCases { parking.clear(resort: resort) }
    }

    override func tearDown() async throws { for resort in ParkGroup.allCases { parking.clear(resort: resort) } }

    private func editor(_ resort: ParkGroup = .disney) -> SpotEditor { SpotEditor(resort: resort, parking: parking, defaults: defaults) }

    private func fix(_ c: CLLocationCoordinate2D, accuracy: Double = 8) -> CLLocation {
        CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: .now)
    }

    private func moana(_ line: Int = 3) throws -> CLLocationCoordinate2D {
        let map = try XCTUnwrap(LotMap.named("EPCOT")), (a, b) = try XCTUnwrap(map.section("Moana")).lines[line]
        return map.coordinate(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
    }

    /// SeaWorld's lots have no drawing and no saved spots to go by: the nearest park's lot
    func testTheNearestParksLot() {
        for (resort, latitude, longitude, lot) in [(ParkGroup.seaworld, 28.4103, -81.4625, "SeaWorld Orlando"), (.seaworld, 28.4053, -81.4630, "Discovery Cove"),
                                                   (.disney, 28.3525, -81.5740, "Blizzard Beach"), (.disney, 28.3719, -81.5496, "EPCOT")] {
            let editor = editor(resort)
            editor.apply(fix(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)), isInsideAPark: true, samples: [])
            XCTAssertEqual(editor.lotName, lot)
            XCTAssertEqual(editor.sectionName, "")
        }
    }

    func testGPSFillsInLotSectionAndRow() throws {
        let editor = editor()
        editor.apply(fix(try moana()), isInsideAPark: false, samples: [])
        XCTAssertEqual(editor.lotName, "EPCOT")
        XCTAssertEqual(editor.sectionName, "Moana")
        XCTAssertFalse(editor.row.isEmpty)
        XCTAssertEqual(editor.source, .lotMap)
        XCTAssertNotNil(editor.coordinate(isAtCar: false))
        XCTAssertTrue(editor.isWorthSaving())
    }

    func testAPoorFixChangesNothing() throws {
        let editor = editor()
        editor.apply(fix(try moana(), accuracy: 400), isInsideAPark: false, samples: [])
        XCTAssertNil(editor.fix)
        XCTAssertTrue(editor.sectionName.isEmpty)
        XCTAssertFalse(editor.isWorthSaving())
    }

    func testWhatYouPickWins() throws {
        let editor = editor()
        editor.pick(lot: "EPCOT")
        editor.pick(section: "Crush", row: nil)
        editor.apply(fix(try moana()), isInsideAPark: false, samples: [])
        XCTAssertEqual(editor.sectionName, "Crush")
    }

    /// Logged from inside the park: the row you remember is saved, where you stand isn't
    func testTheParkIsNotTheCar() {
        let editor = editor()
        editor.pick(lot: "EPCOT")
        editor.pick(section: "Moana", row: "310")
        editor.apply(fix(CLLocationCoordinate2D(latitude: 28.3700, longitude: -81.5494)), isInsideAPark: true, samples: [])
        XCTAssertNil(editor.coordinate(isAtCar: false))
        XCTAssertNil(editor.coordinate(isAtCar: true))
        editor.save()
        let saved = parking.spot(for: .disney)
        XCTAssertEqual(saved?.section, "Moana")
        XCTAssertNil(saved?.coordinate)
        // Still on the map, in the middle of its row
        XCTAssertNotNil(saved.flatMap(parking.place(of:)))
        XCTAssertNotNil(parking.placedSpot(for: .disney)?.coordinate)
        XCTAssertNil(parking.spot(for: .disney)?.coordinate, "a worked-out place is never stored as GPS")
    }

    func testAnotherSectionsRowsDontCarryOver() {
        let editor = editor()
        editor.pick(lot: "EPCOT")
        editor.pick(section: "Moana", row: "310")
        editor.pick(section: "Crush")
        XCTAssertEqual(editor.row, "")
        editor.pick(lot: "Animal Kingdom")
        XCTAssertEqual(editor.sectionName, "")
    }

    func testTappingAFloor() throws {
        let editor = editor(.universal)
        editor.pick(lot: "CityWalk Garages")
        editor.show(garage: "South Garage")
        let garage = try XCTUnwrap(editor.garage)
        XCTAssertEqual(garage.name, "South Garage")
        let floor = garage.floors[1], block = floor.blocks[0]   // level 5
        editor.pick(floor, block)
        XCTAssertEqual(editor.details.level, 5, "kept until the number says it")
        XCTAssertEqual(editor.rows, block.rows, "only that floor's numbers")
        editor.pick(row: block.rows[2])
        XCTAssertNil(editor.details.level)
        XCTAssertEqual(garage.level(of: editor.details), 5)
        // Another floor: the old floor's number goes
        editor.pick(garage.floors[2], garage.floors[2].blocks[0])
        XCTAssertEqual(editor.row, "")
        XCTAssertEqual(garage.level(of: editor.details), 4)
    }

    func testDisneySpringsKeepsTheLevel() {
        let editor = editor()
        editor.pick(lot: "Disney Springs")
        editor.show(garage: "Lime Garage")
        editor.pick(level: 4)
        XCTAssertEqual(editor.details, ParkingDetails(lot: "Disney Springs", section: "Lime Garage", level: 4, row: nil).normalized)
    }

    /// A lot without a drawing: only you know whether you're at the car
    func testUndrawnLotsAsk() {
        let editor = editor(.seaworld), here = CLLocationCoordinate2D(latitude: 28.4085, longitude: -81.4620)
        if editor.lotName.isEmpty { editor.pick(lot: editor.lots[0].name) }
        editor.pick(section: "General")
        editor.apply(fix(here), isInsideAPark: true, samples: [])
        XCTAssertTrue(editor.asksAboutLocation)
        XCTAssertNil(editor.coordinate(isAtCar: false), "off inside the park")
        editor.usesLocation = true
        XCTAssertNotNil(editor.coordinate(isAtCar: false))
    }

    func testUndoBringsBackTheSpotFromBefore() throws {
        let first = editor()
        first.pick(lot: "EPCOT")
        first.pick(section: "Moana", row: "310")
        XCTAssertNil(first.save())
        let samples = parking.samples.count

        let second = editor()
        XCTAssertEqual(second.sectionName, "Moana", "starts from what's saved")
        XCTAssertFalse(second.isWorthSaving(), "nothing changed")
        second.pick(section: "Crush")
        XCTAssertTrue(second.isWorthSaving())
        let before = second.save()
        XCTAssertEqual(parking.spot(for: .disney)?.section, "Crush")
        parking.undoSave(resort: .disney, before: before)
        XCTAssertEqual(parking.spot(for: .disney)?.section, "Moana")
        XCTAssertEqual(parking.samples.count, samples)
        parking.undoSave(resort: .disney, before: nil)
        XCTAssertNil(parking.spot(for: .disney))
    }

    /// Yesterday's row sign used to come back with today's spot
    func testAnOldPhotoDoesNotComeBack() {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        parking.setPhoto(photo, resort: .disney)   // left from a spot that ran out
        let editor = editor()
        editor.pick(lot: "EPCOT")
        editor.pick(section: "Moana")
        editor.save()
        XCTAssertNil(parking.photo(for: .disney))
        // Changing today's spot keeps today's photo
        parking.setPhoto(photo, resort: .disney)
        editor.pick(section: "Crush")
        editor.save()
        XCTAssertNotNil(parking.photo(for: .disney))
    }

    func testHeadings() {
        func heading(_ lot: String, _ section: String?, _ level: Int?, _ row: String?, note: String = "") -> String {
            var spot = ParkingSpot(latitude: nil, longitude: nil, note: note, resortRaw: ParkGroup.disney.rawValue, savedAt: .now)
            spot.details = ParkingDetails(lot: lot, section: section, level: level, row: row)
            return ParkingSheet.heading(spot)
        }
        XCTAssertEqual(heading("EPCOT", "Moana", nil, "310"), "Moana, row 310")
        XCTAssertEqual(heading("Disney Springs", "Lime Garage", 4, nil), "Lime Garage, level 4")
        XCTAssertEqual(heading("CityWalk Garages", "Shrek 3", nil, "310"), "Shrek 3, 310")
        XCTAssertEqual(heading("EPCOT", nil, nil, nil, note: "By the tram"), "By the tram")
        XCTAssertEqual(heading("EPCOT", nil, nil, nil), "Your car")
    }
}

/// What a pass pays of each kind of parking, and which kinds a resort has.
final class ParkingPriceTests: XCTestCase {
    private func covered(_ choice: ParkingChoice, _ resort: ParkGroup, _ tier: String, of price: Decimal) -> Decimal { choice.covered(price, at: resort, tierRaw: tier) }

    func testUniversalValet() {
        XCTAssertEqual(covered(.valet, .universal, UniversalPassTier.premier.rawValue, of: 76), 76, "free with Platinum")
        XCTAssertEqual(covered(.valet, .universal, UniversalPassTier.preferred.rawValue, of: 76), 38, "half off with Gold")
        XCTAssertEqual(covered(.valet, .universal, UniversalPassTier.power.rawValue, of: 76), 0)
        XCTAssertEqual(covered(.valet, .universal, UniversalPassTier.seasonal.rawValue, of: 76), 0)
    }

    func testUniversalSelfParking() {
        XCTAssertEqual(covered(.standard, .universal, UniversalPassTier.preferred.rawValue, of: 35), 35)
        XCTAssertEqual(covered(.standard, .universal, UniversalPassTier.power.rawValue, of: 35), 17.5, "half off with Silver")
        XCTAssertEqual(covered(.standard, .universal, UniversalPassTier.power.rawValue, of: 35.55), 17.78, "to the cent")
        XCTAssertEqual(covered(.standard, .universal, UniversalPassTier.seasonal.rawValue, of: 35), 0)
        XCTAssertEqual(covered(.preferred, .universal, UniversalPassTier.preferred.rawValue, of: 60), 35, "Gold pays the difference")
        XCTAssertEqual(covered(.preferred, .universal, UniversalPassTier.premier.rawValue, of: 60), 60)
    }

    func testBetterParkingElsewherePaysTheDifference() {
        XCTAssertEqual(covered(.preferred, .disney, DisneyPassTier.allCases.last!.rawValue, of: 55), 35, "you pay the $20 difference")
        XCTAssertEqual(covered(.vip, .seaworld, SeaWorldPassTier.gold.rawValue, of: 62), 47)
        XCTAssertEqual(covered(.standard, .seaworld, SeaWorldPassTier.bronze.rawValue, of: 37), 0)
        XCTAssertEqual(covered(.standard, .disney, "", of: 35), 0, "no pass")
        XCTAssertEqual(ParkingChoice.standard.coveredPrice(at: .disney, tierRaw: DisneyPassTier.allCases.last!.rawValue), 35, "Disney's price since January 2027")
    }

    /// As on each resort's own parking page, January 2, 2027
    func testOfficialPrices() {
        XCTAssertEqual(ParkingChoice.standard.typicalPrice(at: .disney), 35)
        XCTAssertEqual(ParkingChoice.standard.typicalPrice(at: .universal), 35)
        XCTAssertEqual(ParkingChoice.valet.typicalPrice(at: .universal), 76)
        XCTAssertEqual([ParkingChoice.standard, .preferred, .vip].map { $0.typicalPrice(at: .seaworld) }, [37, 47, 62])
    }

    /// disneyworld.disney.go.com/passes, January 2, 2027
    func testDisneyPassPrices() {
        let tiers: [DisneyPassTier] = [.pixieDust, .pirate, .sorcerer, .incredi]
        XCTAssertEqual(tiers.compactMap { PassDiscountRates.referencePrice($0) }, [499, 909, 1139, 1749])
    }

    /// Past the table, a ticket is estimated from 2027's real prices, never under Universal's lowest
    func testUniversalTicketEstimates() throws {
        func estimate(_ month: Int, _ day: Int) throws -> Double {
            let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12)))
            return TicketPriceService.universalEstimate(for: date)
        }
        XCTAssertEqual(try estimate(1, 2), 180)
        XCTAssertEqual(try estimate(5, 12), 135)
        XCTAssertEqual(try estimate(10, 23), 180)
        XCTAssertEqual(try estimate(11, 25), 190)
        for month in 1...12 { for day in 1...28 { XCTAssertTrue((135...190).contains(try estimate(month, day)), "\(month)/\(day)") } }
    }

    func testDisneyHasNoValet() {
        XCTAssertFalse(ParkingChoice.options(for: .disney).contains(.valet))
        XCTAssertTrue(ParkingChoice.options(for: .universal).contains(.valet))
        // One logged before keeps its type
        XCTAssertEqual(ParkingChoice.options(for: .disney, logged: .valet), [.none, .standard, .preferred, .valet])
        XCTAssertEqual(ParkingChoice.options(for: .disney, logged: .standard), [.none, .standard, .preferred])
        XCTAssertEqual(ParkingChoice.valet.coveredPrice(at: .disney, tierRaw: DisneyPassTier.allCases.last!.rawValue), 0)
    }
}

/// What the button on the parking form says and does.
final class ParkingLogPlanTests: XCTestCase {
    private func plan(_ hasSpot: Bool, isToday: Bool = true, isEditing: Bool = false, skip: ParkingLogPlan.Skip? = nil, anyway: Bool = false) -> ParkingLogPlan {
        ParkingLogPlan(hasSpot: hasSpot, isToday: isToday, isEditing: isEditing, skip: skip, logsAnyway: anyway)
    }

    func testOneButtonForBoth() {
        XCTAssertEqual(plan(true).title(saved: 30), "Save Spot and Log Parking +$30")
        XCTAssertEqual(plan(false).title(saved: 30), "Log Parking +$30")
        XCTAssertEqual(plan(true).title(saved: 0), "Save Spot and Log Parking")
    }

    func testCountedParkingOnlySavesTheSpot() {
        let counted = plan(true, skip: .counted)
        XCTAssertTrue(counted.savesSpot)
        XCTAssertFalse(counted.logs, "never counted twice")
        XCTAssertEqual(counted.title(saved: 30), "Save Spot")
        let again = plan(false, skip: .counted)
        XCTAssertFalse(again.logs || again.savesSpot, "saved and counted: nothing left to do")
        XCTAssertTrue(plan(true, skip: .counted, anyway: true).logs, "a second car")
    }

    func testAnotherDayHasNoSpot() {
        XCTAssertFalse(plan(true, isToday: false).savesSpot)
        XCTAssertFalse(plan(true, isEditing: true).savesSpot)
    }

    func testFreeLots() {
        XCTAssertEqual(ParkingLogPlan.skip(isCounted: false, lot: "Disney Springs"), .free("Disney Springs"))
        XCTAssertEqual(ParkingLogPlan.skip(isCounted: true, lot: "EPCOT"), .counted)
        XCTAssertNil(ParkingLogPlan.skip(isCounted: false, lot: "EPCOT"))
        XCTAssertNil(ParkingLogPlan.skip(isCounted: false, lot: ""))
    }
}
