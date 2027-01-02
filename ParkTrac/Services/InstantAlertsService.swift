import Foundation
import SwiftData
import UIKit
import UserNotifications

// MARK: - Reopen watch

/// "Tell me when this ride is back up." One-shot, today only, per device (UserDefaults).
struct ReopenWatch: Codable, Identifiable, Equatable {
    var id = UUID()
    var rideId: String
    var rideName: String
    var parkId: String
    var parkName: String
    var resortRaw: String
    /// Start of the day this watch applies to
    var day: Date

    var resort: ParkGroup { ParkGroup(rawValue: resortRaw) ?? .disney }
    var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// Pure rule (unit tested): fire once the ride is operating again.
    static func shouldFire(ride: DisplayRide?) -> Bool { ride?.isOperating == true }
}

@Observable
final class ReopenWatchService {
    static let shared = ReopenWatchService()
    private static let storageKey = "reopenWatches"

    private(set) var watches: [ReopenWatch] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([ReopenWatch].self, from: data) {
            watches = saved.filter(\.isToday)
        }
    }

    func watch(for rideId: String) -> ReopenWatch? {
        watches.first { RideCatalog.isSame($0.rideId, rideId) && $0.isToday }
    }

    func add(ride: DisplayRide, parkName: String, resort: ParkGroup) {
        watches.removeAll { RideCatalog.isSame($0.rideId, ride.id) }
        watches.append(ReopenWatch(rideId: ride.id, rideName: ride.name, parkId: ride.parkId,
                                   parkName: parkName, resortRaw: resort.rawValue,
                                   day: Calendar.current.startOfDay(for: .now)))
        persist()
        Task { @MainActor in
            await NotificationService.shared.requestAuthorization()
            InstantAlertsService.shared.watchesChanged()
        }
    }

    func remove(rideId: String) {
        watches.removeAll { RideCatalog.isSame($0.rideId, rideId) }
        persist()
        Task { @MainActor in InstantAlertsService.shared.watchesChanged() }
    }

    func remove(id: UUID) {
        watches.removeAll { $0.id == id }
        persist()
    }

    /// After every live-data refresh. Skips watches the alert server is covering (it pushes instead).
    @MainActor
    func check(rides: [DisplayRide]) {
        guard !watches.isEmpty else { return }
        let before = watches
        watches = watches.filter(\.isToday)
        let byId = Dictionary(rides.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for watch in watches where ReopenWatch.shouldFire(ride: RideCatalog.value(of: watch.rideId, in: byId)) {
            guard !InstantAlertsService.shared.covers(watch.id.uuidString) else { continue }
            NotificationService.shared.fireRideReopened(watch: watch, wait: RideCatalog.value(of: watch.rideId, in: byId)?.waitMinutes)
            watches.removeAll { $0.id == watch.id }
        }
        if before != watches { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(watches) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Must-Do down alerts

/// A Must-Do ride to watch: alert when it goes down, and again when it's back up.
/// Refreshed from the ride list after every foreground refresh (so the server knows the park).
struct MustDoRide: Codable, Equatable {
    var rideId: String
    var rideName: String
    var parkId: String
    var parkName: String
    var resortRaw: String

    /// Id shared with the server
    var watchId: String { "mustdo-\(rideId)" }
}

/// "Back up" message, enriched with how long it was down (from `DowntimeRecord`) when known.
/// A wait at or under this threshold once it reopens usually means the queue cleared completely
/// while it was closed — worth calling out, not just the raw number.
enum RideComeback {
    static let resetShortThreshold = 20

    static func message(wait: Int?, downtimeMinutes: Int?) -> String {
        var parts = ["Your Must-Do is running again"]
        if let downtimeMinutes { parts[0] += " after \(downtimeMinutes) min down" }
        if let wait {
            parts.append("posted wait \(wait) min" + (wait <= resetShortThreshold ? " — reset short!" : ""))
        }
        return parts.joined(separator: " — ") + "."
    }
}

enum MustDoDown {
    enum Event: Equatable { case down, backUp }

    /// Same rule as the server's `downTransition` (server/logic.ts). CLOSED / refurbishment resets quietly.
    static func transition(isDown: Bool, status: String?) -> (event: Event?, isDown: Bool) {
        switch status {
        case "DOWN": return isDown ? (event: nil, isDown: true) : (event: .down, isDown: true)
        case "OPERATING": return isDown ? (event: .backUp, isDown: false) : (event: nil, isDown: false)
        default: return (event: nil, isDown: false)
        }
    }
}

@Observable
final class MustDoDownService {
    static let shared = MustDoDownService()

    static let enabledKey = "mustDoDownAlerts"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private static let ridesKey = "mustDoDownRides"
    private static let downKey = "mustDoDownIsDown"

    private(set) var rides: [MustDoRide] = []
    /// Rides we've already said are down (so "back up" follows, and "down" isn't repeated)
    private var downIds: Set<String>

    private init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.ridesKey), let saved = try? JSONDecoder().decode([MustDoRide].self, from: data) {
            rides = saved
        }
        downIds = Set(d.stringArray(forKey: Self.downKey) ?? [])
    }

    /// After every foreground refresh: remember the Must-Dos (for the server) and alert locally
    /// for any the server isn't covering.
    @MainActor
    func update(rides live: [DisplayRide], mustDo: Set<String>, resort: ParkGroup, context: ModelContext,
               parkName: (String) -> String) {
        guard Self.isEnabled else {
            if !rides.isEmpty { rides = []; persist(); InstantAlertsService.shared.watchesChanged() }
            return
        }
        // Keep Must-Dos from other resorts; replace this resort's with the current list
        let mustDoRides = RideCatalog.todaysRides(for: mustDo, in: live), everyId = RideCatalog.withAllIds(mustDo)
        let here = mustDoRides.map {
            MustDoRide(rideId: $0.id, rideName: $0.name, parkId: $0.parkId, parkName: parkName($0.parkId),
                       resortRaw: resort.rawValue)
        }
        let next = rides.filter { $0.resortRaw != resort.rawValue && everyId.contains($0.rideId) } + here
        if next != rides {
            rides = next
            persist()
            InstantAlertsService.shared.watchesChanged()
        }

        let wasDown = downIds
        for ride in mustDoRides {
            let was = downIds.contains(ride.id)
            let t = MustDoDown.transition(isDown: was, status: ride.status)
            if t.isDown { downIds.insert(ride.id) } else { downIds.remove(ride.id) }
            guard let event = t.event, !InstantAlertsService.shared.covers("mustdo-\(ride.id)") else { continue }
            switch event {
            case .down:
                NotificationService.shared.fireMustDoDown(rideId: ride.id, rideName: ride.name)
            case .backUp:
                let downtime = Self.lastDowntimeMinutes(rideId: ride.id, context: context)
                NotificationService.shared.fireMustDoBackUp(rideId: ride.id, rideName: ride.name,
                                                            wait: ride.waitMinutes, downtimeMinutes: downtime)
            }
        }
        if downIds != wasDown { persist() }
    }

    /// The most recently closed downtime interval for this ride, if any — `WaitTimeRecorder`
    /// (which runs earlier in the same refresh) has already closed it out by this point.
    /// (`downEnd` is optional, so this sorts in memory rather than via `SortDescriptor`, which
    /// needs a non-optional `Comparable` key.)
    private static func lastDowntimeMinutes(rideId: String, context: ModelContext) -> Int? {
        let ids = RideCatalog.feedIds(of: rideId)
        let predicate = #Predicate<DowntimeRecord> { ids.contains($0.rideId) && $0.downEnd != nil }
        // The recorder saves in its own context, so look with a fresh one
        let records = (try? ModelContext(context.container).fetch(FetchDescriptor<DowntimeRecord>(predicate: predicate))) ?? []
        return records.max { ($0.downEnd ?? .distantPast) < ($1.downEnd ?? .distantPast) }?.durationMinutes
    }

    /// The server already alerted (sync response) — keep local memory in step
    func apply(serverIsDown: [String: Bool]) {
        for ride in rides {
            guard let down = serverIsDown[ride.watchId] else { continue }
            if down { downIds.insert(ride.rideId) } else { downIds.remove(ride.rideId) }
        }
        persist()
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(rides) { d.set(data, forKey: Self.ridesKey) }
        d.set(Array(downIds), forKey: Self.downKey)
    }
}

// MARK: - Server watch payload (`ServerWatch` is in AlertSyncEngine.swift)

/// A watched Epic Universe day, ready for the server (segments from `EpicAvailability.segment`).
struct EpicWatchSnapshot {
    var wishId: UUID
    var day: String
    var segments: [String]
    var names: [String]
    var watchId: String { "epic-\(wishId.uuidString)" }
}

/// What the app knows about a wait alert (a plain copy of `RideAlert`, so building the payload is pure).
struct WaitAlertSnapshot {
    var id: String
    var rideId: String
    var rideName: String
    var parkId: String?
    var parkName: String?
    var resort: ParkGroup?
    var threshold: Int
}

extension RideAlert {
    /// Stable id shared with the server. Changing the threshold creates a new alert (new createdAt).
    var serverId: String { "alert-\(rideId)-\(Int(createdAt.timeIntervalSince1970))" }

    var snapshot: WaitAlertSnapshot {
        WaitAlertSnapshot(id: serverId, rideId: rideId, rideName: rideName, parkId: parkId,
                          parkName: parkName, resort: resortRaw.flatMap(ParkGroup.init(rawValue:)),
                          threshold: thresholdMinutes)
    }
}

enum InstantAlertsPayload {
    /// Wait alerts don't expire on their own; the server keeps them for a day past each sync.
    static let waitAlertLifetime: TimeInterval = 24 * 3600

    /// The server finds a ride by the id the live feed uses now, not the one a watch was saved with
    private static func todaysId(_ rideId: String) -> String { RideAliases.shared.todaysId(for: rideId) }

    static func watches(ll: [LightningLaneWatch], alerts: [WaitAlertSnapshot], reopen: [ReopenWatch],
                        mustDo: [MustDoRide] = [],
                        epic: [EpicWatchSnapshot] = [],
                        events: [EventNightWatch] = [],
                        accessPass: (ParkGroup) -> AccessPass?, now: Date = .now,
                        calendar: Calendar = .current) -> [ServerWatch] {
        var out: [ServerWatch] = []
        for w in ll where w.windowEnd > now {
            out.append(ServerWatch(
                id: w.id.uuidString, kind: .ll, rideId: todaysId(w.rideId), rideName: w.rideName, parkId: w.parkId,
                parkName: w.parkName ?? "", resort: w.resort.rawValue,
                expiresAt: w.windowEnd.timeIntervalSince1970,
                passLabel: w.passName ?? "Lightning Lane", bookingAppName: BookingApp.for(w.resort).appName,
                windowStart: w.windowStart.timeIntervalSince1970, windowEnd: w.windowEnd.timeIntervalSince1970))
        }
        for a in alerts {
            // Alerts made before parkId was stored can't be watched remotely — the app still checks them
            guard let parkId = a.parkId, !parkId.isEmpty else { continue }
            let resort = a.resort ?? .disney
            out.append(ServerWatch(
                id: a.id, kind: .wait, rideId: todaysId(a.rideId), rideName: a.rideName, parkId: parkId,
                parkName: a.parkName ?? "", resort: resort.rawValue,
                expiresAt: now.addingTimeInterval(waitAlertLifetime).timeIntervalSince1970,
                threshold: a.threshold, accessPass: accessPass(resort)?.label))
        }
        for r in reopen where r.isToday {
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: r.day)) ?? now
            out.append(ServerWatch(
                id: r.id.uuidString, kind: .reopen, rideId: todaysId(r.rideId), rideName: r.rideName, parkId: r.parkId,
                parkName: r.parkName, resort: r.resortRaw, expiresAt: endOfDay.timeIntervalSince1970))
        }
        for m in mustDo where !m.parkId.isEmpty {
            out.append(ServerWatch(
                id: m.watchId, kind: .down, rideId: todaysId(m.rideId), rideName: m.rideName, parkId: m.parkId,
                parkName: m.parkName, resort: m.resortRaw,
                expiresAt: now.addingTimeInterval(waitAlertLifetime).timeIntervalSince1970))
        }
        for e in epic where !e.segments.isEmpty {
            // Until the end of the watched day (Orlando)
            guard let noon = EpicDay.date(e.day), noon.addingTimeInterval(12 * 3600) > now else { continue }
            out.append(ServerWatch(
                id: e.watchId, kind: .epic, rideId: "epic-universe", rideName: "Epic Universe",
                parkId: "parky:universal-orlando", parkName: "Universal Epic Universe",
                resort: ParkGroup.universal.rawValue, expiresAt: noon.addingTimeInterval(12 * 3600).timeIntervalSince1970,
                day: e.day, segments: e.segments, names: NameList.format(e.names)))
        }
        for e in events {
            // Until the end of that night (park-local, Orlando)
            guard let noon = EpicDay.date(e.date), noon.addingTimeInterval(12 * 3600) > now else { continue }
            out.append(ServerWatch(
                id: e.id, kind: .event, rideId: "event-\(e.event)", rideName: e.name,
                parkId: "parky:\(e.resortKey)", parkName: "",
                resort: (e.resortKey == "universal-orlando" ? ParkGroup.universal : .disney).rawValue,
                expiresAt: noon.addingTimeInterval(12 * 3600).timeIntervalSince1970,
                day: e.date, event: e.event, resortKey: e.resortKey))
        }
        return out
    }

    /// The server takes the first ones up to its limit, so what this phone checks least well goes
    /// first: event nights (server only), then Epic days, then the rest by how fast they go stale.
    static func mostImportantFirst(_ watches: [ServerWatch]) -> [ServerWatch] {
        let order: [ServerWatch.Kind] = [.event, .epic, .ll, .wait, .reopen, .down]
        return order.flatMap { kind in watches.filter { $0.kind == kind } }
    }
}

// MARK: - Service

/// Instant alerts: a small server (server/, Deno Deploy) checks live data every minute and sends
/// Apple push notifications, so alerts don't wait for iOS's ≈hourly background refresh.
///
/// The app stays the source of truth: it uploads this phone's watches (Lightning Lane watches,
/// wait alerts, reopen watches) and applies what the server fired. While the server covers a
/// watch, the app's own checks skip it so you don't get two alerts.
///
/// This is what the rest of the app talks to. `AlertSyncEngine` does the sending: order, retries,
/// offline changes and what counts as covered.
@MainActor
@Observable
final class InstantAlertsService {
    static let shared = InstantAlertsService()

    nonisolated static let defaultServerURL = "https://thrilltrack-alerts.mattgottfried.deno.net"

    private let engine: AlertSyncEngine

    private init() {
        engine = AlertSyncEngine(
            defaults: .standard, defaultServerURL: Self.defaultServerURL, environment: Self.environment,
            hooks: .init(
                post: { url, body in
                    var request = URLRequest(url: url, timeoutInterval: 20)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = body
                    let (data, response) = try await URLSession.shared.data(for: request)
                    return .init(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
                },
                watches: { try Self.currentWatches() },
                apply: { Self.apply(states: $0) }))
    }

    private static var environment: String {
        #if DEBUG
        return "sandbox"      // Xcode builds use the development push environment
        #else
        return "production"   // TestFlight / App Store
        #endif
    }

    // MARK: State

    var isEnabled: Bool {
        get { engine.isEnabled }
        set {
            engine.setEnabled(newValue)
            guard newValue else { return }
            Task {
                await NotificationService.shared.requestAuthorization()
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    var serverURL: String {
        get { engine.serverURL }
        set { engine.setServerURL(newValue) }
    }

    var lastPushAt: Date? { engine.lastPushAt }
    var isSyncing: Bool { engine.isSyncing }

    /// True when the server has this watch and can push for it — local checks skip it.
    func covers(_ watchId: String) -> Bool { engine.covers(watchId) }

    /// For Settings: "Watching 3 alerts · synced 2 min ago"
    var statusText: String {
        if let problem = engine.serverError ?? engine.syncError { return problem }
        if engine.token == nil { return "Waiting for push registration…" }
        guard let lastSync = engine.lastSync else { return "Not synced yet" }
        return "\(engine.coverage.summary) · synced \(lastSync.formatted(.relative(presentation: .named)))"
    }

    /// For Settings: what the server isn't watching, and who is. nil when it has everything.
    var coverageNote: String? { engine.coverage.note }

    /// Turned off, but the server couldn't be told yet, so it can still send alerts
    var isWaitingToTurnOff: Bool { !engine.isEnabled && !engine.pendingUnregisters.isEmpty }

    var isHealthy: Bool {
        engine.serverError == nil && engine.syncError == nil && engine.token != nil
            && engine.lastSync != nil && engine.coverage.checkedOnPhone == 0
    }

    // MARK: Events

    /// App became active: re-register (tokens can change), sync, and finish anything left over
    /// from an earlier launch.
    func appBecameActive() {
        if isEnabled { UIApplication.shared.registerForRemoteNotifications() }
        engine.resume()
    }

    func didRegister(token: String) { engine.setToken(token) }

    func registrationFailed(_ message: String) {
        engine.noteRegistrationFailure("Couldn't register for push notifications: \(message)")
    }

    /// Something a watch depends on changed — sync soon (coalesces bursts).
    func watchesChanged() { engine.watchesChanged() }

    /// After a foreground refresh: keep the server's copy fresh without syncing every minute.
    func refreshIfStale() { engine.refreshIfStale() }

    func sync() async { await engine.syncNow() }

    /// Background refresh: waits for the sync, so iOS doesn't suspend the app halfway through it.
    func syncInBackground() async {
        if isEnabled {
            if engine.isStale { await engine.syncNow() }
        } else if isWaitingToTurnOff {
            await engine.syncNow()
        }
    }

    // MARK: What to send, and what comes back

    /// This phone's watches. Throws if any can't be read: a shorter list would delete the rest
    /// from the server.
    private static func currentWatches() throws -> [ServerWatch] {
        // The data store didn't open this launch: an empty list here doesn't mean there are no alerts
        guard PersistenceController.storageMode != .inMemory else { throw CocoaError(.fileReadUnknown) }
        let alerts = try PersistenceController.container.mainContext.fetch(FetchDescriptor<RideAlert>())
        let wishes = EpicReservationService.shared.activeWishes
        let members = wishes.isEmpty ? [] : try EpicPassMembers.load()
        return InstantAlertsPayload.mostImportantFirst(InstantAlertsPayload.watches(
            ll: LightningLaneWatchService.shared.watches.filter(\.isToday),
            alerts: alerts.filter(\.isActive).map(\.snapshot),
            reopen: ReopenWatchService.shared.watches,
            mustDo: MustDoDownService.isEnabled ? MustDoDownService.shared.rides : [],
            epic: wishes.map {
                EpicWatchSnapshot(wishId: $0.id, day: $0.day,
                                  segments: EpicAvailabilityService.segments(for: $0.memberKeys, members: members),
                                  names: $0.memberNames)
            },
            events: EventNightService.shared.watches,
            accessPass: AccessPass.held(at:)))
    }

    /// Mirror what the server already alerted about, so the app doesn't alert again. Reads the
    /// alerts as they are now: some may have been deleted while the request was out.
    private static func apply(states: [String: InstantAlertsSyncResponse.State]) {
        guard !states.isEmpty else { return }
        for watch in LightningLaneWatchService.shared.watches {
            if let start = states[watch.id.uuidString]?.lastNotifiedStart {
                LightningLaneWatchService.shared.markNotified(id: watch.id, returnStart: Date(timeIntervalSince1970: start))
            }
        }
        let context = PersistenceController.container.mainContext
        let alerts = (try? context.fetch(FetchDescriptor<RideAlert>())) ?? []
        var changed = false
        for alert in alerts where alert.isActive && states[alert.serverId]?.fired == true {
            alert.isActive = false
            changed = true
        }
        // If this doesn't save, the server says the same thing again on the next sync
        if changed { context.saveOrLog("alerts the server sent") }
        for watch in ReopenWatchService.shared.watches where states[watch.id.uuidString]?.fired == true {
            ReopenWatchService.shared.remove(id: watch.id)
        }
        MustDoDownService.shared.apply(serverIsDown: states.compactMapValues(\.isDown))
    }
}

// MARK: - App delegate (push token, quick actions)

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Hooks up Home Screen quick actions (cold launch here, warm via QuickActionSceneDelegate)
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.handle(item) }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = QuickActionSceneDelegate.self
        return config
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in InstantAlertsService.shared.didRegister(token: hex) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in InstantAlertsService.shared.registrationFailed(message) }
    }
}
