import XCTest

/// Passholder Tools inside the whole app, tapped through on a simulator with made-up records.
/// With POCKET_SHOTS set to a folder it also saves pictures.
@MainActor
final class PocketFlowTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func title(_ driver: AppDriver, _ name: String) -> XCUIElement { driver.app.navigationBars[name].firstMatch }

    private func button(_ driver: AppDriver, containing text: String) -> XCUIElement {
        driver.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["POCKET_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "app-\(name).png"))
    }

    func testCalculatorToASavedPurchase() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://tools/calculator")
        let subtotal = driver.app.textFields["calculator-Eligible subtotal"].firstMatch
        XCTAssertTrue(subtotal.waitForExistence(timeout: 15))
        XCTAssertTrue(driver.app.keyboards.firstMatch.waitForExistence(timeout: 10), "the keypad should already be up")
        subtotal.typeText("79.99")
        driver.expectText(containing: "$16.00")
        driver.expectText(containing: "$63.99")
        snap("1-calculator")
        driver.tap(button(driver, containing: "Log Purchase"), "Log Purchase")
        let amount = driver.app.textFields["amountField"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10), "Quick Log's form should open filled in")
        XCTAssertTrue((amount.value as? String ?? "").contains("79.99"), "the form has \(amount.value ?? "nothing")")
        driver.expectText(containing: "$63.99")
        snap("2-calculator-form")
        driver.tap(id: "savePurchase")
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation over the tools")
        driver.expectText(containing: "saved $16")
        snap("3-calculator-saved")
        XCTAssertEqual(driver.taps, 2, "plus typing the amount")
        print("TAPS Calculator to a saved purchase, plus the amount: \(driver.taps)")
        driver.tap(driver.app.buttons["Done"].firstMatch, "Done")
        XCTAssertTrue(driver.tab("Map").waitForExistence(timeout: 10))
    }

    func testToolsFromSavings() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Savings")
        let row = button(driver, containing: "Passholder Tools")
        driver.scroll(to: row)
        driver.tap(row, "Passholder Tools")
        XCTAssertTrue(title(driver, "Passholder Tools").waitForExistence(timeout: 10))
        snap("4-tools")
        for (tool, name) in [("calendar", "Activity Calendar"), ("wallet", "Pass Wallet"), ("records", "Records & Trends"),
                             ("benefits", "Benefits"), ("nearby", "Discounts Near Me"), ("setup", "Display & Setup")] {
            let tile = driver.find("tool-\(tool)")
            driver.scroll(to: tile)
            driver.tap(tile, name)
            XCTAssertTrue(title(driver, name).waitForExistence(timeout: 15), name)
            snap("5-\(tool)")
            driver.tap(title(driver, name).buttons.firstMatch, "Back")
            XCTAssertTrue(title(driver, "Passholder Tools").waitForExistence(timeout: 10))
        }
    }

    func testFindAndFixAPurchase() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://tools/search")
        let field = driver.app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("creations")
        driver.expectText(containing: "Creations Shop")
        snap("6-search")
        let row = driver.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Creations Shop' AND label CONTAINS '$'")).firstMatch
        driver.scroll(to: row)
        driver.tap(row, "a purchase")
        // Its page first; Edit is in the entry's menu
        driver.tap(driver.app.buttons["Actions for Creations Shop"].firstMatch, "the purchase's menu")
        driver.tap(driver.app.buttons["Edit"].firstMatch, "Edit")
        XCTAssertTrue(driver.find("savePurchase").waitForExistence(timeout: 15), "the purchase should open to edit")
        driver.tap(driver.app.buttons["Cancel"].firstMatch, "Cancel")
        XCTAssertTrue(title(driver, "Purchase").waitForExistence(timeout: 10), "canceling goes back to the purchase")
    }

    func testPassPageFromTheWallet() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://tools/wallet")
        XCTAssertTrue(title(driver, "Pass Wallet").waitForExistence(timeout: 15))
        let manage = button(driver, containing: "Renew, Upgrade or Compare")
        driver.scroll(to: manage)
        driver.tap(manage, "Renew, Upgrade or Compare")
        XCTAssertTrue(driver.find("passCost").waitForExistence(timeout: 15), "the pass's own page should show, with the tools gone")
        XCTAssertFalse(title(driver, "Pass Wallet").exists)
    }

    func testLinksCloseTheToolsFirst() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://tools/calendar")
        XCTAssertTrue(title(driver, "Activity Calendar").waitForExistence(timeout: 15))
        driver.app.open(URL(string: "thrilltrack://bucketlist")!)
        XCTAssertTrue(driver.app.staticTexts.matching(NSPredicate(format: "identifier == 'pageTitle' AND label == 'Bucket List'")).firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(title(driver, "Activity Calendar").exists, "the tools are still on top")
        driver.app.open(URL(string: "thrilltrack://tools")!)
        XCTAssertTrue(title(driver, "Passholder Tools").waitForExistence(timeout: 15))
        driver.app.open(URL(string: "thrilltrack://log/dining")!)
        XCTAssertTrue(driver.app.textFields["amountField"].firstMatch.waitForExistence(timeout: 15))
    }

    /// The bar shows for a visit, and only for a visit
    func testDayBar() {
        let driver = AppDriver(.typical)
        driver.launch()
        XCTAssertFalse(driver.find("dayBar").exists, "no visit today yet")
        driver.openTab("Log")
        driver.tap(id: "quickLogVisit")
        // The map shows today's visit on its savings card instead
        driver.openTab("My Trips")
        XCTAssertTrue(driver.find("dayBar").waitForExistence(timeout: 10))
        for name in ["Bucket List", "Savings", "My Trips"] {
            driver.openTab(name)
            XCTAssertTrue(driver.find("dayBar").exists, name)
        }
        driver.tap(id: "dayBar")
        driver.expectText(containing: "Visit value")
        snap("7-day-bar")
        driver.tap(driver.app.buttons["Discount"].firstMatch, "Discount")
        XCTAssertTrue(title(driver, "Discount Calculator").waitForExistence(timeout: 10))
        driver.tap(driver.app.buttons["Done"].firstMatch, "Done")
        let end = driver.app.buttons["End Visit"].firstMatch
        for _ in 0..<4 where !end.isHittable { driver.app.buttons["Discount"].firstMatch.swipeLeft() }
        driver.tap(end, "End Visit")
        XCTAssertTrue(driver.find("dayBar").waitForNonExistence(timeout: 10), "ending the visit puts the bar away")
    }

    func testEverythingOpensWithNothingSaved() {
        let driver = AppDriver(.empty, pass: false)
        driver.launch()
        for (tool, name) in [("calendar", "Activity Calendar"), ("wallet", "Pass Wallet"), ("records", "Records & Trends")] {
            driver.app.open(URL(string: "thrilltrack://tools/\(tool)")!)
            XCTAssertTrue(title(driver, name).waitForExistence(timeout: 15), name)
            snap("8-empty-\(tool)")
        }
    }

    /// Apple's automatic checks. Printed rather than failed, like the app's own audit.
    func testAccessibilityAudit() throws {
        let driver = AppDriver(.typical)
        driver.launch()
        for (tool, name) in [("calculator", "Discount Calculator"), ("calendar", "Activity Calendar"), ("wallet", "Pass Wallet"),
                             ("records", "Records & Trends"), ("benefits", "Benefits")] {
            driver.app.open(URL(string: "thrilltrack://tools/\(tool)")!)
            XCTAssertTrue(title(driver, name).waitForExistence(timeout: 15), name)
            print("AUDIT SCREEN \(name)")
            try driver.app.performAccessibilityAudit { issue in
                print("AUDIT \(issue.auditType.rawValue) \(issue.compactDescription) — \(issue.element?.label ?? "no element") [\(issue.element?.identifier ?? "")]")
                return true
            }
        }
    }
}
