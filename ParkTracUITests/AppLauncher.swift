import XCTest

/// Starts the app with made-up records (`DemoData`) and counts taps, so the tests can say how many
/// a job takes.
@MainActor
final class AppDriver {
    enum Records: String { case empty, typical, large }

    let app = XCUIApplication()
    private(set) var taps = 0

    init(_ records: Records, pass: Bool = true, dark: Bool = false, textSize: String? = nil, resort: String = "Walt Disney World", extra: [String] = []) {
        var arguments = ["-demoData", records.rawValue, "-hasCompletedOnboarding", "YES", "-selectedResortRaw", resort,
                         "-appearance", dark ? "Dark" : "Light", "-askResortOnLaunch", "NO"]
        if pass {
            arguments += ["-disneyPassTier", "Sorcerer Pass", "-disneyPassCost", "1099",
                          "-disneyPassExpiry", String(Int(Date.now.addingTimeInterval(200 * 86_400).timeIntervalSince1970))]
        }
        if let textSize { arguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launchArguments = arguments + extra
    }

    func launch(link: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        app.launch()
        // The first launch on a simulator that has only just started is slow
        XCTAssertTrue(tab("Map").waitForExistence(timeout: 120), "the tab bar never appeared", file: file, line: line)
        // Just after installing, the system sometimes starts the app itself, without these arguments,
        // and the test gets that copy: it asks a new guest's questions. Start ours.
        if app.staticTexts["Who's in your party?"].exists {
            app.terminate()
            app.launch()
            XCTAssertTrue(tab("Map").waitForExistence(timeout: 60), "the tab bar never appeared", file: file, line: line)
        }
        if let link { app.open(URL(string: link)!) }
    }

    /// A tab bar button, or its place in the iPad's bar
    func tab(_ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name]
        return inBar.exists ? inBar : app.buttons[name].firstMatch
    }

    func find(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func tap(_ element: XCUIElement, _ name: String = "", timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        guard element.waitForExistence(timeout: timeout) else {
            XCTFail("Couldn't find \(name.isEmpty ? element.description : name)", file: file, line: line)
            return
        }
        element.tap()
        taps += 1
    }

    func tap(id: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        tap(find(id), id, timeout: timeout, file: file, line: line)
    }

    func openTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(tab(name), name, file: file, line: line)
        if name == "Map" { answerLocationQuestion() }
    }

    /// The map asks for location the first time. It isn't part of the job, so it isn't counted.
    func answerLocationQuestion() {
        let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard question.waitForExistence(timeout: 5) else { return }
        // The button's apostrophe is a curly one
        question.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch.tap()
    }

    func resetCount() { taps = 0 }

    func scroll(to element: XCUIElement, tries: Int = 8) {
        for _ in 0..<tries where !isInReach(element) { app.swipeUp(velocity: .slow) }
    }

    /// The tab bar floats over the page, and what's under it still counts as hittable here: a tap
    /// would land on a tab instead
    private func isInReach(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let bar = tab("Map")
        return !(bar.exists && bar.isHittable) || element.frame.midY < bar.frame.minY - 8
    }

    func expectText(containing text: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let match = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout), "No \"\(text)\" on screen", file: file, line: line)
    }
}
