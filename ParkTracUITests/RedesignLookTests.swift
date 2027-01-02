import XCTest

/// Opens the light-look screens and keeps a picture of each, for checking by eye.
@MainActor private func shot(_ test: XCTestCase, _ name: String) {
    Thread.sleep(forTimeInterval: 1)
    let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .medium)
    picture.name = name
    picture.lifetime = .keepAlways
    test.add(picture)
}

@MainActor private func press(_ driver: AppDriver, _ label: String) -> Bool {
    let button = driver.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    for _ in 0..<4 {
        if button.waitForExistence(timeout: 2), button.isHittable { button.tap(); return true }
        driver.app.swipeUp()
    }
    print("NOT FOUND", label)
    return false
}

@MainActor private func back(_ driver: AppDriver) {
    let close = driver.find("closeSheet"), back = driver.find("pageBack")
    if close.exists, close.isHittable { close.tap() } else if back.exists, back.isHittable { back.tap() }
}

@MainActor final class LookBucketTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }
    func testLook() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Bucket List")
        shot(self, "b1-restaurants")
        if press(driver, "Add") { shot(self, "b2-add"); back(driver) }
        driver.app.cells.element(boundBy: driver.app.cells.count - 1).coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        shot(self, "b3-restaurant")
        back(driver)
        for name in ["Hotels", "Characters"] where press(driver, name) { shot(self, "b4-\(name)") }
    }
}

@MainActor final class LookTripsTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }
    func testDay() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://plan")
        shot(self, "d1-myday")
        driver.app.swipeUp()
        shot(self, "d2-myday-more")
        driver.app.open(URL(string: "thrilltrack://planner")!)
        shot(self, "d3-planner")
        back(driver)
        driver.app.open(URL(string: "thrilltrack://dining")!)
        shot(self, "d4-dining")
    }
    func testSavings() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://savings")
        for name in ["Spending & Budget", "Pass Offers"] {
            if press(driver, name) { shot(self, "v-\(name)") }
            back(driver)
            driver.app.swipeDown()
        }
        driver.app.open(URL(string: "thrilltrack://savings")!)
    }
    func testTrips() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("My Trips")
        shot(self, "t0-trips")
        for name in ["Trip Planner", "Crowd Calendar", "Visit History", "Ride Counter", "Recaps", "Badges", "Stats"] {
            driver.openTab("My Trips")
            driver.openTab("My Trips")
            if press(driver, name) { shot(self, "t-\(name)") }
        }
    }
}

@MainActor final class LookSettingsTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }
    func testLook() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://settings")
        shot(self, "s1-settings")
        for name in ["Annual Passes", "Your Party", "Instant Alerts", "Tip Calculator", "Height Checker", "Character Finder", "Your Data"] where press(driver, name) {
            shot(self, "s-\(name)")
            back(driver)
            Thread.sleep(forTimeInterval: 1)
            driver.app.swipeDown()
        }
    }
    /// At 40 inches: rides that are too tall, rides that need a companion, and heights not confirmed
    private func heights(_ resort: String, metric: Bool) {
        let driver = AppDriver(.typical, dark: metric, extra: ["-heightCheckerCm", "101.6", "-heightCheckerMetric", metric ? "cm" : "in"])
        driver.launch(link: "thrilltrack://settings")
        guard press(driver, "Height Checker") else { return XCTFail("no Height Checker") }
        let tab = driver.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", resort)).allElementsBoundByIndex.last { $0.isHittable }
        guard let tab else { return XCTFail("no \(resort) button") }
        tab.tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 2) && tab.isSelected, "\(resort) isn't chosen")
        for page in 1...4 {
            shot(self, "h-\(resort)-\(page)")
            driver.app.swipeUp()
        }
    }
    func testHeightsAtUniversal() { heights("Universal", metric: false) }
    func testHeightsAtSeaWorld() { heights("SeaWorld", metric: true) }
    func testDark() {
        let driver = AppDriver(.typical, dark: true)
        driver.launch()
        driver.openTab("Bucket List")
        shot(self, "k1-bucket")
        driver.app.open(URL(string: "thrilltrack://plan")!)
        shot(self, "k2-myday")
        driver.app.open(URL(string: "thrilltrack://settings")!)
        shot(self, "k3-settings")
    }
}
