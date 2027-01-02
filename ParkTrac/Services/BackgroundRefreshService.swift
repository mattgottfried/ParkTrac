import Foundation
import BackgroundTasks
import OSLog
import SwiftData

// MARK: - How a run went

/// Saved after every run, for Settings → Share Storage Details and the log.
struct BackgroundRefreshOutcome: Codable, Equatable {
    var startedAt: Date
    var finishedAt: Date?
    var parksLoaded = 0
    var parksFailed = 0
    /// Resorts whose park list couldn't be loaded, so none of their parks were tried
    var resortsFailed = 0
    var waitsNotSaved = false
    /// iOS ended the run before it was done
    var wasCutShort = false
    /// Every park is shut, so there were no waits to load
    var parksClosed = false

    /// What iOS is told. One park without an answer doesn't make the run a failure.
    var isSuccess: Bool {
        !wasCutShort && !waitsNotSaved && (parksLoaded > 0 || parksClosed)
    }

    var summary: String {
        var parts = ["\(startedAt.formatted(date: .abbreviated, time: .shortened))"]
        parts.append(parksClosed ? "parks closed" : "\(parksLoaded) parks loaded")
        if parksFailed > 0 { parts.append("\(parksFailed) parks failed") }
        if resortsFailed > 0 { parts.append("\(resortsFailed) resorts failed") }
        if waitsNotSaved { parts.append("waits not saved") }
        if wasCutShort { parts.append("cut short") }
        return parts.joined(separator: ", ")
    }

    private static let key = "backgroundRefreshLastRun"

    static func last(defaults: UserDefaults = .standard) -> BackgroundRefreshOutcome? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
    }

    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

// MARK: - Telling iOS once

/// iOS needs `setTaskCompleted` exactly once: the work ending and the time running out can both
/// try, from different threads, at the same moment.
final class CompleteOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var complete: ((Bool) -> Void)?

    init(_ complete: @escaping (Bool) -> Void) { self.complete = complete }

    /// - Returns: false when it was already called
    @discardableResult
    func callAsFunction(success: Bool) -> Bool {
        lock.lock()
        let complete = self.complete
        self.complete = nil
        lock.unlock()
        complete?(success)
        return complete != nil
    }
}

// MARK: - The run

/// One background refresh: each resort's waits, recorded and checked against the watches.
/// The network and the follow-up work are passed in, so cancelling and failures are unit tested.
@MainActor
struct BackgroundRefreshRun {
    var resorts: [ParkGroup] = ParkGroup.allCases
    var parks: @MainActor (ParkGroup) async throws -> [ParkEntity]
    var rides: @Sendable (ParkEntity) async throws -> [DisplayRide]
    /// Records these waits. False when they couldn't be saved.
    var record: @MainActor ([DisplayRide]) -> Bool
    /// Watches and nudges that need this resort's waits
    var check: @MainActor (ParkGroup, [ParkEntity], [DisplayRide]) async -> Void
    /// Once, after the resorts
    var finish: @MainActor () async -> Void

    /// Nothing is open at any Orlando park between 3 and 6 AM (after the latest party night,
    /// before the earliest early entry), and only open or DOWN rides are recorded.
    nonisolated static func parksAreClosed(at date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ParkGroup.disney.timeZone
        return (3..<6).contains(calendar.component(.hour, from: date))
    }

    func callAsFunction(now: Date = .now) async -> BackgroundRefreshOutcome {
        var outcome = BackgroundRefreshOutcome(startedAt: now)
        outcome.parksClosed = Self.parksAreClosed(at: now)
        if !outcome.parksClosed {
            for resort in resorts {
                guard !Task.isCancelled else { break }
                await refresh(resort, &outcome)
            }
        }
        if !Task.isCancelled { await finish() }
        outcome.wasCutShort = Task.isCancelled
        outcome.finishedAt = .now
        return outcome
    }

    private func refresh(_ resort: ParkGroup, _ outcome: inout BackgroundRefreshOutcome) async {
        let parks: [ParkEntity]
        do {
            parks = try await self.parks(resort)
        } catch {
            if !Task.isCancelled { outcome.resortsFailed += 1 }
            return
        }
        guard !Task.isCancelled else { return }

        var loaded: [DisplayRide] = []
        let rides = self.rides
        await withTaskGroup(of: [DisplayRide]?.self) { group in
            for park in parks {
                group.addTask { try? await rides(park) }
            }
            for await result in group {
                if let result {
                    outcome.parksLoaded += 1
                    loaded += result
                } else if !Task.isCancelled {
                    outcome.parksFailed += 1
                }
            }
        }

        // What did arrive is worth keeping even if time just ran out: saving it is quick
        if !loaded.isEmpty, !record(loaded) { outcome.waitsNotSaved = true }
        guard !Task.isCancelled, !loaded.isEmpty else { return }
        await check(resort, parks, loaded)
    }
}

// MARK: - Background Refresh Service

enum BackgroundRefreshService {

    static let taskIdentifier = "com.parktrac.background.refresh"

    // MARK: - Scheduling

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60) // 1 hour minimum
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Expected in the simulator and with Background App Refresh turned off
            Logger.backgroundRefresh.notice("Not scheduled: \(RecordSaving.describe(error), privacy: .public)")
        }
    }

    // MARK: - Task Handler

    @MainActor
    static func run(task: BGAppRefreshTask) {
        // Reschedule immediately so the next run is always queued
        schedule()

        let complete = CompleteOnce { task.setTaskCompleted(success: $0) }
        let work = Task {
            let outcome = await appRun(now: .now)
            outcome.save()
            Logger.backgroundRefresh.log("\(outcome.summary, privacy: .public)")
            complete(success: outcome.isSuccess)
        }
        // Cancelling stops the requests that are out and keeps new ones from starting
        task.expirationHandler = { @Sendable in
            work.cancel()
            complete(success: false)
        }
    }

    // MARK: - The app's own run

    @MainActor
    private static var appRun: BackgroundRefreshRun {
        let context = PersistenceController.container.mainContext
        return BackgroundRefreshRun(
            // Fetch every shown resort for 24/7 data coverage regardless of which is active
            parks: { resort in
                // Park lists hardly ever change, and the app reloads them each launch
                if let cached = ParkListCache.load(for: resort) { return cached }
                let parks = try await ParkAPIService.shared.fetchParks(for: resort)
                ParkListCache.save(parks, for: resort)
                return parks
            },
            rides: { park in
                try await ParkAPIService.shared.fetchLiveData(for: park.id)
                    .filter { $0.entityType == "ATTRACTION" }
                    .map { DisplayRide(live: $0, parkId: park.id, location: nil) }
            },
            // Snapshot + DOWN tracking + pruning all live in WaitTimeRecorder —
            // the same implementation the foreground refresh uses
            record: { WaitTimeRecorder.shared.record(rides: $0, context: context) },
            check: { resort, parks, rides in
                let names = Dictionary(parks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
                RideAliases.shared.noteLive(rides, resort: resort)
                // Wait alerts the alert server isn't watching
                NotificationService.shared.checkAlerts(rides: rides, context: context, resort: resort, parkNames: names)
                // Lightning Lane watches get background coverage too (≈hourly, iOS decides)
                LightningLaneWatchService.shared.check(rides: rides)
                ReopenWatchService.shared.check(rides: rides)
                // Must-Do "good time to ride" nudges in the background too (≈hourly)
                let mustDo = Set((NSUbiquitousKeyValueStore.default.array(forKey: "wishList") as? [String])
                                 ?? UserDefaults.standard.stringArray(forKey: "wishList") ?? [])
                await GoodTimeService.shared.update(rides: rides, mustDo: mustDo)
            },
            finish: {
                // Keeps the alert server's copy from expiring, and finishes turning it off
                await InstantAlertsService.shared.syncInBackground()
                // Epic Universe watch list: has a watched day opened up?
                if !Task.isCancelled { await EpicAvailabilityService.shared.checkIfDue() }
            })
    }
}

extension Logger {
    static let backgroundRefresh = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ParkTrac", category: "background-refresh")
}
