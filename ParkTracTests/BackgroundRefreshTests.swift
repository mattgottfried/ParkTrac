import XCTest
@testable import ParkTrac

/// Background refresh: iOS hears "done" exactly once, a cancelled run asks for nothing more, and
/// what went wrong is kept.
@MainActor
final class BackgroundRefreshTests: XCTestCase {

    private struct Offline: Error {}

    /// What a run did, in order
    private final class Log {
        var parkLists: [ParkGroup] = []
        var recorded: [[String]] = []
        var checked: [ParkGroup] = []
        var finished = 0
    }
    /// Live-data requests come from several tasks at once
    private actor Requests {
        private(set) var parks: [String] = []
        func add(_ park: String) { parks.append(park) }
    }

    /// Noon in Orlando
    private let noon = Date(timeIntervalSince1970: 1_800_032_400)

    private func park(_ id: String) -> ParkEntity {
        ParkEntity(id: id, name: id, entityType: "PARK", location: nil)
    }
    nonisolated private static func ride(_ park: ParkEntity) -> DisplayRide {
        DisplayRide(live: LiveDataEntry(id: "ride-\(park.id)", name: "Ride", entityType: "ATTRACTION", status: "OPERATING",
                                        queue: nil, showtimes: nil), parkId: park.id, location: nil)
    }

    private func run(_ log: Log, requests: Requests = Requests(), failingParks: Set<String> = [],
                     failingResorts: Set<ParkGroup> = [], saves: Bool = true,
                     onRecord: @escaping @MainActor () -> Void = {}) -> BackgroundRefreshRun {
        BackgroundRefreshRun(
            parks: { resort in
                log.parkLists.append(resort)
                if failingResorts.contains(resort) { throw Offline() }
                return [self.park("\(resort.apiSlug)-1"), self.park("\(resort.apiSlug)-2")]
            },
            rides: { park in
                await requests.add(park.id)
                if failingParks.contains(park.id) { throw Offline() }
                return [Self.ride(park)]
            },
            record: { log.recorded.append($0.map(\.id).sorted()); onRecord(); return saves },
            check: { resort, _, _ in log.checked.append(resort) },
            finish: { log.finished += 1 })
    }

    // MARK: Results

    func testAGoodRunCoversEveryResort() async {
        let log = Log()
        let outcome = await run(log)(now: noon)
        XCTAssertEqual(log.parkLists, ParkGroup.allCases)
        XCTAssertEqual(log.recorded.count, ParkGroup.allCases.count)
        XCTAssertEqual(log.checked, ParkGroup.allCases)
        XCTAssertEqual(log.finished, 1)
        XCTAssertEqual(outcome.parksLoaded, ParkGroup.allCases.count * 2)
        XCTAssertEqual(outcome.parksFailed, 0)
        XCTAssertTrue(outcome.isSuccess)
    }

    func testFailuresAreCountedAndTheRestStillRuns() async {
        let log = Log()
        let outcome = await run(log, failingParks: ["\(ParkGroup.disney.apiSlug)-1"], failingResorts: [.universal])(now: noon)
        XCTAssertEqual(outcome.parksFailed, 1)
        XCTAssertEqual(outcome.resortsFailed, 1)
        XCTAssertEqual(outcome.parksLoaded, 3)
        XCTAssertEqual(log.checked, [.disney, .seaworld])
        XCTAssertTrue(outcome.isSuccess, "most waits came in")
    }

    func testOfflineIsAFailure() async {
        let log = Log()
        let outcome = await run(log, failingResorts: Set(ParkGroup.allCases))(now: noon)
        XCTAssertFalse(outcome.isSuccess)
        XCTAssertEqual(outcome.resortsFailed, ParkGroup.allCases.count)
        XCTAssertEqual(log.recorded, [])
        XCTAssertEqual(log.finished, 1, "turning alerts off is still tried")
    }

    func testWaitsThatCantBeSavedAreAFailureButAlertsStillGoOut() async {
        let log = Log()
        let outcome = await run(log, saves: false)(now: noon)
        XCTAssertTrue(outcome.waitsNotSaved)
        XCTAssertFalse(outcome.isSuccess)
        XCTAssertEqual(log.checked, ParkGroup.allCases)
    }

    // MARK: Cancelling

    func testNothingIsRequestedAfterCancelling() async {
        let log = Log(), requests = Requests()
        let box = TaskBox()
        // Time runs out while the first resort's waits are being saved
        let refresh = run(log, requests: requests, onRecord: { box.task?.cancel() })
        let task = Task { await refresh(now: noon) }
        box.task = task
        let outcome = await task.value
        XCTAssertEqual(log.parkLists, [.disney])
        let asked = await requests.parks.count
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(log.recorded.count, 1, "what had arrived is kept")
        XCTAssertEqual(log.checked, [])
        XCTAssertEqual(log.finished, 0)
        XCTAssertTrue(outcome.wasCutShort)
        XCTAssertFalse(outcome.isSuccess)
    }
    private final class TaskBox { var task: Task<BackgroundRefreshOutcome, Never>? }

    func testCancelledBeforeItStarts() async {
        let log = Log()
        let refresh = run(log)
        let task = Task { await refresh(now: noon) }
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(log.parkLists, [])
        XCTAssertTrue(outcome.wasCutShort)
    }

    // MARK: Telling iOS

    func testDoneIsSaidOnceFromManyThreads() {
        let lock = NSLock()
        var calls = 0
        let complete = CompleteOnce { _ in lock.lock(); calls += 1; lock.unlock() }
        DispatchQueue.concurrentPerform(iterations: 200) { complete(success: $0.isMultiple(of: 2)) }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(complete(success: true))
    }

    /// Time running out wins: the work ending afterwards changes nothing.
    func testTheFirstAnswerCounts() {
        var answers: [Bool] = []
        let complete = CompleteOnce { answers.append($0) }
        XCTAssertTrue(complete(success: false))
        XCTAssertFalse(complete(success: true))
        XCTAssertEqual(answers, [false])
    }

    // MARK: Less to load

    func testWaitsArentLoadedWhileEveryParkIsShut() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ParkGroup.disney.timeZone
        func at(_ hour: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: hour, minute: 30)))
        }
        let closed = try (0..<24).filter { BackgroundRefreshRun.parksAreClosed(at: try at($0)) }
        XCTAssertEqual(closed, [3, 4, 5])

        let log = Log()
        let outcome = await run(log)(now: try at(4))
        XCTAssertEqual(log.parkLists, [])
        XCTAssertEqual(log.finished, 1, "alerts still sync, and Epic Universe days are still checked")
        XCTAssertTrue(outcome.isSuccess)
    }

    func testTheLastRunIsKept() throws {
        let suite = "BackgroundRefreshTests"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertNil(BackgroundRefreshOutcome.last(defaults: defaults))
        let outcome = BackgroundRefreshOutcome(startedAt: noon, finishedAt: noon, parksLoaded: 9, parksFailed: 2, wasCutShort: true)
        outcome.save(defaults: defaults)
        XCTAssertEqual(BackgroundRefreshOutcome.last(defaults: defaults), outcome)
        XCTAssertTrue(outcome.summary.contains("9 parks loaded, 2 parks failed, cut short"))
    }
}
