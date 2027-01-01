import Foundation
import Observation

// Keeps the alert server's copy of this phone's watches right, whatever happens in between: no
// signal, quick on/off taps, a new push token, the app being closed. Foundation only, with the
// network, clock and storage passed in, so every one of those cases is unit tested
// (`AlertSyncEngineTests`). `InstantAlertsService` is the app's way in.

// MARK: - What the server is told

/// One watch as the alert server (server/logic.ts) expects it. Field names must match.
struct ServerWatch: Codable, Equatable {
    enum Kind: String, Codable { case ll, wait, reopen, down, epic, event }

    var id: String
    var kind: Kind
    var rideId: String
    var rideName: String
    var parkId: String
    var parkName: String
    var resort: String
    /// Epoch seconds
    var expiresAt: Double
    // ll
    var passLabel: String?
    var bookingAppName: String?
    var windowStart: Double?
    var windowEnd: Double?
    // wait
    var threshold: Int?
    var accessPass: String?
    // epic — Epic Universe watched day (server checks Parky's Pass Member calendar)
    var day: String?
    var segments: [String]?
    var names: String?
    // event — a sold-out event night (server checks Parky's event list)
    var event: String?
    var resortKey: String?
}

struct InstantAlertsSyncRequest: Encodable {
    var deviceId: String
    var token: String
    var environment: String
    var timeZone: String
    var watches: [ServerWatch]
}

struct InstantAlertsSyncResponse: Decodable {
    struct State: Decodable, Equatable {
        var lastNotifiedStart: Double?
        var fired: Bool?
        var isDown: Bool?
    }
    var ok: Bool?
    var error: String?
    var watching: Int?
    /// The watches the server will check. Servers from before January 2027 don't send it.
    var acceptedIds: [String]?
    var states: [String: State]?
    var lastError: String?
    var lastPushAt: Double?
}

// MARK: - Coverage (pure)

/// Which of this phone's watches the server really has. The phone checks all the others itself.
struct AlertCoverage: Codable, Equatable {
    private(set) var accepted: Set<String> = []
    private(set) var sent = 0
    /// Event nights the server didn't take. Only the server can check those.
    private(set) var missedEventNights = 0

    static let none = AlertCoverage()

    private init() {}

    init(sent watches: [ServerWatch], response: InstantAlertsSyncResponse) {
        let ids = Set(watches.map(\.id))
        if let acknowledged = response.acceptedIds {
            accepted = ids.intersection(acknowledged)
        } else if response.watching == watches.count {
            accepted = ids   // an older server that kept every one
        }
        // An older server that dropped some doesn't say which, so none count as covered
        sent = ids.count
        missedEventNights = watches.filter { $0.kind == .event && !accepted.contains($0.id) }.count
    }

    var checkedOnPhone: Int { sent - accepted.count }

    /// "Watching 60 of 61 alerts"
    var summary: String {
        if checkedOnPhone > 0 { return "Watching \(accepted.count) of \(sent) alerts" }
        return sent == 1 ? "Watching 1 alert" : "Watching \(sent) alerts"
    }

    /// For Settings, when the server isn't watching everything
    var note: String? {
        guard checkedOnPhone > 0 else { return nil }
        let rest = checkedOnPhone == 1 ? "1 alert" : "\(checkedOnPhone) alerts"
        var text = "The server didn't take \(rest). ThrillTrack checks "
            + (checkedOnPhone == 1 ? "it" : "them") + " on this phone instead, so "
            + (checkedOnPhone == 1 ? "it" : "they") + " can arrive later."
        if missedEventNights > 0 {
            text += " Event night tickets can only be checked by the server: remove an alert you don't need to make room."
        }
        return text
    }
}

// MARK: - Retry timing (pure)

enum SyncBackoff {
    /// After this many in a row, wait for something to change or for the next regular sync
    static let maxRetries = 8
    static let longest: TimeInterval = 300

    /// 5 s, 10 s, 20 s… up to 5 minutes, ±20% so phones don't all come back at the same moment
    static func delay(afterFailures failures: Int, jitter: Double = .random(in: 0.8...1.2)) -> TimeInterval? {
        guard (1...maxRetries).contains(failures) else { return nil }
        return min(longest, 5 * pow(2, Double(failures - 1))) * jitter
    }

    /// Busy, full or restarting: worth trying again. Any other 4xx would only be refused again.
    static func isWorthRetrying(status: Int) -> Bool {
        status >= 500 || [408, 425, 429].contains(status)
    }
}

// MARK: - Engine

/// One request at a time. Whatever changes while a request is out is sent in the next one, and an
/// answer that arrives after the alerts were turned off, the push token changed or the server
/// address changed is ignored.
@MainActor
@Observable
final class AlertSyncEngine {
    struct Reply {
        var data: Data
        var status: Int
    }

    struct Hooks {
        /// POST this JSON
        var post: @MainActor (URL, Data) async throws -> Reply
        /// This phone's watches right now. Throw if they can't all be read: nothing is sent then,
        /// so the server keeps the ones it has.
        var watches: @MainActor () throws -> [ServerWatch]
        /// What the server already alerted about
        var apply: @MainActor ([String: InstantAlertsSyncResponse.State]) -> Void
        var sleep: @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
        var now: @MainActor () -> Date = { Date() }
    }

    /// The server's copy counts only if it's this recent
    static let coverageWindow: TimeInterval = 3 * 3600
    static let staleAfter: TimeInterval = 10 * 60
    /// Bursts of changes (several rides starred in a row) go out together
    static let debounce: TimeInterval = 1
    /// The server forgets a silent phone by itself after this long
    static let unregisterLifetime: TimeInterval = 30 * 86_400

    private(set) var isEnabled: Bool
    private(set) var serverURL: String
    private(set) var token: String?
    private(set) var coverage: AlertCoverage
    private(set) var lastSync: Date?
    private(set) var lastPushAt: Date?
    private(set) var isSyncing = false
    private(set) var syncError: String?
    /// Delivery problem reported by the server (e.g. Apple rejected the token)
    private(set) var serverError: String?

    /// Random per-install id; the server stores watches under it.
    let deviceId: String
    private let environment: String
    private let defaultServerURL: String
    private let defaults: UserDefaults
    private let hooks: Hooks

    /// Servers still to be told "forget this phone" → since when. Kept across launches.
    private(set) var pendingUnregisters: [String: Date]
    /// Where the last sync was sent, whether or not an answer came back
    @ObservationIgnored private var registeredServer: String?
    /// Something changed since the last request went out
    @ObservationIgnored private var needsSync = false
    /// Goes up when an answer that's still on its way would no longer be about this phone's setup
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var syncFailures = 0
    @ObservationIgnored private var unregisterFailures = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var worker: Task<Void, Never>?

    private enum Key {
        static let enabled = "instantAlertsEnabled"
        static let serverURL = "instantAlertsServerURL"
        static let token = "apnsDeviceToken"
        static let deviceId = "instantAlertsDeviceId"
        static let lastSync = "instantAlertsLastSync"
        static let serverError = "instantAlertsServerError"
        static let coverage = "instantAlertsCoverage"
        static let pendingUnregisters = "instantAlertsPendingUnregister"
        static let registeredServer = "instantAlertsRegisteredServer"
        /// Before acceptedIds: everything sent, whether or not the server kept it
        static let oldSyncedIds = "instantAlertsSyncedIds"
    }

    init(defaults: UserDefaults, defaultServerURL: String, environment: String, hooks: Hooks) {
        self.defaults = defaults
        self.defaultServerURL = defaultServerURL
        self.environment = environment
        self.hooks = hooks
        isEnabled = defaults.bool(forKey: Key.enabled)
        serverURL = defaults.string(forKey: Key.serverURL) ?? defaultServerURL
        token = defaults.string(forKey: Key.token)
        lastSync = defaults.object(forKey: Key.lastSync) as? Date
        serverError = defaults.string(forKey: Key.serverError)
        coverage = defaults.data(forKey: Key.coverage)
            .flatMap { try? JSONDecoder().decode(AlertCoverage.self, from: $0) } ?? .none
        pendingUnregisters = defaults.dictionary(forKey: Key.pendingUnregisters) as? [String: Date] ?? [:]
        registeredServer = defaults.string(forKey: Key.registeredServer)
        defaults.removeObject(forKey: Key.oldSyncedIds)
        if let id = defaults.string(forKey: Key.deviceId) {
            deviceId = id
        } else {
            deviceId = UUID().uuidString
            defaults.set(deviceId, forKey: Key.deviceId)
        }
    }

    // MARK: Coverage

    /// True when the server has this watch and can push for it, so local checks skip it.
    func covers(_ watchId: String) -> Bool {
        guard isEnabled, token != nil, serverError == nil, let lastSync,
              hooks.now().timeIntervalSince(lastSync) < Self.coverageWindow else { return false }
        return coverage.accepted.contains(watchId)
    }

    // MARK: Changes

    func setEnabled(_ on: Bool) {
        guard on != isEnabled else { return }
        isEnabled = on
        defaults.set(on, forKey: Key.enabled)
        generation += 1
        syncFailures = 0
        unregisterFailures = 0
        if on {
            // The next sync replaces whatever that server still has
            if let server { setPendingUnregister(server, since: nil) }
            needsSync = true
            schedule(after: Self.debounce)
        } else {
            needsSync = false
            forgetSync()
            syncError = nil
            setServerError(nil)
            if let server = registeredServer ?? server { setPendingUnregister(server, since: hooks.now()) }
            schedule(after: 0)
        }
    }

    func setToken(_ new: String) {
        if new != token {
            token = new
            defaults.set(new, forKey: Key.token)
            generation += 1
            // The server still has the old one, which Apple may no longer deliver to
            forgetSync()
            setServerError(nil)
        }
        watchesChanged()
    }

    /// Saved as typed, so nothing is sent until the next sync.
    func setServerURL(_ new: String) {
        guard new != serverURL else { return }
        serverURL = new
        defaults.set(new, forKey: Key.serverURL)
        generation += 1
        needsSync = isEnabled
    }

    /// Something a watch depends on changed: sync soon.
    func watchesChanged() {
        guard isEnabled else { return }
        needsSync = true
        schedule(after: Self.debounce)
    }

    func noteRegistrationFailure(_ message: String) { syncError = message }

    /// The app opened: pick up what an earlier launch couldn't send.
    func resume() {
        syncFailures = 0
        unregisterFailures = 0
        if isEnabled { watchesChanged() } else if nextUnregister != nil { schedule(after: 0) }
    }

    var isStale: Bool { lastSync.map { hooks.now().timeIntervalSince($0) > Self.staleAfter } ?? true }

    /// After a foreground refresh: keeps the server's copy fresh without syncing every minute.
    func refreshIfStale() {
        if isEnabled, isStale { watchesChanged() }
    }

    /// Sends now and waits for it. Joins a request that's already out, then sends what changed since.
    func syncNow() async {
        needsSync = isEnabled
        await start().value
    }

    /// Until nothing is running or waiting to run (tests, and background refresh)
    func waitUntilIdle() async {
        while let task = worker ?? timer { await task.value }
    }

    // MARK: Worker

    private func schedule(after delay: TimeInterval) {
        guard worker == nil else { return }   // it looks for more work when its request ends
        timer?.cancel()
        timer = Task {
            try? await hooks.sleep(delay)
            guard !Task.isCancelled else { return }
            timer = nil
            start()
        }
    }

    @discardableResult
    private func start() -> Task<Void, Never> {
        if let worker { return worker }
        timer?.cancel()
        timer = nil
        let task = Task { await work() }
        worker = task
        return task
    }

    private enum Outcome { case done, retry, stop }

    private func work() async {
        var retryAfter: TimeInterval?
        loop: while true {
            if isEnabled, needsSync, token != nil {
                switch await sync() {
                case .done:
                    syncFailures = 0
                case .retry:
                    syncFailures += 1
                    retryAfter = SyncBackoff.delay(afterFailures: syncFailures)
                    break loop
                case .stop:
                    break loop
                }
            } else if let server = nextUnregister {
                if await unregister(from: server) {
                    unregisterFailures = 0
                } else {
                    unregisterFailures += 1
                    retryAfter = SyncBackoff.delay(afterFailures: unregisterFailures)
                    break loop
                }
            } else {
                break
            }
        }
        worker = nil
        if let retryAfter { schedule(after: retryAfter) }
    }

    // MARK: Sync

    private func sync() async -> Outcome {
        guard let server, let url = Self.endpoint("v1/sync", on: server) else {
            fail("That server address isn't valid. Using on-phone checks.")
            return .stop
        }
        let watches: [ServerWatch]
        let body: Data
        do {
            watches = try hooks.watches()
            body = try JSONEncoder().encode(InstantAlertsSyncRequest(
                deviceId: deviceId, token: token ?? "", environment: environment,
                timeZone: TimeZone.current.identifier, watches: watches))
        } catch {
            fail("Couldn't read your alerts, so the server kept the ones it has. ThrillTrack will try again.")
            return .retry
        }

        needsSync = false
        let generation = self.generation
        if let old = registeredServer, old != server { setPendingUnregister(old, since: hooks.now()) }
        setPendingUnregister(server, since: nil)
        setRegisteredServer(server)
        isSyncing = true
        defer { isSyncing = false }

        do {
            let reply = try await hooks.post(url, body)
            guard generation == self.generation else { return .done }   // about an earlier setup
            let response = try? JSONDecoder().decode(InstantAlertsSyncResponse.self, from: reply.data)
            guard reply.status == 200, let response, response.ok != false else {
                fail("Alert server: \(response?.error ?? "error \(reply.status)"). Using on-phone checks.")
                let refused = reply.status != 200 && !SyncBackoff.isWorthRetrying(status: reply.status)
                return refused ? .stop : .retry
            }
            syncError = nil
            setServerError(response.lastError)
            lastPushAt = response.lastPushAt.map(Date.init(timeIntervalSince1970:))
            setLastSync(hooks.now())
            setCoverage(AlertCoverage(sent: watches, response: response))
            hooks.apply(response.states ?? [:])
            return .done
        } catch {
            guard generation == self.generation else { return .done }
            fail("Can't reach the alert server — using on-phone checks. (\(error.localizedDescription))")
            return .retry
        }
    }

    /// Nothing counts as covered until a sync gets through, so the phone's own checks take over.
    private func fail(_ message: String) {
        needsSync = true
        syncError = message
        setCoverage(.none)
    }

    // MARK: Unregister

    private var nextUnregister: String? {
        guard !pendingUnregisters.isEmpty, unregisterFailures <= SyncBackoff.maxRetries else { return nil }
        let cutoff = hooks.now().addingTimeInterval(-Self.unregisterLifetime)
        for (server, since) in pendingUnregisters where since < cutoff { setPendingUnregister(server, since: nil) }
        return pendingUnregisters.min { $0.value < $1.value }?.key
    }

    /// False = try again later
    private func unregister(from server: String) async -> Bool {
        guard let url = Self.endpoint("v1/unregister", on: server),
              let body = try? JSONEncoder().encode(["deviceId": deviceId]) else {
            setPendingUnregister(server, since: nil)
            return true
        }
        guard let reply = try? await hooks.post(url, body),
              !SyncBackoff.isWorthRetrying(status: reply.status) else { return false }
        setPendingUnregister(server, since: nil)
        if registeredServer == server { setRegisteredServer(nil) }
        return true
    }

    // MARK: Server address

    private var server: String? {
        let typed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = typed.isEmpty ? defaultServerURL : typed
        return Self.endpoint("", on: base) == nil ? nil : base
    }

    private static func endpoint(_ path: String, on base: String) -> URL? {
        guard let url = URL(string: base), url.scheme == "https" || url.scheme == "http", url.host != nil else { return nil }
        return path.isEmpty ? url : url.appendingPathComponent(path)
    }

    // MARK: Saved state

    private func forgetSync() {
        setLastSync(nil)
        setCoverage(.none)
    }

    private func setLastSync(_ date: Date?) {
        lastSync = date
        defaults.set(date, forKey: Key.lastSync)
    }

    private func setCoverage(_ new: AlertCoverage) {
        guard new != coverage else { return }
        coverage = new
        defaults.set(try? JSONEncoder().encode(new), forKey: Key.coverage)
    }

    private func setServerError(_ message: String?) {
        serverError = message
        defaults.set(message, forKey: Key.serverError)
    }

    private func setPendingUnregister(_ server: String, since: Date?) {
        guard pendingUnregisters[server] != since else { return }
        pendingUnregisters[server] = since
        defaults.set(pendingUnregisters, forKey: Key.pendingUnregisters)
    }

    private func setRegisteredServer(_ server: String?) {
        guard registeredServer != server else { return }
        registeredServer = server
        defaults.set(server, forKey: Key.registeredServer)
    }
}
