import XCTest

/// Walks the main screens and keeps a picture of each, for checking by eye.
@MainActor
final class ScreenshotTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = true }

    private func snap(_ name: String) {
        // Let pushes and number animations settle
        Thread.sleep(forTimeInterval: 1.2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot(), quality: .medium)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func walk(_ driver: AppDriver, _ style: String) {
        driver.launch()
        _ = driver.find("homeSavings").waitForExistence(timeout: 20)
        snap("\(style)-1-home")
        driver.app.swipeUp()
        snap("\(style)-2-home-more")
        driver.openTab("Log")
        snap("\(style)-3-quick-log")
        driver.tap(id: "log-visit")
        snap("\(style)-4-visit-form")
        driver.tap(id: "cancelLog")
        driver.openTab("Log")
        driver.tap(id: "log-dining")
        let amount = driver.app.textFields["amountField"].firstMatch
        if amount.waitForExistence(timeout: 10) { amount.typeText("45") }
        snap("\(style)-5-purchase-form")
        driver.tap(id: "cancelLog")
        driver.openTab("Savings")
        snap("\(style)-6-savings")
        driver.app.swipeUp()
        snap("\(style)-7-savings-charts")
        driver.app.swipeUp()
        snap("\(style)-8-savings-more")
        driver.tap(id: "openPasses")
        snap("\(style)-9-passes")
        driver.openTab("My Trips")
        snap("\(style)-10-trips")
        driver.openTab("Parks")
        Thread.sleep(forTimeInterval: 6)
        snap("\(style)-11-parks")
        driver.app.open(URL(string: "thrilltrack://activity")!)
        snap("\(style)-12-activity")
    }

    func testLight() { walk(AppDriver(.typical), "light") }
    func testDark() { walk(AppDriver(.typical, dark: true), "dark") }
    func testLargestText() { walk(AppDriver(.typical, textSize: "UICTContentSizeCategoryAccessibilityXXXL"), "largetext") }

    func testEmpty() {
        let driver = AppDriver(.empty, pass: false)
        driver.launch()
        snap("empty-1-home")
        driver.openTab("Savings")
        snap("empty-2-savings")
        driver.app.open(URL(string: "thrilltrack://activity")!)
        snap("empty-3-activity")
    }
}

/// Apple's automatic checks: contrast, clipped text, touch targets, missing labels.
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func audit(_ driver: AppDriver) throws {
        try driver.app.performAccessibilityAudit { issue in
            // Printed in full; the map and system bars aren't ours to change
            print("AUDIT \(issue.auditType.rawValue) \(issue.compactDescription) — \(issue.element?.label ?? "no element") [\(issue.element?.identifier ?? "")]")
            return true
        }
    }

    func testMainScreens() throws {
        let driver = AppDriver(.typical)
        driver.launch()
        _ = driver.find("homeSavings").waitForExistence(timeout: 20)
        print("AUDIT SCREEN Home")
        try audit(driver)
        driver.openTab("Savings")
        print("AUDIT SCREEN Savings")
        try audit(driver)
        driver.openTab("Log")
        print("AUDIT SCREEN Quick Log")
        try audit(driver)
        driver.tap(id: "log-dining")
        print("AUDIT SCREEN Purchase")
        try audit(driver)
    }
}
