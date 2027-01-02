import CoreLocation
import XCTest
@testable import ParkTrac

/// What the wait time screens say and show: the advice on a ride, the order of the cards and the
/// list, the line under the map, and the main button.
private func ride(_ name: String = "Ride", status: String = "OPERATING", wait: Int? = 30) -> DisplayRide {
    let queue = wait.map { #","queue":{"STANDBY":{"waitTime":\#($0)}}"# } ?? ""
    let json = #"{"id":"\#(name)","name":"\#(name)","entityType":"ATTRACTION","status":"\#(status)"\#(queue)}"#
    return DisplayRide(live: try! JSONDecoder().decode(LiveDataEntry.self, from: Data(json.utf8)), parkId: "p", location: nil)
}

private func advice(_ wait: Int? = 30, status: String = "OPERATING", usual: Int? = nil, hours: [Int: Int] = [:], now: Int = 14, last: Int = 20,
                    outage: Double? = nil) -> RideAdvice {
    RideAdvice.make(status: status, isOperating: status == "OPERATING", wait: wait, usual: usual, hours: hours, now: now, lastHour: last, averageOutage: outage)
}

private func brief(_ name: String, wait: Int? = 30, status: String = "OPERATING", usual: Int? = nil, hours: [Int: Int] = [:], walk: Int? = nil,
                   alertAt: Int? = nil, isWatching: Bool = false) -> RideBrief {
    // Without hours ahead a ride would only be "Open now": a flat day makes it "Any time"
    let day = hours.isEmpty && wait != nil ? Dictionary(uniqueKeysWithValues: (14...20).map { ($0, wait!) }) : hours
    return RideBrief(ride: ride(name, status: status, wait: wait), parkName: "Park", advice: advice(wait, status: status, usual: usual, hours: day),
                     walk: walk, isMustDo: false, ahead: [], alertAt: alertAt, isWatchingReopen: isWatching)
}

final class RideAdviceTests: XCTestCase {
    func testWaitsForAMuchShorterHour() {
        let it = advice(60, hours: [15: 55, 16: 40, 17: 30, 18: 27, 20: 26])
        XCTAssertEqual(it.call, .later(.init(hour: 17, wait: 30)), "the first hour that's about as short as it gets")
        XCTAssertEqual(it.short.lead + it.short.rest, "Better at \(RideAdvice.clock(17)), about 30 min")
        XCTAssertEqual(it.alertAt, 35)
    }

    /// The soonest hour near the lowest has to be worth waiting for itself
    func testTheHourItNamesSavesTenMinutes() {
        for wait in stride(from: 15, through: 90, by: 5) {
            for low in stride(from: 5, through: 60, by: 5) {
                if case .later(let hour) = advice(wait, hours: [15: low + 5, 16: low, 17: low + 10]).call {
                    XCTAssertGreaterThanOrEqual(wait - hour.wait, RideAdvice.worthwhile)
                } else {
                    XCTAssertLessThan(wait - low, RideAdvice.worthwhile, "\(wait) now, \(low) later")
                }
            }
        }
    }

    func testGoesNowBeforeItClimbs() {
        XCTAssertEqual(advice(20, hours: [15: 35, 16: 50]).call, .go(climb: .init(hour: 16, wait: 50)))
        XCTAssertEqual(advice(20, hours: [15: 25, 16: 22]).call, .go(climb: nil))
        XCTAssertEqual(advice(20, hours: [15: 25]).short.lead, "Any time")
    }

    func testWhenThereIsNothingToGoOn() {
        XCTAssertEqual(advice(20).call, .unsure)
        XCTAssertEqual(advice(nil).call, .open)
        XCTAssertEqual(advice(20, hours: [20: 5], now: 20).call, .lastChance)
        XCTAssertEqual(advice(nil, status: "CLOSED").call, .closed)
        XCTAssertEqual(advice(nil, status: "UNKNOWN").call, .noSignal)
        XCTAssertEqual(advice(nil, status: DisplayRide.unposted).call, .unposted)
    }

    func testDownSaysWhenItsUsuallyBack() {
        XCTAssertEqual(advice(nil, status: "DOWN", outage: 42).call, .down(usuallyBackIn: 40))
        XCTAssertEqual(advice(nil, status: "DOWN", outage: 1).call, .down(usuallyBackIn: 5))
        XCTAssertEqual(advice(nil, status: "DOWN").short.rest, ", no estimate yet")
        XCTAssertNil(advice(45, status: "DOWN").wait)
    }

    func testComparesWithUsual() {
        XCTAssertEqual(advice(20, usual: 40).gapText, "20 less than usual")
        XCTAssertEqual(advice(40, usual: 20).gapText, "20 more than usual")
        XCTAssertEqual(advice(40, usual: 38).gapText, "about usual")
        XCTAssertNil(advice(40).gapText)
    }

    /// A guess to the minute would look more certain than it is
    func testGuessesAreRounded() {
        XCTAssertEqual([1, 12, 13, 24, 48].map(RideAdvice.about), [5, 10, 15, 25, 50])
        XCTAssertEqual(WaitCurve.reading([.init(hour: 14, wait: 31), .init(hour: 16, wait: 24)], picked: 16, now: 14, current: 30), "\(RideAdvice.clock(16)): about 25 min")
        XCTAssertEqual(WaitCurve.reading([.init(hour: 14, wait: 31)], picked: nil, now: 14, current: 32), "Now: 32 min")
        XCTAssertEqual(WaitCurve.reading([], picked: nil, now: 14, current: nil), "")
    }

    func testTheCurveFitsItsWidth() {
        let points = WaitCurve.points([.init(hour: 9, wait: 10), .init(hour: 10, wait: 90), .init(hour: 11, wait: 5)], width: 300)
        XCTAssertEqual(points.map(\.x), [10, 150, 290])
        XCTAssertLessThan(points[1].y, points[0].y)
        XCTAssertGreaterThanOrEqual(points[1].y, 0)
        XCTAssertEqual(WaitCurve.points([.init(hour: 9, wait: 10)], width: 300).count, 1)
    }
}

final class RideOrderTests: XCTestCase {
    /// "Best now" never starts with more than a 10 minute walk when something closer is running
    func testBestIsWithinTenMinutes() {
        let far = brief("Far", wait: 5, usual: 60, walk: 11), near = brief("Near", wait: 30, walk: 10)
        let order = RideOrder.sorted([far, near], by: .best)
        XCTAssertEqual(order.map(\.id), ["Near", "Far"])
    }

    /// Looking at the whole resort from inside one park: the others have no walking time
    func testAnotherParksRideIsNotBest() {
        let elsewhere = brief("Elsewhere", wait: 5), here = brief("Here", wait: 30, walk: 4)
        let order = RideOrder.sorted([elsewhere, here], by: .best)
        XCTAssertEqual(order.map(\.id), ["Here", "Elsewhere"])
    }

    func testFromHomeTheShortestIsBest() {
        let order = RideOrder.sorted([brief("Long", wait: 50), brief("Short", wait: 10)], by: .best)
        XCTAssertEqual(order.first?.id, "Short")
    }

    func testARideWorthWaitingForIsNotBest() {
        let later = brief("Later", wait: 60, hours: [16: 20], walk: 2)
        XCTAssertEqual(RideOrder.sorted([later, brief("Now", wait: 40, walk: 8)], by: .best).first?.id, "Now")
    }

    func testCountsTheShortWaits() {
        let near = brief("Near", wait: 15, walk: 10), far = brief("Far", wait: 5, walk: 11), long = brief("Long", wait: 20, walk: 1)
        XCTAssertEqual(RideOrder.shortWaits([near, far, long]), "1 short wait near you")
        XCTAssertEqual(RideOrder.shortWaits([brief("A", wait: 5), brief("B", wait: 10)]), "2 short waits", "no telling what's near")
        XCTAssertNil(RideOrder.shortWaits([long, brief("Down", wait: nil, status: "DOWN")]))
        XCTAssertNil(RideOrder.shortWaits([]))
    }

    func testSwipes() {
        XCTAssertEqual(SwipeUpForRides.move(CGSize(width: 5, height: -40), hasCard: false), .list)
        XCTAssertEqual(SwipeUpForRides.move(CGSize(width: 5, height: -40), hasCard: true), .list)
        XCTAssertEqual(SwipeUpForRides.move(CGSize(width: 5, height: 40), hasCard: true), .closeCard)
        XCTAssertNil(SwipeUpForRides.move(CGSize(width: 5, height: 40), hasCard: false))
        XCTAssertNil(SwipeUpForRides.move(CGSize(width: 60, height: -40), hasCard: true), "sideways")
        XCTAssertNil(SwipeUpForRides.move(CGSize(width: 0, height: -20), hasCard: true), "barely moved")
    }

    func testEverySortKeepsEveryRideAndPutsClosedOnesLast() {
        let rides = [brief("Closed", wait: nil, status: "CLOSED"), brief("Down", wait: nil, status: "DOWN"), brief("B", wait: 40, walk: 2), brief("A", wait: 10, walk: 9)]
        for sort in RideListSort.allCases { XCTAssertEqual(Set(RideOrder.sorted(rides, by: sort).map(\.id)).count, 4, sort.rawValue) }
        XCTAssertEqual(RideOrder.sorted(rides, by: .shortest).map(\.id), ["A", "B", "Down", "Closed"])
        XCTAssertEqual(RideOrder.sorted(rides, by: .nearest).map(\.id), ["B", "A", "Down", "Closed"])
        XCTAssertEqual(RideOrder.sorted(rides, by: .longest).map(\.id), ["B", "A", "Down", "Closed"])
        XCTAssertEqual(RideOrder.sorted(rides, by: .name).map(\.id), ["A", "B", "Closed", "Down"])
    }
}

@MainActor
final class RideMainButtonTests: XCTestCase {
    /// "Better at 9 PM" offers an alert, but you might be in that line already
    @MainActor
    func testTheLineTimerStaysInReach() {
        let later = RideAdvice(call: .later(.init(hour: 21, wait: 20)), wait: 45, usual: nil)
        XCTAssertTrue(RideActions.offersLineAnyway(later, timing: nil, id: "a"))
        XCTAssertTrue(RideActions.offersLineAnyway(later, timing: "b", id: "a"), "it asks before switching")
        XCTAssertFalse(RideActions.offersLineAnyway(later, timing: "a", id: "a"), "the main button says I’m On")
        XCTAssertFalse(RideActions.offersLineAnyway(RideAdvice(call: .go(climb: nil), wait: 10, usual: nil), timing: nil, id: "a"), "the main button does it")
        XCTAssertFalse(RideActions.offersLineAnyway(RideAdvice(call: .closed, wait: nil, usual: nil), timing: nil, id: "a"))
    }

    private func job(_ brief: RideBrief, isTiming: Bool = false, isLogged: Bool = false) -> RideMainButton.Job {
        RideMainButton.job(for: brief, isTiming: isTiming, isLogged: isLogged)
    }

    func testDoesTheOneThingThatMakesSense() {
        XCTAssertEqual(job(brief("Now")), .getInLine)
        XCTAssertEqual(job(brief("Now"), isTiming: true, isLogged: true), .on)
        XCTAssertEqual(job(brief("Now"), isLogged: true), .logged)
        XCTAssertEqual(job(brief("Later", wait: 60, hours: [16: 20])), .tellAt(25))
        XCTAssertEqual(job(brief("Later", wait: 60, hours: [16: 20], alertAt: 25)), .toldAt)
        XCTAssertEqual(job(brief("Down", wait: nil, status: "DOWN")), .tellWhenBack)
        XCTAssertEqual(job(brief("Down", wait: nil, status: "DOWN", isWatching: true)), .toldWhenBack)
    }
}

final class ParkLineTests: XCTestCase {
    private let orlando = TimeZone(identifier: "America/New_York")!
    private func day(_ opens: String, _ closes: String, type: String = "OPERATING") -> ParkScheduleDay {
        ParkScheduleDay(date: "2026-10-10", openingTime: "2026-10-10T\(opens):00-04:00", closingTime: "2026-10-10T\(closes):00-04:00", type: type, description: nil)
    }
    private func line(at time: String, _ days: [ParkScheduleDay]) -> String? {
        ParkLine.hours(days, now: ISO8601DateFormatter().date(from: "2026-10-10T\(time):00-04:00")!, timeZone: orlando)
    }

    func testHoursThroughTheDay() {
        let days = [day("09:00", "22:30"), day("08:30", "09:00", type: "EXTRA_HOURS"), day("19:00", "23:59", type: "TICKETED_EVENT")]
        XCTAssertEqual(line(at: "07:00", days), "Open 9 AM to 10:30 PM")
        XCTAssertEqual(line(at: "08:35", days), "Opens in 25 min")
        XCTAssertEqual(line(at: "14:00", days), "Open 9 AM to 10:30 PM")
        XCTAssertEqual(line(at: "22:00", days), "Closes in 30 min")
        XCTAssertEqual(line(at: "23:00", days), "Closed at 10:30 PM")
        XCTAssertNil(line(at: "14:00", []))
    }

    func testShortNames() {
        XCTAssertEqual(ParkLine.name("Magic Kingdom Park"), "Magic Kingdom")
        XCTAssertEqual(ParkLine.name("Disney's Animal Kingdom Theme Park"), "Disney's Animal Kingdom")
        XCTAssertEqual(ParkLine.name("EPCOT"), "EPCOT")
    }

    /// Screens end above the tab bar, which floats over the phone's own bottom edge
    func testRoomForTheTabBar() {
        XCTAssertGreaterThan(NavyTabBar.room(safeArea: 34), 40)
        XCTAssertEqual(NavyTabBar.room(safeArea: 500), 8)
    }
}

final class MapPinLayoutTests: XCTestCase {
    private func item(_ id: String, _ x: CGFloat, _ y: CGFloat, rank: Int = 0, isSelected: Bool = false, wantsChip: Bool = true) -> MapPinLayout.Item {
        .init(id: id, point: CGPoint(x: x, y: y), isSelected: isSelected, wantsChip: wantsChip, rank: rank, chipWidth: 40)
    }

    func testNumbersNeverSitOnEachOther() {
        let items = (0..<60).map { item("\($0)", CGFloat($0 * 37 % 400), CGFloat($0 * 53 % 500), rank: $0) }
        let places = MapPinLayout.places(items)
        let chips = items.compactMap { item -> CGRect? in
            guard let place = places[item.id], place.size == .chip else { return nil }
            return CGRect(x: item.point.x + place.offset.x - 20, y: item.point.y + place.offset.y - 14, width: 40, height: 28)
        }
        XCTAssertGreaterThan(chips.count, 10)
        for (index, chip) in chips.enumerated() { for other in chips[(index + 1)...] { XCTAssertFalse(chip.intersects(other)) } }
    }

    func testTheLongerWaitKeepsItsNumber() {
        let places = MapPinLayout.places([item("short", 100, 100, rank: 10), item("long", 105, 100, rank: 90)])
        XCTAssertEqual(places["long"]?.size, .chip)
        XCTAssertEqual(places["short"]?.size, .dot)
    }

    func testMovesOffALandmark() throws {
        let castle = CGRect(x: 85, y: 80, width: 30, height: 30)
        let place = try XCTUnwrap(MapPinLayout.places([item("a", 100, 100)], landmarks: [castle])["a"])
        XCTAssertEqual(place.size, .chip)
        XCTAssertNotEqual(place.offset, .zero)
    }

    func testTheSelectedRideAlwaysShowsAndIsNoBigger() {
        let places = MapPinLayout.places([item("a", 100, 100, rank: 100_000, isSelected: true, wantsChip: false), item("b", 100, 80), item("c", 300, 80, wantsChip: false)])
        XCTAssertEqual(places["a"], .init(size: .chip))
        XCTAssertEqual(places["b"]?.size, .dot)
        XCTAssertEqual(places["c"]?.size, .dot)
    }
}

final class ParkLandmarkTests: XCTestCase {
    /// They're gone before they'd cover the paths, and never bigger than with the whole park in sight
    func testLandmarksLeaveWhenYoureClose() {
        func shows(_ size: Double, isBackdrop: Bool = false) -> Bool { ParkLandmarks.show(at: size, isBackdrop: isBackdrop) }
        XCTAssertTrue(shows(ParkLandmarks.wholePark))
        XCTAssertFalse(shows(0.3))
        XCTAssertFalse(shows(ParkLandmarks.wholePark * 2))
        XCTAssertTrue(shows(3.5, isBackdrop: true), "all of SeaWorld")
        XCTAssertEqual(ParkLandmarks.scale(at: 1.5, isBackdrop: false), ParkLandmarks.wholePark)
        XCTAssertEqual(ParkLandmarks.scale(at: 0.6, isBackdrop: false), 0.6)
        XCTAssertEqual(ParkLandmarks.scale(at: 3, isBackdrop: true), 3)
    }
}
