import XCTest
import SwiftData
@testable import ParkTrac

/// Opening the data stores: whatever goes wrong, your own data is only ever opened, and trouble
/// with the wait history never takes it down.
@MainActor
final class StorageTests: XCTestCase {

    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "StorageTests"
    private struct Refused: Error {}

    private var userURL: URL { folder.appending(path: "default.store") }
    private var telemetryURL: URL { folder.appending(path: "Telemetry.store") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    /// The app's own opener on files in a temporary folder. iCloud can't be reached from tests, so
    /// "cloud" here opens the same file without it, unless `cloudFails`.
    private func opener(cloudFails: Bool = false, userFails: Bool = false,
                        telemetryFails: @escaping () -> Bool = { false }) -> StorageOpener {
        let (userURL, telemetryURL) = (userURL, telemetryURL)
        let isCloud = Box(false)
        return StorageOpener(
            userConfig: { database in
                isCloud.value = String(describing: database) == String(describing: ModelConfiguration.CloudKitDatabase.automatic)
                return ModelConfiguration(schema: Schema(PersistenceController.userModels), url: userURL, cloudKitDatabase: .none)
            },
            telemetryConfig: {
                ModelConfiguration("Telemetry", schema: Schema(PersistenceController.telemetryModels), url: telemetryURL,
                                   cloudKitDatabase: .none)
            },
            makeContainer: { schema, configurations in
                for config in configurations where !config.isStoredInMemoryOnly {
                    if config.url == userURL, userFails || (cloudFails && isCloud.value) { throw Refused() }
                    if config.url == telemetryURL, telemetryFails() { throw Refused() }
                }
                return try ModelContainer(for: schema, configurations: configurations)
            },
            defaults: defaults)
    }

    private final class Box { var value: Bool; init(_ value: Bool) { self.value = value } }

    private func addRide(to container: ModelContainer, _ name: String = "TRON") throws {
        let context = ModelContext(container)
        try context.insertAndSave(RideLog(rideId: name, rideName: name, parkId: "mk", parkName: "Magic Kingdom",
                                          resort: ParkGroup.disney.rawValue, riddenAt: .now))
    }
    private func rides(in container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<RideLog>()).map(\.rideName)
    }
    private func addWait(to container: ModelContainer) throws {
        try ModelContext(container).insertAndSave(WaitTimeRecord(
            rideId: "r", rideName: "R", parkId: "p", recordedAt: .now, waitMinutes: 10, status: "OPERATING"))
    }

    // MARK: The normal setup

    /// A name would point at a new, empty file: everyone's data would seem gone.
    func testTheAppsOwnDataKeepsItsFile() {
        let config = StorageOpener().userConfig(.none)
        XCTAssertEqual(config.url.lastPathComponent, "default.store")
        XCTAssertEqual(StorageOpener().telemetryConfig().url.lastPathComponent, "Telemetry.store")
    }

    func testEverythingOpens() throws {
        let (container, report) = opener().open()
        XCTAssertEqual(report, StorageReport())
        try addRide(to: container)
        try addWait(to: container)
        let again = opener().open()
        XCTAssertEqual(try rides(in: again.container), ["TRON"])
        XCTAssertEqual(try ModelContext(again.container).fetchCount(FetchDescriptor<WaitTimeRecord>()), 1)
    }

    /// The container the app made before this version (both configurations at once), opened by this one.
    func testAnExistingInstallKeepsItsData() throws {
        do {
            let old = try ModelContainer(
                for: Schema(PersistenceController.userModels + PersistenceController.telemetryModels),
                configurations: [
                    ModelConfiguration(schema: Schema(PersistenceController.userModels), url: userURL, cloudKitDatabase: .none),
                    ModelConfiguration("Telemetry", schema: Schema(PersistenceController.telemetryModels), url: telemetryURL,
                                       cloudKitDatabase: .none)])
            try addRide(to: old, "Space Mountain")
        }
        XCTAssertEqual(try rides(in: opener().open().container), ["Space Mountain"])
    }

    // MARK: Trouble

    func testWithoutICloudTheSameDataIsUsedOnThisDevice() throws {
        try addRide(to: opener().open().container)
        let (container, report) = opener(cloudFails: true).open()
        XCTAssertEqual(report.user, .localOnly)
        XCTAssertEqual(report.telemetry, .onDevice)
        XCTAssertFalse(report.problems.isEmpty)
        XCTAssertEqual(try rides(in: container), ["TRON"])
    }

    func testBrokenWaitHistoryDoesntTouchYourData() throws {
        try addRide(to: opener().open().container)
        let (container, report) = opener(telemetryFails: { true }).open()
        XCTAssertEqual(report.user, .cloud, "sync stays on")
        XCTAssertEqual(report.telemetry, .inMemory)
        XCTAssertEqual(try rides(in: container), ["TRON"])
        try addRide(to: container, "Jungle Cruise")
        XCTAssertEqual(try rides(in: opener().open().container).sorted(), ["Jungle Cruise", "TRON"])
    }

    /// Real damage: the file isn't a database any more. It's set aside, not deleted.
    func testADamagedWaitHistoryIsSetAsideAtOnce() throws {
        try addRide(to: opener().open().container)
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: telemetryURL.path + suffix) }
        let damaged = Data(repeating: 0x41, count: 8192)
        try damaged.write(to: telemetryURL)
        // Refused until the damaged file is gone, like the real thing
        let url = telemetryURL
        let (container, report) = opener(telemetryFails: { StorageOpener.isDamaged(url) }).open()
        XCTAssertEqual(report.user, .cloud)
        XCTAssertEqual(report.telemetry, .startedOver)
        XCTAssertEqual(try rides(in: container), ["TRON"])
        try addWait(to: container)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: telemetryURL.path + ".setaside")), damaged)
        XCTAssertEqual(opener().open().report, StorageReport(), "back to normal at the next launch")
    }

    func testAnUnreadableWaitHistoryGetsThreeChances() throws {
        _ = opener().open()
        let setAside = URL(fileURLWithPath: telemetryURL.path + ".setaside")
        let fails = { !FileManager.default.fileExists(atPath: setAside.path) }
        XCTAssertEqual(opener(telemetryFails: fails).open().report.telemetry, .inMemory)
        XCTAssertEqual(opener(telemetryFails: fails).open().report.telemetry, .inMemory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: setAside.path))
        XCTAssertEqual(opener(telemetryFails: fails).open().report.telemetry, .startedOver)
        XCTAssertEqual(defaults.integer(forKey: StorageOpener.failedLaunchesKey), 0)
    }

    func testAGoodLaunchForgetsEarlierBadOnes() {
        _ = opener(telemetryFails: { true }).open()
        _ = opener(telemetryFails: { true }).open()
        _ = opener().open()
        XCTAssertEqual(opener(telemetryFails: { true }).open().report.telemetry, .inMemory)
    }

    /// The worst case: nothing of yours is moved, replaced or deleted, so a later launch finds it all.
    func testYourDataIsNeverTouchedWhenItCantBeOpened() throws {
        // Held open until the files are compared: letting go of it tidies its own file, at any moment
        let first = opener().open().container
        try withExtendedLifetime(first) {
            try addRide(to: first)
            let before = try Data(contentsOf: userURL)
            for _ in 0..<5 {
                let (container, report) = opener(userFails: true).open()
                XCTAssertEqual(report.user, .inMemory)
                XCTAssertEqual(try rides(in: container), [])
                try addRide(to: container, "Only for now")
            }
            XCTAssertEqual(try Data(contentsOf: userURL), before)
        }
        XCTAssertEqual(try rides(in: opener().open().container), ["TRON"])
    }

    func testTheReportHasNoFileNames() {
        let (_, report) = opener(userFails: true, telemetryFails: { true }).open()
        XCTAssertEqual(report.user, .inMemory)
        XCTAssertEqual(report.telemetry, .inMemory)
        let text = report.text(appVersion: "1.0 (1)", lastBackgroundRefresh: nil)
        XCTAssertTrue(text.contains("Problem:"))
        XCTAssertFalse(text.contains(folder.lastPathComponent))
    }
}
