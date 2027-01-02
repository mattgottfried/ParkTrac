import XCTest

/// The everyday passholder jobs, tapped through on a simulator with made-up records.
@MainActor
final class PassholderFlowTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func report(_ job: String, _ taps: Int) {
        XCTContext.runActivity(named: "\(job): \(taps) taps") { _ in }
        print("TAPS \(job): \(taps)")
    }

    func testLogAVisitInTwoTaps() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "quickLogVisit")
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        XCTAssertEqual(driver.taps, 2)
        report("Log a visit from any tab", driver.taps)
        // Logged once: the card now offers a second park instead
        XCTAssertFalse(driver.find("quickLogVisit").exists)
    }

    func testLogAVisitThenUndo() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "quickLogVisit")
        XCTAssertEqual(driver.taps, 2)
        report("Log a visit, then undo", driver.taps)
        driver.tap(id: "undoSave")
        driver.openTab("Log")
        XCTAssertTrue(driver.find("quickLogVisit").waitForExistence(timeout: 10), "undo should offer the visit again")
    }

    /// Found by tapping, without a link: the visit just logged is in Activity, under Today
    func testAVisitJustLoggedIsInActivity() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "quickLogVisit")
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        driver.openTab("My Trips")
        let row = driver.find("openActivity")
        driver.scroll(to: row)
        driver.tap(row, "Activity")
        XCTAssertTrue(driver.app.navigationBars["Activity"].waitForExistence(timeout: 10))
        driver.expectText(containing: "Today")
    }

    /// Cancel closes Log from a form opened inside it; Back goes to the menu
    func testAFormInsideLogHasBackAndCancel() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "log-visit")
        XCTAssertTrue(driver.app.navigationBars["Park Visit"].waitForExistence(timeout: 10))
        driver.app.navigationBars["Park Visit"].buttons["Log"].firstMatch.tap()
        driver.tap(id: "log-dining")
        driver.tap(id: "cancelLog")
        XCTAssertTrue(driver.find("parkMenu").waitForExistence(timeout: 10), "Cancel goes back to where you were")
    }

    func testLogAPurchase() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "log-merchandise")
        let amount = driver.app.textFields["amountField"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        XCTAssertTrue(driver.app.keyboards.firstMatch.waitForExistence(timeout: 10), "the keypad should already be up")
        amount.typeText("40")
        driver.tap(id: "savePurchase")
        XCTAssertTrue(driver.find("savedToast").waitForExistence(timeout: 10), "no confirmation")
        driver.expectText(containing: "saved $10")   // 20% off $50 is $40
        XCTAssertEqual(driver.taps, 3, "plus typing the amount")
        report("Log a merchandise purchase, plus the amount", driver.taps)
    }

    /// Most Disney meals have no discount, so a restaurant or a percentage has to be picked
    func testLogDiningWithADiscount() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "log-dining")
        let amount = driver.app.textFields["amountField"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.typeText("45")
        driver.tap(driver.app.buttons["10%"].firstMatch, "10% chip")
        driver.tap(id: "savePurchase")
        driver.expectText(containing: "saved $5")
        XCTAssertEqual(driver.taps, 4, "plus typing the amount")
        report("Log a dining purchase with a discount, plus the amount", driver.taps)
    }

    /// Choosing the restaurant fills in its discount, and Save is still there to tap afterwards
    func testChoosingAPlaceKeepsSaveInReach() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Log")
        driver.tap(id: "log-dining")
        let amount = driver.app.textFields["amountField"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.typeText("80")
        driver.app.swipeUp(velocity: .slow)
        driver.tap(id: "choosePlace")
        let search = driver.app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("yak")
        driver.tap(driver.app.buttons["Yak & Yeti™ Restaurant"].firstMatch, "Yak & Yeti")
        let save = driver.find("savePurchase")
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        let keyboard = driver.app.keyboards.firstMatch
        XCTAssertFalse(keyboard.exists && keyboard.frame.intersects(save.frame), "the keypad covers Save")
        driver.tap(save, "Save")
        driver.expectText(containing: "saved $8.89")
    }

    func testLogDoesNotLoseYourPlace() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Savings")
        driver.tap(id: "openPasses")
        XCTAssertTrue(driver.app.navigationBars["Passes"].waitForExistence(timeout: 10))
        driver.openTab("Log")
        driver.tap(id: "cancelLog")
        XCTAssertTrue(driver.app.navigationBars["Passes"].waitForExistence(timeout: 10), "Log replaced the screen underneath")
        // And across tabs
        driver.openTab("Map")
        driver.openTab("Savings")
        XCTAssertTrue(driver.app.navigationBars["Passes"].waitForExistence(timeout: 10))
    }

    func testSavingsOpensToWhatIsBehindIt() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Savings")
        XCTAssertTrue(driver.find("savingsPeriod").waitForExistence(timeout: 10))
        driver.tap(id: "savingsTotal")
        driver.expectText(containing: "EPCOT")
    }

    func testEditAndDeleteAPurchase() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://activity")
        XCTAssertTrue(driver.app.navigationBars["Activity"].waitForExistence(timeout: 15))
        let row = driver.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Creations Shop'")).firstMatch
        driver.scroll(to: row)
        driver.tap(row, "a purchase")
        driver.tap(id: "editEntry")
        let amount = driver.app.textFields["amountField"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "80")
        driver.tap(id: "savePurchase")
        driver.expectText(containing: "Purchase updated")
        let delete = driver.find("deleteEntry")
        driver.scroll(to: delete)
        driver.tap(delete, "Delete")
        XCTAssertTrue(driver.app.navigationBars["Activity"].waitForExistence(timeout: 10), "deleting goes back to the list")
        XCTAssertTrue(driver.app.buttons["Undo"].waitForExistence(timeout: 10))
    }

    func testEachPersonHasTheirOwnPass() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://passes")
        driver.tap(id: "pass-Walt Disney World-guest:Sam")
        XCTAssertTrue(driver.find("passCost").waitForExistence(timeout: 10))
    }

    func testWithoutAPassTheMapStillWorks() {
        let driver = AppDriver(.empty, pass: false)
        driver.launch()
        XCTAssertTrue(driver.find("parkMenu").waitForExistence(timeout: 15))
        driver.openTab("Log")
        driver.tap(id: "log-dining")
        XCTAssertTrue(driver.app.textFields["amountField"].firstMatch.waitForExistence(timeout: 10))
    }

    func testLinksOpenTheRightPlace() {
        let driver = AppDriver(.typical)
        driver.launch(link: "thrilltrack://log/dining")
        XCTAssertTrue(driver.app.textFields["amountField"].firstMatch.waitForExistence(timeout: 15))
        driver.tap(id: "cancelLog")
        driver.app.open(URL(string: "thrilltrack://bucketlist")!)
        XCTAssertTrue(driver.app.staticTexts.matching(NSPredicate(format: "identifier == 'pageTitle' AND label == 'Bucket List'")).firstMatch.waitForExistence(timeout: 15))
    }

    /// Yesterday's dinner: rate it, and it's ticked off and not asked about again
    func testRatingAMeal() {
        let driver = AppDriver(.typical)
        driver.launch()
        driver.openTab("Bucket List")
        XCTAssertTrue(driver.find("mealReminder").waitForExistence(timeout: 20))
        let rate = driver.app.buttons["Rate Garden Grill Restaurant"].firstMatch
        keep(driver, "meal-card")
        driver.tap(rate, "Rate It")
        XCTAssertTrue(driver.find("saveMeal").waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        keep(driver, "meal-sheet")
        driver.tap(id: "saveMeal")
        XCTAssertTrue(rate.waitForNonExistence(timeout: 10), "ticked off, so it isn't asked about again")
    }

    private func keep(_ driver: AppDriver, _ name: String) {
        let picture = XCTAttachment(screenshot: driver.app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testSettingsIsOneTapFromEveryTab() {
        let driver = AppDriver(.typical)
        driver.launch()
        for name in ["Map", "Bucket List", "Savings", "My Trips"] {
            driver.openTab(name)
            driver.tap(driver.app.buttons["profileButton"].firstMatch, "profile button on \(name)")
            XCTAssertTrue(driver.app.staticTexts.matching(NSPredicate(format: "identifier == 'pageTitle' AND label == 'Settings'")).firstMatch.waitForExistence(timeout: 10), name)
            driver.tap(driver.app.buttons["Close"].firstMatch, "Close")
        }
    }

    /// Nearly three years of records: 400 visits and 2,400 purchases
    func testLargeHistoryOpens() {
        let driver = AppDriver(.large)
        driver.launch()
        XCTAssertTrue(driver.find("parkMenu").waitForExistence(timeout: 20))
        let start = Date()
        driver.openTab("Savings")
        XCTAssertTrue(driver.find("savingsTotal").waitForExistence(timeout: 15))
        print("TIME Savings with a large history: \(Date().timeIntervalSince(start)) s, including the test's own waiting")
        // By tapping: a link would start the app over, and the time would be mostly making up records
        driver.openTab("My Trips")
        let row = driver.app.buttons["openActivity"].firstMatch
        driver.scroll(to: row)
        let again = Date()
        driver.tap(row, "Activity")
        XCTAssertTrue(driver.app.navigationBars["Activity"].waitForExistence(timeout: 15))
        print("TIME Activity with a large history: \(Date().timeIntervalSince(again)) s, including the test's own waiting")
    }
}
