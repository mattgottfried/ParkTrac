import Foundation
import OSLog
import SwiftData

/// How the app's data store ended up configured at launch.
enum StorageMode {
    /// User data syncs via CloudKit (normal case)
    case cloud
    /// User data persists on device only — CloudKit container unavailable
    case localOnly
    /// Last resort: nothing persists beyond this session
    case inMemory
}

/// How the wait-time history ended up. Separate from `StorageMode`, because trouble here must
/// never decide what happens to your own data.
enum TelemetryMode: String {
    /// Kept on this device (normal case)
    case onDevice
    /// The old file couldn't be read, so it was set aside and a new one started
    case startedOver
    /// Nothing recorded is kept after this session
    case inMemory
}

/// What happened when the data stores were opened, for Settings and support. No personal data.
struct StorageReport: Equatable {
    var user: StorageMode = .cloud
    var telemetry: TelemetryMode = .onDevice
    /// Each way of opening the stores that didn't work, in order
    var problems: [String] = []

    /// For Settings → Share Storage Details
    func text(appVersion: String, lastBackgroundRefresh: String?) -> String {
        var lines = ["ThrillTrack \(appVersion), \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Your data: \(user)", "Wait history: \(telemetry.rawValue)"]
        lines += problems.map { "Problem: \($0)" }
        if let lastBackgroundRefresh { lines.append("Last background refresh: \(lastBackgroundRefresh)") }
        return lines.joined(separator: "\n")
    }
}

/// Builds the app-wide ModelContainer.
///
/// User data lives in the default store (CloudKit-synced when available).
/// Wait-time telemetry (`WaitTimeRecord` / `DowntimeRecord`) lives in a separate
/// local-only "Telemetry" store so hourly snapshots never round-trip iCloud.
///
/// The user configuration must stay UNNAMED: an unnamed configuration keeps the
/// existing `default.store` URL, so data from installs that predate the split
/// remains readable. Naming it would silently point at a new store file.
enum PersistenceController {

    static let userModels: [any PersistentModel.Type] = [
        BucketRestaurant.self,
        HotelStay.self,
        RideLog.self,
        DiningReservation.self,
        RideAlert.self,
        PlanItem.self,
        PurchaseLog.self,
        Guest.self,
        WaitTimerLog.self,
        VisitSaving.self,
        CharacterMeet.self,
        PassPeriod.self,
    ]

    static let telemetryModels: [any PersistentModel.Type] = [
        WaitTimeRecord.self,
        DowntimeRecord.self,
    ]

    private static let opened: (container: ModelContainer, report: StorageReport) = {
        #if DEBUG && targetEnvironment(simulator)
        // UI tests and screenshots: made-up records in memory, never the real store
        if let demo = DemoData.requested { return (demo.makeContainer(), StorageReport(user: .localOnly)) }
        #endif
        return StorageOpener().open()
    }()

    static var container: ModelContainer { opened.container }
    static var report: StorageReport { opened.report }
    static var storageMode: StorageMode { opened.report.user }

    /// Telemetry-only container, for Siri's "what should I ride next".
    /// Must use the same named "Telemetry" configuration so it reads the exact store the app writes.
    static func makeTelemetryContainer() throws -> ModelContainer {
        let telemetrySchema = Schema(telemetryModels)
        let config = ModelConfiguration("Telemetry", schema: telemetrySchema, cloudKitDatabase: .none)
        return try ModelContainer(for: telemetrySchema, configurations: [config])
    }
}

// MARK: - Opening the stores

/// Tries the normal setup first, then gives up as little as possible: wait history before iCloud
/// sync, and sync before anything else. Your own data is only ever opened, never moved, replaced
/// or deleted, and every launch starts again from the normal setup.
struct StorageOpener {
    /// Passed in by tests, which use a temporary folder and make chosen attempts fail
    var userConfig: (ModelConfiguration.CloudKitDatabase) -> ModelConfiguration = {
        // UNNAMED on purpose: see PersistenceController
        ModelConfiguration(schema: Schema(PersistenceController.userModels), cloudKitDatabase: $0)
    }
    var telemetryConfig: () -> ModelConfiguration = {
        ModelConfiguration("Telemetry", schema: Schema(PersistenceController.telemetryModels), cloudKitDatabase: .none)
    }
    var makeContainer: (Schema, [ModelConfiguration]) throws -> ModelContainer = {
        try ModelContainer(for: $0, configurations: $1)
    }
    var defaults: UserDefaults = .standard

    /// Launches in a row where your data opened but the wait history didn't. One bad launch can be
    /// bad luck; on this many it's set aside so recording can start again.
    static let launchesBeforeStartingOver = 3
    static let failedLaunchesKey = "telemetryFailedLaunches"

    func open() -> (container: ModelContainer, report: StorageReport) {
        var report = StorageReport()
        if let container = attempt(&report) {
            defaults.removeObject(forKey: Self.failedLaunchesKey)
            return (container, report)
        }

        // Is it the wait history? Opened alone, so your data is never open twice at once.
        let telemetryChoices: [TelemetryMode]
        if telemetryOpensAlone(&report) {
            telemetryChoices = [.onDevice, .inMemory]
        } else {
            telemetryChoices = shouldStartOver && setTelemetryAside(&report) ? [.startedOver, .inMemory] : [.inMemory]
        }

        for user in [StorageMode.cloud, .localOnly, .inMemory] {
            for telemetry in telemetryChoices where (user, telemetry) != (.cloud, .onDevice) {
                report.user = user
                report.telemetry = telemetry
                guard let container = attempt(&report) else { continue }
                if telemetry != .inMemory {
                    defaults.removeObject(forKey: Self.failedLaunchesKey)
                } else if user != .inMemory {
                    defaults.set(defaults.integer(forKey: Self.failedLaunchesKey) + 1, forKey: Self.failedLaunchesKey)
                }
                return (container, report)
            }
        }
        fatalError("No data store could be opened: \(report.problems.joined(separator: "; "))")
    }

    /// Opens the stores the way `report` says, and notes it there if that fails
    private func attempt(_ report: inout StorageReport) -> ModelContainer? {
        let user: ModelConfiguration
        switch report.user {
        case .cloud:     user = userConfig(.automatic)
        case .localOnly: user = userConfig(.none)
        case .inMemory:  user = Self.inMemory(PersistenceController.userModels, name: nil)
        }
        let telemetry = report.telemetry == .inMemory
            ? Self.inMemory(PersistenceController.telemetryModels, name: "Telemetry") : telemetryConfig()
        do {
            return try makeContainer(Schema(PersistenceController.userModels + PersistenceController.telemetryModels),
                                     [user, telemetry])
        } catch {
            note("your data \(report.user), wait history \(report.telemetry)", error, in: &report)
            return nil
        }
    }

    private func telemetryOpensAlone(_ report: inout StorageReport) -> Bool {
        do {
            _ = try makeContainer(Schema(PersistenceController.telemetryModels), [telemetryConfig()])
            return true
        } catch {
            note("wait history alone", error, in: &report)
            return false
        }
    }

    private func note(_ attempt: String, _ error: any Error, in report: inout StorageReport) {
        report.problems.append("\(attempt): \(RecordSaving.describe(error))")
        Logger.storage.error("Couldn't open \(attempt, privacy: .public): \(RecordSaving.describe(error), privacy: .public)")
    }

    private static func inMemory(_ models: [any PersistentModel.Type], name: String?) -> ModelConfiguration {
        ModelConfiguration(name, schema: Schema(models), isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    }

    // MARK: Wait history only

    private var shouldStartOver: Bool {
        defaults.integer(forKey: Self.failedLaunchesKey) + 1 >= Self.launchesBeforeStartingOver
            || Self.isDamaged(telemetryConfig().url)
    }

    /// Not a database at all any more (every SQLite file starts with the same 16 bytes)
    static func isDamaged(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: 16), !start.isEmpty else { return false }
        return start != Data("SQLite format 3\0".utf8)
    }

    /// Renames the wait-history files (recorded waits only, nothing you entered) so a new one can
    /// start. Keeps the latest set-aside copy; an older one is replaced.
    private func setTelemetryAside(_ report: inout StorageReport) -> Bool {
        let url = telemetryConfig().url
        // Never your own data, whatever the configurations say
        guard url != userConfig(.none).url else { return false }
        let files = FileManager.default
        do {
            for suffix in ["", "-wal", "-shm"] {
                let old = URL(fileURLWithPath: url.path + suffix)
                let aside = URL(fileURLWithPath: url.path + ".setaside" + suffix)
                if files.fileExists(atPath: aside.path) { try files.removeItem(at: aside) }
                if files.fileExists(atPath: old.path) { try files.moveItem(at: old, to: aside) }
            }
            return true
        } catch {
            note("setting the wait history aside", error, in: &report)
            return false
        }
    }
}
