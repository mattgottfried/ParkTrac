import CoreLocation
import XCTest

/// Saving your spot from Log > Parking and finding it in My Car, standing in the lot. Keeps a
/// picture of each screen.
@MainActor
final class ParkingFlowTests: XCTestCase {
    private var driver: AppDriver!

    override func setUp() async throws { continueAfterFailure = false }

    private func start(_ latitude: Double, _ longitude: Double, resort: String = "Walt Disney World", dark: Bool = false, textSize: String? = nil, extra: [String] = []) {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: latitude, longitude: longitude))
        driver = AppDriver(.typical, dark: dark, textSize: textSize, resort: resort, extra: ["-sampleWaits", "YES", "-sampleHour", "14"] + extra)
        driver.launch()
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if question.waitForExistence(timeout: 5) {
            question.buttons.matching(NSPredicate(format: "label CONTAINS 'While Using'")).firstMatch.tap()
        }
        clearSpot()
    }

    /// A spot outlives the made-up records, so the last test's may still be there
    private func clearSpot() {
        driver.app.open(URL(string: "thrilltrack://parking")!)
        XCTAssertTrue(driver.find("closeParking").waitForExistence(timeout: 20))
        answerQuestion()
        let clear = driver.find("clearSpot")
        if clear.waitForExistence(timeout: 2) {
            driver.scroll(to: clear)
            clear.tap()
            driver.tap(driver.app.buttons.matching(NSPredicate(format: "label == 'Clear Spot'")).allElementsBoundByIndex.last!, "clearing it")
            XCTAssertTrue(driver.find("saveSpot").waitForExistence(timeout: 10))
        }
        driver.tap(id: "closeParking")
    }

    /// Notifications, for the reminder
    private func answerQuestion() {
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard question.waitForExistence(timeout: 2) else { return }
        question.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch.tap()
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .medium)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func openParkingForm(saves: Bool = true) {
        driver.openTab("Log")
        let parking = driver.find("log-parking")
        driver.scroll(to: parking)
        driver.tap(parking, "Parking")
        if saves { XCTAssertTrue(driver.find("saveParking").waitForExistence(timeout: 10)) }
    }

    private func label(_ id: String) -> String { driver.find(id).label }

    private func expect(_ id: String, contains text: String, line: UInt = #line) {
        let match = driver.app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", id, text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 15), "\(id) says \"\(driver.find(id).exists ? label(id) : "nothing")\", not \"\(text)\"", line: line)
    }

    private func walkEpcot(dark: Bool) {
        let style = dark ? "dark" : "light"
        start(28.3786, -81.5487, dark: dark)   // in Moana
        openParkingForm()
        expect("spotSection", contains: "Moana")
        snap("\(style)-log")
        expect("saveParking", contains: "Save Spot and Log Parking")
        driver.tap(id: "saveParking")
        answerQuestion()
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        driver.expectText(containing: "Parking logged")

        // Again: nothing is counted twice
        openParkingForm(saves: false)
        XCTAssertTrue(driver.find("logParkingAnyway").waitForExistence(timeout: 10))
        XCTAssertFalse(driver.find("saveParking").exists, "nothing left to save")
        snap("\(style)-log-again")
        driver.tap(id: "cancelLog")

        // From the map's menu: a link starts the app over, without what was just logged
        driver.openTab("Map")
        driver.tap(id: "mapMore")
        driver.tap(driver.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Find my car'")).firstMatch, "Find my car")
        expect("carPlace", contains: "Moana, row")
        XCTAssertTrue(driver.app.buttons["Log Today's Visit"].firstMatch.waitForExistence(timeout: 5), "parking is counted already")
        snap("\(style)-car")
        driver.scroll(to: driver.find("clearSpot"))
        snap("\(style)-car-below")
        let change = driver.find("changeSpot")
        change.tap()
        XCTAssertTrue(driver.find("lotPicture").waitForExistence(timeout: 10))
        // The section on the right of the picture
        driver.find("lotPicture").coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.62)).tap()
        expect("spotSection", contains: "WALL-E")
        snap("\(style)-change")
        driver.app.navigationBars.buttons.firstMatch.tap()
        expect("carPlace", contains: "WALL-E")
        driver.tap(id: "closeParking")
        clearSpot()
    }

    func testEpcotByDay() { walkEpcot(dark: false) }
    func testEpcotByNight() { walkEpcot(dark: true) }

    private func walkGarage(dark: Bool) {
        let style = dark ? "dark" : "light"
        start(28.4759, -81.4608, resort: "Universal Orlando Resort", dark: dark)   // North Garage
        openParkingForm()
        XCTAssertTrue(driver.find("garagePicture").waitForExistence(timeout: 15))
        snap("\(style)-garage")
        driver.tap(id: "floor-3-Shrek 3")
        expect("spotSection", contains: "Shrek 3")
        driver.tap(id: "spotRow")
        driver.tap(driver.app.buttons["303"].firstMatch, "303")
        expect("spotRow", contains: "303")
        snap("\(style)-garage-picked")
        driver.tap(driver.app.segmentedControls.buttons["South"].firstMatch, "South")
        snap("\(style)-garage-south")
        driver.tap(driver.app.segmentedControls.buttons["North"].firstMatch, "North")
        driver.tap(id: "floor-3-Shrek 3")
        driver.tap(id: "saveParking")
        answerQuestion()
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        driver.app.open(URL(string: "thrilltrack://parking")!)
        expect("carPlace", contains: "Shrek 3")
        snap("\(style)-garage-car")
        driver.tap(id: "closeParking")
        clearSpot()
    }

    func testGarageByDay() { walkGarage(dark: false) }
    func testGarageByNight() { walkGarage(dark: true) }

    /// Valet: no spot, and the pass's own price. Disney has none.
    func testValet() {
        let expires = String(Int(Date.now.addingTimeInterval(200 * 86_400).timeIntervalSince1970))
        start(28.4759, -81.4608, resort: "Universal Orlando Resort",
              extra: ["-universalPassTier", "Premier Pass", "-universalPassCost", "904.99", "-universalPassExpiry", expires])
        openParkingForm()
        pickType("Valet")
        XCTAssertTrue(driver.find("garagePicture").waitForNonExistence(timeout: 5), "valet has the car")
        expect("saveParking", contains: "$85")   // free with Platinum
        snap("light-valet")
        // Someone else's pass: half off with Gold
        driver.tap(driver.app.buttons["Date and more"].firstMatch, "Date and more")
        let whose = driver.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Whose pass'")).firstMatch
        driver.scroll(to: whose)
        driver.tap(whose, "Whose pass")
        driver.tap(driver.app.buttons["Sam"].firstMatch, "Sam")
        expect("saveParking", contains: "$42.50")
        snap("light-valet-gold")
        driver.tap(id: "saveParking")
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        start(28.3786, -81.5487)
        openParkingForm()
        pickType("Preferred") { XCTAssertFalse(self.driver.app.buttons["Valet"].exists) }
        snap("light-preferred")
    }

    private func pickType(_ name: String, before: () -> Void = {}) {
        let type = driver.find("parkingType")
        driver.scroll(to: type)
        driver.tap(type, "type")
        XCTAssertTrue(driver.app.buttons[name].firstMatch.waitForExistence(timeout: 5))
        before()
        driver.tap(driver.app.buttons[name].firstMatch, name)
    }

    /// Undo takes back the spot with the parking
    func testUndoTakesBackBoth() {
        start(28.3786, -81.5487)
        openParkingForm()
        expect("spotSection", contains: "Moana")
        driver.tap(id: "saveParking")
        answerQuestion()
        driver.tap(id: "undoSave")
        driver.app.open(URL(string: "thrilltrack://parking")!)
        XCTAssertTrue(driver.find("saveSpot").waitForExistence(timeout: 15), "the spot is gone again")
        snap("light-save-spot")
        driver.tap(id: "saveSpot")
        expect("carPlace", contains: "Moana, row")
        driver.tap(id: "closeParking")
        clearSpot()
    }

    /// The largest ordinary text, and lots without a drawing
    func testOtherLots() {
        start(28.4103, -81.4625, resort: "SeaWorld Orlando")
        openParkingForm()
        XCTAssertTrue(driver.find("spotLot").waitForExistence(timeout: 10))
        // Its sections are its parking types: one pick is enough
        driver.tap(id: "spotSection")
        driver.tap(driver.app.buttons["Preferred"].firstMatch, "Preferred")
        expect("spotSection", contains: "Preferred")
        XCTAssertTrue(driver.app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Parking type' AND label CONTAINS 'Preferred'")).firstMatch.waitForExistence(timeout: 5)
                      || "\(driver.find("parkingType").value ?? "")".contains("Preferred"), "the type follows")
        snap("seaworld-log")
        driver.tap(id: "cancelLog")
        start(28.3688, -81.5210, textSize: "UICTContentSizeCategoryAccessibilityL")   // Orange Garage
        openParkingForm()
        expect("saveParking", contains: "Save Spot")
        driver.expectText(containing: "free at Disney Springs")
        snap("springs-large-text")
    }
}
