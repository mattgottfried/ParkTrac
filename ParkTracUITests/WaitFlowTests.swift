import CoreLocation
import XCTest

/// The wait time screens from inside Magic Kingdom at 2 PM, with made-up waits: the map, the ride
/// cards, All rides and a ride's page. Keeps a picture of each.
@MainActor
final class WaitFlowTests: XCTestCase {
    private var driver: AppDriver!

    override func setUp() async throws { continueAfterFailure = false }

    private func start(dark: Bool) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 28.4177, longitude: -81.5812))
        driver = AppDriver(.typical, dark: dark, extra: ["-sampleWaits", "YES", "-sampleHour", "14"])
        driver.launch()
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 5) {
            question.buttons.matching(NSPredicate(format: "label CONTAINS 'While Using'")).firstMatch.tap()
        }
        XCTAssertTrue(driver.find("rideBar").waitForExistence(timeout: 40), "no bar under the map")
        driver.expectText(containing: "Tap a ride")
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .medium)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// How big Magic Kingdom is on the screen, from one side to the other
    private var parkWidth: CGFloat {
        button("Space Mountain").frame.midX - button("Big Thunder Mountain Railroad").frame.midX
    }

    private func button(_ label: String) -> XCUIElement { driver.app.buttons[label].firstMatch }

    private func button(containing text: String) -> XCUIElement {
        driver.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// More > a tool, a picture of it, and back to the map
    private func open(_ tool: String, _ style: String) {
        driver.tap(id: "mapMore")
        driver.tap(button(tool), tool)
        XCTAssertFalse(driver.find("mapMore").isHittable && button(tool).exists, "\(tool) didn't open")
        snap("\(style)-\(tool)")
        let done = driver.app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Close', 'OK', 'Cancel'}")).firstMatch
        driver.tap(done, "closing \(tool)")
    }

    private func walkRides(_ style: String) {
        snap("\(style)-map")
        XCTAssertFalse(driver.find("rideCard").exists, "no card until you tap a ride")
        driver.tap(button("Space Mountain"), "a pin")
        XCTAssertTrue(driver.find("rideCard").waitForExistence(timeout: 10), "a pin shows its card")
        snap("\(style)-card")
        driver.tap(id: "closeCard")
        XCTAssertTrue(driver.find("rideBar").waitForExistence(timeout: 10))
        driver.tap(button("Space Mountain"), "a pin")
        let card = driver.find("rideCard")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let top = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 110)))
        XCTAssertTrue(driver.find("rideBar").waitForExistence(timeout: 10), "swiping down puts the card away")
        XCTAssertFalse(driver.find("rideRow").exists, "and doesn't open the list")

        driver.find("rideBar").swipeUp()
        XCTAssertTrue(driver.find("rideRow").waitForExistence(timeout: 10), "no rides in the list")
        // Only whether it's covered: XCUITest keeps listing what was hidden after it first saw it, though
        // the accessibility tree itself no longer has it. Check VoiceOver with the simulator's inspector.
        XCTAssertFalse(driver.find("rideBar").isHittable, "the list covers the map")
        snap("\(style)-all-rides")
        driver.tap(button("Search rides"), "search")
        driver.app.typeText("space mount")
        let rows = driver.app.descendants(matching: .any).matching(identifier: "rideRow")
        let onlyOne = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in rows.count == 1 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [onlyOne], timeout: 15), .completed, "search shows only what matches")
        driver.expectText(containing: "Space Mountain")
        driver.tap(button("Close search"), "closing search")
        driver.tap(id: "rideFilters")
        snap("\(style)-filters")
        driver.tap(button("Longest first"), "longest first")
        snap("\(style)-longest-first")

        driver.tap(id: "rideRow")
        XCTAssertTrue(driver.find("closeRide").waitForExistence(timeout: 10), "a row opens the ride's page")
        snap("\(style)-ride")
        driver.find("closeRide").swipeUp()
        snap("\(style)-ride-all")
        driver.tap(id: "closeRide")
        XCTAssertTrue(driver.find("backToMap").waitForExistence(timeout: 10), "closing goes back to the list")
        driver.tap(button("Best now"), "best now")
        driver.tap(id: "backToMap")
        XCTAssertTrue(driver.find("rideBar").waitForExistence(timeout: 10))
        snap("\(style)-map-again")   // framed as it was
    }

    private func walkTools(_ style: String) {
        driver.tap(id: "mapLayers")
        snap("\(style)-layers")
        driver.tap(button("Walking time"), "walking time")
        snap("\(style)-walks")
        open("Tip Board", style)
        open("Shows", style)
        open("Ride bingo", style)
        open("Lightning Lane prices", style)
        open("Save my parking spot", style)
        driver.tap(id: "parkMenu")
        snap("\(style)-parks")
        driver.tap(driver.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'EPCOT'")).firstMatch, "EPCOT")
        driver.expectText(containing: "EPCOT")
        snap("\(style)-epcot")
    }

    /// What a ride's page opens, and the photo map
    private func walkSheets(_ style: String) {
        driver.tap(id: "allRides")
        driver.tap(button("Search rides"), "search")
        driver.app.typeText("space mount")   // a ride with a Lightning Lane
        driver.tap(id: "rideRow")
        XCTAssertTrue(driver.find("closeRide").waitForExistence(timeout: 10))
        for name in ["Wait alert", "Lightning Lane", "My Day", "Return time"] {
            driver.tap(button(containing: name), name)
            snap("\(style)-sheet-\(name)")
            driver.tap(driver.app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Close', 'Cancel'}")).firstMatch, "closing \(name)")
        }
        driver.tap(id: "rodeIt")
        snap("\(style)-sheet-Rode It")
        driver.tap(driver.app.buttons.matching(NSPredicate(format: "label IN {'Done', 'Close', 'Cancel'}")).firstMatch, "closing Rode It")
        driver.tap(id: "closeRide")
        driver.tap(id: "backToMap")
        driver.tap(id: "mapMore")
        driver.tap(button("Map style"), "map style")
        driver.tap(button("Satellite"), "satellite")
        Thread.sleep(forTimeInterval: 4)   // the photos load
        snap("\(style)-satellite")
        driver.tap(id: "mapMore")
        driver.tap(button("Map style"), "map style")
        driver.tap(button("Illustrated"), "illustrated")
    }

    func testSheetsByDay() { start(dark: false); walkSheets("light") }
    func testSheetsByNight() { start(dark: true); walkSheets("dark") }
    func testRidesByDay() { start(dark: false); walkRides("light") }
    func testRidesByNight() { start(dark: true); walkRides("dark") }
    func testToolsByDay() { start(dark: false); walkTools("light") }
    func testToolsByNight() { start(dark: true); walkTools("dark") }

    /// "Better at 9 PM" offers an alert. Someone already in that line can still time it.
    func testTimingALineThatIsBetterLater() {
        start(dark: false)
        let width = parkWidth
        driver.tap(id: "allRides")
        driver.tap(button("Search rides"), "search")
        driver.app.typeText("space mount")
        driver.tap(id: "rideRow")
        XCTAssertTrue(driver.find("closeRide").waitForExistence(timeout: 10))
        XCTAssertTrue(driver.app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard covers the ride's page")
        driver.tap(id: "lineAnyway")
        XCTAssertTrue(button("I’m On").waitForExistence(timeout: 10))
        XCTAssertFalse(driver.find("lineAnyway").exists)
        snap("light-in-line")
        // The timer's Live Activity and banner open this link
        driver.tap(id: "closeRide")
        driver.tap(id: "backToMap")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(parkWidth, width, accuracy: width * 0.15, "searching and opening a ride shouldn't leave the map zoomed out")
        driver.app.open(URL(string: "thrilltrack://timer")!)
        XCTAssertTrue(driver.find("closeRide").waitForExistence(timeout: 15), "the link opens the ride you're timing")
        driver.tap(button("I’m On"), "I'm On")
        XCTAssertTrue(button("Logged").waitForExistence(timeout: 10))
    }

    /// Apple's automatic checks, printed rather than failed like the app's other audits: text over a
    /// map can't always be judged by a machine.
    func testAccessibilityAudit() throws {
        start(dark: false)
        func audit(_ screen: String) throws {
            print("AUDIT SCREEN \(screen)")
            try driver.app.performAccessibilityAudit { issue in
                print("AUDIT \(issue.auditType.rawValue) \(issue.compactDescription) — \(issue.element?.label ?? "no element") [\(issue.element?.identifier ?? "")]")
                return true
            }
        }
        try audit("Map")
        driver.tap(id: "allRides")
        try audit("All rides")
        driver.tap(id: "rideRow")
        XCTAssertTrue(driver.find("closeRide").waitForExistence(timeout: 10))
        try audit("Ride page")
    }
}
