import XCTest
import SwiftData
@testable import ParkTrac

/// A wait or a breakdown only counts as recorded once it's saved.
@MainActor
final class WaitTimeRecorderTests: XCTestCase {

    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var recorder: WaitTimeRecorder!
    private let suite = "WaitTimeRecorderTests"
    private let start = Date(timeIntervalSince1970: 1_800_025_200)
    private let diskFull = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)

    override func setUp() async throws {
        container = try makeTestContainer()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        recorder = WaitTimeRecorder(defaults: defaults)
    }

    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func ride(_ status: String, wait: Int? = nil) -> RideReading {
        RideReading(rideId: "tron", rideName: "TRON", parkId: "mk", status: status, waitMinutes: wait)
    }

    @discardableResult
    private func record(_ status: String, minute: Double, wait: Int? = nil) -> Bool {
        recorder.record([ride(status, wait: wait)], container: container, now: at(minute))
    }
    private func recordFailing(_ status: String, minute: Double) {
        RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertFalse(record(status, minute: minute))
        }
    }

    private func snapshots() throws -> [Date] {
        try ModelContext(container).fetch(FetchDescriptor<WaitTimeRecord>()).map(\.recordedAt).sorted()
    }
    private func downtimes() throws -> [[Date?]] {
        try ModelContext(container).fetch(FetchDescriptor<DowntimeRecord>())
            .sorted { $0.downStart < $1.downStart }.map { [$0.downStart, $0.downEnd] }
    }
    private var savedStatus: String? { defaults.string(forKey: WaitTimeRecorder.statusKey("tron")) }

    // MARK: Down and back

    func testDownThenBack() throws {
        record("OPERATING", minute: 0, wait: 40)
        XCTAssertEqual(try downtimes(), [])
        record("DOWN", minute: 1)
        record("DOWN", minute: 2)
        XCTAssertEqual(try downtimes(), [[at(1), nil]])
        XCTAssertEqual(savedStatus, "DOWN")
        record("OPERATING", minute: 31, wait: 15)
        record("OPERATING", minute: 32, wait: 15)
        XCTAssertEqual(try downtimes(), [[at(1), at(31)]])
        XCTAssertEqual(savedStatus, "OPERATING")
    }

    func testDownAgainIsASecondBreakdown() throws {
        for (minute, status) in [(0.0, "DOWN"), (10, "OPERATING"), (20, "DOWN"), (45, "OPERATING")] {
            record(status, minute: minute)
        }
        XCTAssertEqual(try downtimes(), [[at(0), at(10)], [at(20), at(45)]])
    }

    /// Closing isn't being fixed: the ride stays down until it's seen running.
    func testClosedNeitherStartsNorEndsABreakdown() throws {
        func refresh(_ status: String, minute: Double) {
            let entry = LiveDataEntry(id: "tron", name: "TRON", entityType: "ATTRACTION", status: status, queue: nil, showtimes: nil)
            recorder.record(rides: [DisplayRide(live: entry, parkId: "mk", location: nil)], context: container.mainContext, now: at(minute))
        }
        refresh("CLOSED", minute: 0)
        XCTAssertEqual(try snapshots(), [])
        XCTAssertNil(savedStatus)
        refresh("DOWN", minute: 10)
        refresh("CLOSED", minute: 20)
        XCTAssertEqual(try downtimes(), [[at(10), nil]])
        XCTAssertEqual(savedStatus, "DOWN")
        refresh("DOWN", minute: 30)
        refresh("OPERATING", minute: 40)
        XCTAssertEqual(try downtimes(), [[at(10), at(40)]])
        refresh("CLOSED", minute: 50)
        XCTAssertEqual(try downtimes().count, 1)
    }

    /// The app and a background refresh take turns: the status is shared, so nothing is opened twice.
    func testAnotherLaunchCarriesOn() throws {
        record("DOWN", minute: 0)
        recorder = WaitTimeRecorder(defaults: defaults)
        record("DOWN", minute: 5)
        record("OPERATING", minute: 12)
        XCTAssertEqual(try downtimes(), [[at(0), at(12)]])
    }

    /// The app quit after the save but before the status was noted.
    func testABreakdownThatsAlreadyOpenIsntOpenedTwice() throws {
        record("DOWN", minute: 0)
        defaults.removeObject(forKey: WaitTimeRecorder.statusKey("tron"))
        record("DOWN", minute: 5)
        XCTAssertEqual(try downtimes(), [[at(0), nil]])
    }

    // MARK: Snapshots

    func testOneSnapshotPerTenMinutes() throws {
        for minute in [0.0, 1, 9, 10, 15, 20] { record("OPERATING", minute: minute, wait: 30) }
        XCTAssertEqual(try snapshots(), [at(0), at(10), at(20)])
    }

    func testASnapshotThatWasntSavedIsTakenAgainStraightAway() throws {
        recordFailing("OPERATING", minute: 0)
        XCTAssertEqual(try snapshots(), [])
        XCTAssertNil(savedStatus)
        XCTAssertTrue(record("OPERATING", minute: 1, wait: 30))
        XCTAssertEqual(try snapshots(), [at(1)])
    }

    // MARK: Failed saves

    func testABreakdownSurvivesFailedSavesWithItsOwnTimes() throws {
        record("OPERATING", minute: 0)
        recordFailing("DOWN", minute: 1)
        XCTAssertEqual(savedStatus, "OPERATING", "not noted until it's saved")
        recordFailing("DOWN", minute: 2)
        XCTAssertEqual(recorder.unsavedChanges.count, 1)
        record("DOWN", minute: 3)
        XCTAssertEqual(try downtimes(), [[at(1), nil]])
        XCTAssertEqual(savedStatus, "DOWN")
        XCTAssertEqual(recorder.unsavedChanges, [])
    }

    func testDownAndBackWhileNothingCouldBeSaved() throws {
        recordFailing("DOWN", minute: 1)
        recordFailing("OPERATING", minute: 21)
        recordFailing("DOWN", minute: 30)
        XCTAssertEqual(try downtimes(), [])
        record("DOWN", minute: 31)
        XCTAssertEqual(try downtimes(), [[at(1), at(21)], [at(30), nil]])
        record("OPERATING", minute: 50)
        XCTAssertEqual(try downtimes(), [[at(1), at(21)], [at(30), at(50)]])
    }

    func testComingBackSurvivesAFailedSave() throws {
        record("DOWN", minute: 0)
        recordFailing("OPERATING", minute: 25)
        XCTAssertEqual(savedStatus, "DOWN")
        record("OPERATING", minute: 26)
        XCTAssertEqual(try downtimes(), [[at(0), at(25)]])
    }

    /// Recording has a context of its own, so it never saves or undoes what you're editing.
    func testYourUnsavedChangesAreLeftAlone() throws {
        let context = container.mainContext
        context.autosaveEnabled = false
        context.insert(PlanItem(title: "Not saved yet"))
        record("DOWN", minute: 0)
        recordFailing("OPERATING", minute: 1)
        XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<PlanItem>()), 0)
    }

    // MARK: Clearing old records

    private let day = 86_400.0

    /// Waits from 91 and 89 days ago. Breakdowns that ended 95 and 50 days ago, one that started
    /// before the cutoff and ended after it, and two still open, from 2 days and 12 hours ago.
    private func addOldRecords() throws {
        func wait(_ daysAgo: Double) -> WaitTimeRecord {
            WaitTimeRecord(rideId: "r", rideName: "R", parkId: "p", recordedAt: start.addingTimeInterval(-daysAgo * day),
                           waitMinutes: 10, status: "OPERATING")
        }
        func down(_ daysAgo: Double, lasting hours: Double?) -> DowntimeRecord {
            let record = DowntimeRecord(rideId: "r", rideName: "R", parkId: "p", downStart: start.addingTimeInterval(-daysAgo * day))
            record.downEnd = hours.map { record.downStart.addingTimeInterval($0 * 3600) }
            return record
        }
        try ModelContext(container).insertAndSave([
            wait(91), wait(89), down(95, lasting: 1), down(91, lasting: 48), down(50, lasting: 1),
            down(2, lasting: nil), down(0.5, lasting: nil)])
    }

    private func checkOnlyOldRecordsAreGone() throws {
        XCTAssertEqual(try snapshots(), [start.addingTimeInterval(-89 * day)])
        XCTAssertEqual(try downtimes().map { $0[0] }, [91, 50, 0.5].map { start.addingTimeInterval(-$0 * day) })
    }

    /// Called directly, so an error it throws is shown. In the background it's only logged.
    func testClearingOldRecordsThrowsNothing() throws {
        try addOldRecords()
        try WaitTimeRecorder.prune(now: start, context: ModelContext(container))
        try checkOnlyOldRecordsAreGone()
    }

    func testOldRecordsAreClearedOnceTheSaveWorks() async throws {
        try addOldRecords()

        try await RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertThrowsError(try WaitTimeRecorder.prune(now: start, context: ModelContext(container)))
        }
        XCTAssertEqual(try snapshots().count, 2)

        recorder.record(rides: [], context: container.mainContext, now: start)
        await recorder.waitForPruning()
        XCTAssertEqual(defaults.object(forKey: WaitTimeRecorder.lastPruneKey) as? Date, start)
        try checkOnlyOldRecordsAreGone()
    }
}
