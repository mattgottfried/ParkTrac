import XCTest
@testable import ParkTrac

/// The shortcuts that keep scrolling and tab switches smooth must give the same answers as the
/// slower code they replaced.
final class SpeedTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Ride lookups

    /// The table scan `RideNameIndex` replaced
    private func scan(_ name: String, _ table: [String: RideInfo]) -> RideInfo? {
        if let exact = table[name] { return exact }
        let key = RideMetadata.normalize(name)
        guard !key.isEmpty else { return nil }
        let entries = table.sorted { $0.key < $1.key }.map { (key: RideMetadata.normalize($0.key), info: $0.value) }
        if let match = entries.first(where: { $0.key == key }) { return match.info }
        return entries.filter { $0.key.count >= 10 && key.contains($0.key) }
            .max { a, b in a.key.count == b.key.count ? a.key > b.key : a.key.count < b.key.count }?.info
    }

    func testRideNameIndexMatchesAPlainScan() {
        for table in [rideMetadata, seaWorldRideMetadata] {
            let index = RideNameIndex(table)
            let names = table.keys.sorted().enumerated().filter { $0.offset % 6 == 0 }.map(\.element)
            for name in names.flatMap({ [$0, $0 + "®", "The \($0) - Presented by Someone"] }) + ["", "®", "No Such Ride"] {
                let (found, expected) = (index.info(for: name), scan(name, table))
                XCTAssertEqual(found?.heightInches, expected?.heightInches, name)
                XCTAssertEqual(found?.type, expected?.type, name)
                XCTAssertEqual(found == nil, expected == nil, name)
            }
        }
    }

    func testRideLookupRepeatsItsAnswer() {
        for name in ["Space Mountain", "Expedition Everest - Legend of the Forbidden Mountain", "No Such Ride"] {
            let first = RideMetadata.info(for: name, resort: .disney)
            XCTAssertEqual(first?.heightInches, RideMetadata.info(for: name, resort: .disney)?.heightInches)
        }
        // The same name at another resort is a separate question
        XCTAssertNotNil(RideMetadata.info(for: "Mako", resort: .seaworld))
        XCTAssertNil(RideMetadata.info(for: "Mako", resort: .disney))
    }

    func testLookupMemoWorksOutEachKeyOnce() {
        let memo = LookupMemo<Int?>()
        var runs = 0
        for _ in 0..<3 {
            XCTAssertNil(memo.value(for: "a") { runs += 1; return nil })
            XCTAssertEqual(memo.value(for: "b") { runs += 1; return 2 }, 2)
        }
        XCTAssertEqual(runs, 2)   // "nothing found" is remembered too
    }

    // MARK: Dates

    func testAPIDatesWithAndWithoutFractions() {
        for _ in 0..<2 {   // the second time is remembered
            XCTAssertEqual(APIDate.parse("2026-12-01T08:00:00-05:00"), at(12, 1, 8))
            XCTAssertEqual(APIDate.parse("2026-12-01T13:00:00.000Z"), at(12, 1, 8))
            XCTAssertNil(APIDate.parse("soon"))
            XCTAssertNil(APIDate.parse(nil))
        }
    }

    func testDayStringKeepsEachTimeZoneApart() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let evening = at(12, 1, 20)
        for _ in 0..<2 {
            XCTAssertEqual(WaitTimesViewModel.dayString(evening, in: calendar.timeZone), "2026-12-01")
            XCTAssertEqual(WaitTimesViewModel.dayString(evening, in: tokyo), "2026-12-02")
        }
    }

    // MARK: Recorded waits

    func testWaitHistoryKeepsWhatIsAskedFor() {
        var history = WaitHistory()
        history.add(rideId: "a", date: at(12, 1), wait: 40, status: "OPERATING")
        history.add(rideId: "a", date: at(12, 3), wait: 55, status: "DOWN")
        history.add(rideId: "a", date: at(12, 4), wait: nil, status: "CLOSED")   // no wait: only moves `newest`
        history.add(rideId: "b", date: at(12, 2), wait: 10, status: "")          // older rows had no status
        XCTAssertEqual(history.newest, at(12, 4))

        XCTAssertEqual(history.samples(for: ["a"], since: at(11, 1))["a"]?.map(\.wait), [40, 55])
        XCTAssertEqual(history.samples(for: ["a"], since: at(12, 2))["a"]?.map(\.wait), [55])
        XCTAssertEqual(history.samples(for: ["a", "b"], since: at(11, 1), operatingOnly: true).mapValues { $0.map(\.wait) },
                       ["a": [40], "b": [10]])
        XCTAssertTrue(history.samples(for: ["c"], since: at(11, 1)).isEmpty)

        history.trim(before: at(12, 3))
        XCTAssertEqual(history.byRide.mapValues(\.count), ["a": 1])
    }

    func testSameWeekdayWindowsCoverTwoHoursEitherSide() {
        let windows = WaitHistory.sameWeekdayWindows(now: at(12, 16, 14, 20), days: 14, calendar: calendar)
        XCTAssertEqual(windows, [16, 9, 2].map { DateInterval(start: at(12, $0, 12), end: at(12, $0, 17)) })
    }

    func testSameWeekdayWindowsStayInsideTheDay() {
        let late = WaitHistory.sameWeekdayWindows(now: at(12, 16, 23), days: 0, calendar: calendar)
        XCTAssertEqual(late, [DateInterval(start: at(12, 16, 21), end: at(12, 17, 0))])
        let early = WaitHistory.sameWeekdayWindows(now: at(12, 16, 1), days: 0, calendar: calendar)
        XCTAssertEqual(early, [DateInterval(start: at(12, 16, 0), end: at(12, 16, 4))])
    }

    func testEvaluateJudgesEveryRideAtOnce() {
        let rides = [GoodTimeToRide.Input(rideId: "deal", wait: 20, community: 60),
                     GoodTimeToRide.Input(rideId: "busy", wait: 60, community: 60),
                     GoodTimeToRide.Input(rideId: "unknown", wait: 5, community: nil)]
        let result = GoodTimeToRide.evaluate(rides, history: [:], now: at(12, 1), calendar: calendar)
        XCTAssertEqual(Set(result.deals.keys), ["deal"])
        XCTAssertEqual(result.usuals.mapValues(\.minutes), ["deal": 60, "busy": 60])
    }

    func testParkComparisonUsesOwnHistoryOnceThereIsEnough() throws {
        let change = try XCTUnwrap(WaitTimePredictionService.parkComparison(
            parkName: "Nowhere", currentAvgWait: 45, history: (average: 30, count: 10), currentHour: 12))
        XCTAssertEqual(change, 50, accuracy: 0.001)
    }

    // MARK: Trips, lists and pins

    func testLatestTripLogsMatchesGrouping() {
        // Newest first: a trip of Dec 1, 2 and 5 (rest days between), then one from November
        let days = [(12, 5), (12, 5), (12, 2), (12, 1), (11, 20), (11, 19)]
        let logs = days.enumerated().map { index, day in
            let log = RideLog(rideId: "\(index)", rideName: "Ride \(index)", parkId: "p", parkName: "Park",
                              resort: "Walt Disney World")
            log.riddenAt = at(day.0, day.1, 20 - index)
            return log
        }
        for gap in 0...20 {
            let visits = Dictionary(grouping: logs) { calendar.startOfDay(for: $0.riddenAt) }
                .map { VisitDay(id: $0.key, resort: "Walt Disney World", entries: $0.value) }
            let grouped = VisitTripGrouper.group(visits, maxGapDays: gap, calendar: calendar).last?.days.flatMap(\.entries)
            let latest = VisitTripGrouper.latestTripLogs(newestFirst: logs, maxGapDays: gap, calendar: calendar)
            XCTAssertEqual(Set(latest.map(\.rideId)), Set((grouped ?? []).map(\.rideId)), "gap \(gap)")
        }
        XCTAssertTrue(VisitTripGrouper.latestTripLogs(newestFirst: [], calendar: calendar).isEmpty)
    }

    func testVisitedCounts() {
        let items = [("Table", true), ("Table", false), ("Quick", false)]
        XCTAssertEqual(VisitedCount.of(items, isVisited: \.1), VisitedCount(visited: 1, total: 3))
        XCTAssertEqual(VisitedCount.byGroup(items, group: \.0, isVisited: \.1),
                       ["Table": VisitedCount(visited: 1, total: 2), "Quick": VisitedCount(visited: 0, total: 1)])
        XCTAssertEqual(VisitedCount.of([(String, Bool)](), isVisited: \.1), VisitedCount())
    }

    func testSortedByKeyReadsEachKeyOnce() {
        var reads = 0
        let sorted = [3, 1, 2].sorted(byKey: { reads += 1; return $0 }, >)
        XCTAssertEqual(sorted, [3, 2, 1])
        XCTAssertEqual(reads, 3)
    }

    func testPinOnlyChangesWhenItLooksDifferent() {
        func pin(_ status: String) -> RidePinContent {
            RidePinContent(DisplayRide(catalogId: "1", name: "Ride", parkId: "p", location: nil, status: status))
        }
        XCTAssertEqual(pin("CLOSED"), pin("CLOSED"))
        XCTAssertNotEqual(pin("CLOSED"), pin("DOWN"))
        XCTAssertEqual(pin("DOWN").tint, .down)
        XCTAssertEqual(pin("CLOSED").tint, .closed)
    }
}
