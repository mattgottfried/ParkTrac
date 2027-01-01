import Foundation
import OSLog
import SwiftData

// MARK: - What to record (pure)

/// One ride's state in one refresh
struct RideReading: Equatable {
    var rideId: String
    var rideName: String
    var parkId: String
    var status: String
    var waitMinutes: Int?
}

/// A ride going down or coming back, with when it was first seen
struct DowntimeChange: Equatable {
    enum Kind { case wentDown, cameBack }
    var kind: Kind
    var ride: RideReading
    var date: Date
}

struct RecordingPlan: Equatable {
    /// Minimum gap between persisted snapshots per ride. Foreground refreshes
    /// arrive every 60s; predictions only need ~10-minute resolution.
    static let snapshotInterval: TimeInterval = 10 * 60

    var snapshots: [RideReading] = []
    var changes: [DowntimeChange] = []
    /// rideId → status, for the rides whose status is different from last time
    var newStatuses: [String: String] = [:]

    /// Only operating and DOWN rides are passed in. A ride that closes while it's down stays down
    /// until it's next seen operating: closing for the night isn't being fixed.
    init(readings: [RideReading], now: Date, lastSnapshotAt: [String: Date], lastStatus: (String) -> String?) {
        for ride in readings {
            if lastSnapshotAt[ride.rideId].map({ now.timeIntervalSince($0) >= Self.snapshotInterval }) ?? true {
                snapshots.append(ride)
            }
            let previous = lastStatus(ride.rideId)
            if ride.status == "DOWN" && previous != "DOWN" {
                changes.append(DowntimeChange(kind: .wentDown, ride: ride, date: now))
            } else if ride.status == "OPERATING" && previous == "DOWN" {
                changes.append(DowntimeChange(kind: .cameBack, ride: ride, date: now))
            }
            if previous != ride.status { newStatuses[ride.rideId] = ride.status }
        }
    }
}

// MARK: - Recorder

/// Records wait-time snapshots and DOWN transitions into the telemetry store.
/// Called after every foreground refresh (ParkMapView) and from each background
/// refresh run — the single implementation for both paths.
///
/// It saves in a context of its own, so trouble with the wait history can't hold up your own
/// data. What was recorded, and each ride's last status, only count once the save has worked.
/// Until then a ride going down or coming back is kept here with its original time.
@MainActor
final class WaitTimeRecorder {
    static let shared = WaitTimeRecorder()

    /// Minimum gap between prune passes (each pass fetches all expired rows).
    private static let pruneInterval: TimeInterval = 6 * 60 * 60
    static let lastPruneKey = "lastTelemetryPruneAt"
    /// Far more than a day's breakdowns; only stops a phone that can never save from filling memory
    private static let maxUnsaved = 1_000

    private let defaults: UserDefaults
    private var lastSnapshotAt: [String: Date] = [:]  // rideId → last persisted snapshot
    /// Changes and statuses a failed save couldn't keep yet
    private(set) var unsavedChanges: [DowntimeChange] = []
    private var unsavedStatuses: [String: String] = [:]
    private var pruning: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Any context of the app's container will do: only the container is used.
    /// - Returns: false when something couldn't be saved. It's tried again with the next refresh.
    @discardableResult
    func record(rides: [DisplayRide], context: ModelContext, now: Date = .now) -> Bool {
        let readings = rides
            // Match background behavior: only operating/DOWN rides are meaningful
            .filter { $0.isOperating || $0.status == "DOWN" }
            .map { RideReading(rideId: $0.id, rideName: $0.name, parkId: $0.parkId,
                               status: $0.status ?? "UNKNOWN", waitMinutes: $0.waitMinutes) }
        let saved = record(readings, container: context.container, now: now)
        pruneIfDue(now: now, container: context.container)
        return saved
    }

    func record(_ readings: [RideReading], container: ModelContainer, now: Date) -> Bool {
        let plan = RecordingPlan(readings: readings, now: now, lastSnapshotAt: lastSnapshotAt,
                                 lastStatus: { self.unsavedStatuses[$0] ?? self.defaults.string(forKey: Self.statusKey($0)) })
        let changes = unsavedChanges + plan.changes
        let statuses = unsavedStatuses.merging(plan.newStatuses) { _, new in new }

        // Most refreshes record nothing new (one snapshot per ride per 10 min)
        if !plan.snapshots.isEmpty || !changes.isEmpty {
            do {
                let context = ModelContext(container)
                context.autosaveEnabled = false
                for ride in plan.snapshots {
                    context.insert(WaitTimeRecord(rideId: ride.rideId, rideName: ride.rideName, parkId: ride.parkId,
                                                  recordedAt: now, waitMinutes: ride.waitMinutes, status: ride.status))
                }
                try Self.apply(changes, in: context)
                try RecordSaving.save(context)
            } catch {
                unsavedChanges = Array(changes.suffix(Self.maxUnsaved))
                unsavedStatuses = statuses
                Logger.storage.error("Waits weren't recorded: \(RecordSaving.describe(error), privacy: .public)")
                return false
            }
        }

        for ride in plan.snapshots { lastSnapshotAt[ride.rideId] = now }
        unsavedChanges = []
        unsavedStatuses = [:]
        // Last status lives in UserDefaults (shared with background refresh runs) so alternating
        // foreground/background passes never double-open or fail to close a DowntimeRecord.
        for (rideId, status) in statuses { defaults.set(status, forKey: Self.statusKey(rideId)) }
        return true
    }

    static func statusKey(_ rideId: String) -> String { "lastStatus_\(rideId)" }

    private static func apply(_ changes: [DowntimeChange], in context: ModelContext) throws {
        /// Opened by this same save, so not in the store yet
        var opened: [String: DowntimeRecord] = [:]
        for change in changes {
            let rideId = change.ride.rideId
            var open = try context.fetch(FetchDescriptor<DowntimeRecord>(
                predicate: #Predicate { $0.rideId == rideId && $0.downEnd == nil })).filter { $0.downEnd == nil }
            if let new = opened[rideId], !open.contains(where: { $0 === new }) { open.append(new) }
            switch change.kind {
            case .wentDown:
                // Already open if the app quit between an earlier save and noting its status
                guard !open.contains(where: { change.date.timeIntervalSince($0.downStart) < 24 * 3600 }) else { continue }
                let record = DowntimeRecord(rideId: rideId, rideName: change.ride.rideName,
                                            parkId: change.ride.parkId, downStart: change.date)
                context.insert(record)
                opened[rideId] = record
            case .cameBack:
                for record in open { record.downEnd = change.date }
                opened[rideId] = nil
            }
        }
    }

    // MARK: - Pruning

    /// Deleting weeks-old rows can take a while, so it runs in the background with its own context.
    /// If it fails, the next refresh tries again.
    private func pruneIfDue(now: Date, container: ModelContainer) {
        let lastPrune = defaults.object(forKey: Self.lastPruneKey) as? Date
        guard pruning == nil, lastPrune.map({ now.timeIntervalSince($0) >= Self.pruneInterval }) ?? true else { return }
        pruning = Task {
            let worked = await Task.detached(priority: .background) {
                do {
                    try Self.prune(now: now, context: ModelContext(container))
                    return true
                } catch {
                    Logger.storage.error("Old waits weren't cleared: \(RecordSaving.describe(error), privacy: .public)")
                    return false
                }
            }.value
            if worked { defaults.set(now, forKey: Self.lastPruneKey) }
            pruning = nil
        }
    }

    /// Until a running prune is done (tests)
    func waitForPruning() async { await pruning?.value }

    nonisolated static func prune(now: Date, context: ModelContext) throws {
        context.autosaveEnabled = false
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: now) ?? now.addingTimeInterval(-90 * 86400)

        // Wait time snapshots older than 90 days
        let predicate = #Predicate<WaitTimeRecord> { $0.recordedAt < cutoff }
        for record in try context.fetch(FetchDescriptor<WaitTimeRecord>(predicate: predicate)) { context.delete(record) }

        // Completed downtime records older than 90 days. The end date is checked here because SwiftData
        // can't run a query that unwraps it, and one query it can't run stops the whole cleanup.
        let dtPredicate = #Predicate<DowntimeRecord> { $0.downStart < cutoff }
        for record in try context.fetch(FetchDescriptor<DowntimeRecord>(predicate: dtPredicate)) {
            if let end = record.downEnd, end < cutoff { context.delete(record) }
        }

        // Orphaned open downtimes: the "came back up" transition was missed
        // (e.g. app closed before the ride reopened). After 24h they only
        // skew closure-duration averages — drop them.
        let orphanCutoff = now.addingTimeInterval(-24 * 60 * 60)
        let orphanPredicate = #Predicate<DowntimeRecord> { r in
            r.downEnd == nil && r.downStart < orphanCutoff
        }
        for record in try context.fetch(FetchDescriptor<DowntimeRecord>(predicate: orphanPredicate)) { context.delete(record) }

        try RecordSaving.save(context)
    }
}
