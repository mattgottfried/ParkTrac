import XCTest
@testable import ParkTrac

/// The phone ↔ alert server conversation: one request at a time, nothing lost offline, and only
/// what the server acknowledged counts as covered.
@MainActor
final class AlertSyncEngineTests: XCTestCase {

    private struct Offline: Error {}

    /// Stands in for the server and the phone's alerts.
    @MainActor
    private final class World {
        struct Request: Equatable { var path: String; var host: String; var ids: [String]; var token: String? }

        let defaults: UserDefaults
        let suite = "sync-\(UUID().uuidString)"
        var requests: [Request] = []
        var watches: [ServerWatch] = []
        var canReadAlerts = true
        var online = true
        /// Overrides the normal answer
        var answer: ((Request) throws -> (Int, [String: Any]))?
        var applied: [[String: InstantAlertsSyncResponse.State]] = []
        var sleeps: [TimeInterval] = []
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        /// While true, requests wait until `release()`
        var holdRequests = false
        var running = 0
        var mostAtOnce = 0
        private var held: [CheckedContinuation<Void, Never>] = []

        init() { defaults = UserDefaults(suiteName: suite)! }

        func engine() -> AlertSyncEngine {
            AlertSyncEngine(defaults: defaults, defaultServerURL: "https://alerts.example", environment: "sandbox",
                            hooks: .init(
                                post: { url, body in try await self.post(url, body) },
                                watches: {
                                    guard self.canReadAlerts else { throw Offline() }
                                    return self.watches
                                },
                                apply: { self.applied.append($0) },
                                sleep: { self.sleeps.append($0) },
                                now: { self.now }))
        }

        private func post(_ url: URL, _ body: Data) async throws -> AlertSyncEngine.Reply {
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
            let list = json["watches"] as? [[String: Any]] ?? []
            let request = Request(path: url.lastPathComponent, host: url.host ?? "",
                                  ids: list.compactMap { $0["id"] as? String }, token: json["token"] as? String)
            requests.append(request)
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            defer { running -= 1 }
            if holdRequests { await withCheckedContinuation { held.append($0) } }
            guard online else { throw Offline() }
            let (status, reply) = try answer?(request) ?? (200, [
                "ok": true, "watching": request.ids.count, "acceptedIds": request.ids, "states": [String: Any](),
            ])
            return .init(data: try JSONSerialization.data(withJSONObject: reply), status: status)
        }

        /// Lets every waiting request finish, and later ones through
        func release() {
            holdRequests = false
            let waiting = held
            held = []
            waiting.forEach { $0.resume() }
        }

        func untilRequest(_ count: Int) async {
            for _ in 0..<1000 where requests.count < count { await Task.yield() }
            XCTAssertGreaterThanOrEqual(requests.count, count)
        }

        var syncs: [Request] { requests.filter { $0.path == "sync" } }
        var paths: [String] { requests.map(\.path) }
    }

    private func watch(_ id: String, kind: ServerWatch.Kind = .wait) -> ServerWatch {
        ServerWatch(id: id, kind: kind, rideId: "r", rideName: "Ride", parkId: "p", parkName: "Park",
                    resort: "Walt Disney World", expiresAt: 1_900_000_000)
    }

    private func response(_ json: String) throws -> InstantAlertsSyncResponse {
        try JSONDecoder().decode(InstantAlertsSyncResponse.self, from: Data(json.utf8))
    }

    /// Turned on, registered with Apple and synced once
    private func syncedEngine(_ world: World, watches: [String] = ["a"]) async -> AlertSyncEngine {
        world.watches = watches.map { watch($0) }
        let engine = world.engine()
        engine.setEnabled(true)
        engine.setToken("t1")
        await engine.waitUntilIdle()
        world.requests = []
        world.sleeps = []
        return engine
    }

    // MARK: Coverage

    func testOnlyAcknowledgedWatchesAreCovered() async {
        let world = World()
        let sixtyOne = (0..<61).map { "w\($0)" }
        world.answer = { request in
            (200, ["ok": true, "watching": 60, "acceptedIds": Array(request.ids.prefix(60))])
        }
        let engine = await syncedEngine(world, watches: sixtyOne)
        XCTAssertTrue(engine.covers("w0"))
        XCTAssertTrue(engine.covers("w59"))
        XCTAssertFalse(engine.covers("w60"), "the phone keeps checking this one")
        XCTAssertEqual(engine.coverage.summary, "Watching 60 of 61 alerts")
        XCTAssertEqual(engine.coverage.note?.contains("1 alert"), true)
    }

    func testOlderServerCoversOnlyWhenItKeptEverything() throws {
        let sent = [watch("a"), watch("b")]
        let all = AlertCoverage(sent: sent, response: try response(#"{"ok":true,"watching":2}"#))
        XCTAssertEqual(all.accepted, ["a", "b"])
        XCTAssertNil(all.note)
        // It dropped one without saying which: check both here
        let some = AlertCoverage(sent: sent, response: try response(#"{"ok":true,"watching":1}"#))
        XCTAssertEqual(some.accepted, [])
        XCTAssertEqual(some.checkedOnPhone, 2)
    }

    func testAcknowledgingSomethingWeDidntSendMeansNothing() throws {
        let coverage = AlertCoverage(sent: [watch("a")], response: try response(#"{"watching":2,"acceptedIds":["a","zzz"]}"#))
        XCTAssertEqual(coverage.accepted, ["a"])
        XCTAssertEqual(coverage.summary, "Watching 1 alert")
    }

    func testEventNightsTheServerMissedAreCalledOut() throws {
        let sent = [watch("a"), watch("party", kind: .event)]
        let coverage = AlertCoverage(sent: sent, response: try response(#"{"watching":1,"acceptedIds":["a"]}"#))
        XCTAssertEqual(coverage.missedEventNights, 1)
        XCTAssertEqual(coverage.note?.contains("Event night"), true)
    }

    func testCoverageSurvivesARelaunchButNotForever() async {
        let world = World()
        _ = await syncedEngine(world)
        let relaunched = world.engine()
        XCTAssertTrue(relaunched.covers("a"))
        world.now += AlertSyncEngine.coverageWindow + 1
        XCTAssertFalse(relaunched.covers("a"))
    }

    // MARK: One at a time

    func testChangesDuringASyncGoOutTogetherAfterIt() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.holdRequests = true
        engine.watchesChanged()
        await world.untilRequest(1)
        for id in ["b", "c", "d"] {
            world.watches.append(watch(id))
            engine.watchesChanged()
        }
        XCTAssertEqual(world.requests.count, 1, "still waiting for the first")
        world.release()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.map(\.ids), [["a"], ["a", "b", "c", "d"]])
        XCTAssertEqual(world.mostAtOnce, 1)
        XCTAssertTrue(engine.covers("d"))
    }

    func testABurstOfChangesIsOneRequest() async {
        let world = World()
        let engine = await syncedEngine(world)
        for _ in 0..<10 { engine.watchesChanged() }
        await engine.waitUntilIdle()
        XCTAssertEqual(world.requests.count, 1)
    }

    func testSyncNowWaitsForTheLatestWatches() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.holdRequests = true
        engine.watchesChanged()
        await world.untilRequest(1)
        world.watches.append(watch("b"))
        let now = Task { await engine.syncNow() }
        await Task.yield()
        world.release()
        await now.value
        XCTAssertTrue(engine.covers("b"))
        XCTAssertEqual(world.mostAtOnce, 1)
    }

    // MARK: Failures

    func testFailureHandsBackToThePhoneThenRetries() async {
        let world = World()
        let engine = await syncedEngine(world)
        var failuresLeft = 3
        var coveredWhileFailing = false
        world.answer = { request in
            coveredWhileFailing = coveredWhileFailing || (failuresLeft < 3 && engine.covers("a"))
            guard failuresLeft == 0 else { failuresLeft -= 1; throw Offline() }
            return (200, ["ok": true, "acceptedIds": request.ids])
        }
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertFalse(coveredWhileFailing, "on-phone checks run until a sync gets through")
        XCTAssertEqual(world.syncs.count, 4)
        XCTAssertTrue(engine.covers("a"))
        XCTAssertNil(engine.syncError)
        // The debounce, then 5, 10 and 20 seconds (±20%)
        XCTAssertEqual(world.sleeps.count, 4)
        for (slept, wanted) in zip(world.sleeps.dropFirst(), [5.0, 10, 20]) {
            XCTAssertEqual(slept, wanted, accuracy: wanted * 0.2 + 0.001)
        }
    }

    func testRetriesAreBounded() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.online = false
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.count, 1 + SyncBackoff.maxRetries)
        XCTAssertFalse(engine.covers("a"))
        XCTAssertNotNil(engine.syncError)
        // The next regular sync still tries
        world.online = true
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertTrue(engine.covers("a"))
    }

    func testBackoffTiming() {
        let delays = (1...SyncBackoff.maxRetries).map { SyncBackoff.delay(afterFailures: $0, jitter: 1) }
        XCTAssertEqual(delays, [5, 10, 20, 40, 80, 160, 300, 300])
        XCTAssertNil(SyncBackoff.delay(afterFailures: SyncBackoff.maxRetries + 1))
        XCTAssertNil(SyncBackoff.delay(afterFailures: 0))
    }

    func testARefusalIsntRepeatedButAFullServerIs() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.answer = { _ in (400, ["error": "bad token"]) }
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.count, 1)
        XCTAssertEqual(engine.syncError?.contains("bad token"), true)
        XCTAssertFalse(engine.covers("a"))

        world.requests = []
        world.answer = { _ in (503, ["error": "server full"]) }
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.count, 1 + SyncBackoff.maxRetries)
    }

    func testAWiFiLoginPageIsntASuccess() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.answer = { _ in (200, ["ok": false, "error": "sign in"]) }
        await engine.syncNow()
        XCTAssertFalse(engine.covers("a"))
    }

    func testUnreadableAlertsNeverReplaceTheServersCopy() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.canReadAlerts = false
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.requests, [], "an empty list would delete every alert on the server")
        XCTAssertNotNil(engine.syncError)
        world.canReadAlerts = true
        engine.watchesChanged()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.map(\.ids), [["a"]])
    }

    // MARK: Turning off

    func testTurnedOffOfflineIsFinishedByTheNextLaunch() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.online = false
        engine.setEnabled(false)
        XCTAssertFalse(engine.covers("a"), "off right away")
        await engine.waitUntilIdle()
        XCTAssertEqual(world.paths, Array(repeating: "unregister", count: 1 + SyncBackoff.maxRetries))

        world.requests = []
        world.online = true
        let relaunched = world.engine()
        XCTAssertFalse(relaunched.isEnabled)
        relaunched.resume()
        await relaunched.waitUntilIdle()
        XCTAssertEqual(world.paths, ["unregister"])
        XCTAssertTrue(relaunched.pendingUnregisters.isEmpty)

        world.requests = []
        let again = world.engine()
        again.resume()
        await again.waitUntilIdle()
        XCTAssertEqual(world.requests, [], "done once")
    }

    func testAnAnswerAfterTurningOffDoesntTurnAlertsBackOn() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.answer = { request in
            request.path == "sync"
                ? (200, ["ok": true, "acceptedIds": request.ids, "states": ["a": ["fired": true]], "lastError": "old"])
                : (200, ["ok": true])
        }
        world.applied = []
        world.holdRequests = true
        engine.watchesChanged()
        await world.untilRequest(1)
        engine.setEnabled(false)
        world.release()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.paths, ["sync", "unregister"], "unregister goes last, so the server forgets")
        XCTAssertEqual(world.applied, [], "the late answer is ignored")
        XCTAssertNil(engine.lastSync)
        XCTAssertNil(engine.serverError)
        XCTAssertEqual(engine.coverage, .none)
        XCTAssertFalse(engine.covers("a"))
    }

    func testQuickOffAndOnEndsRegistered() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.holdRequests = true
        engine.setEnabled(false)
        await world.untilRequest(1)   // unregister is out
        engine.setEnabled(true)
        engine.setEnabled(false)
        engine.setEnabled(true)
        world.release()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.paths, ["unregister", "sync"])
        XCTAssertEqual(world.mostAtOnce, 1)
        XCTAssertTrue(engine.covers("a"))
        XCTAssertTrue(engine.pendingUnregisters.isEmpty)
    }

    func testOffThenOnWhileOfflineOnlySyncs() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.online = false
        engine.setEnabled(false)
        await engine.waitUntilIdle()
        world.online = true
        world.requests = []
        engine.setEnabled(true)
        await engine.waitUntilIdle()
        XCTAssertEqual(world.paths, ["sync"], "nothing left to unregister")
        XCTAssertTrue(engine.covers("a"))
    }

    func testAnUnregisterThatNeverGetsThroughIsDroppedAfterAMonth() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.online = false
        engine.setEnabled(false)
        await engine.waitUntilIdle()
        world.requests = []
        world.now += AlertSyncEngine.unregisterLifetime + 1
        engine.resume()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.requests, [], "the server has expired it by now")
        XCTAssertTrue(engine.pendingUnregisters.isEmpty)
    }

    // MARK: Token and server changes

    func testANewTokenDropsTheOldAnswerAndSyncsAgain() async {
        let world = World()
        let engine = await syncedEngine(world)
        world.answer = { request in
            (200, ["ok": true, "acceptedIds": request.ids,
                   "lastError": request.token == "t1" ? "Apple rejected this phone's push token" : NSNull()])
        }
        world.holdRequests = true
        engine.watchesChanged()
        await world.untilRequest(1)
        engine.setToken("t2")
        XCTAssertFalse(engine.covers("a"), "the server still has the old token")
        world.release()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.syncs.map(\.token), ["t1", "t2"])
        XCTAssertNil(engine.serverError, "that was about the old token")
        XCTAssertTrue(engine.covers("a"))
    }

    func testNothingIsSentWithoutATokenOrWhileOff() async {
        let world = World()
        world.watches = [watch("a")]
        let engine = world.engine()
        engine.setToken("t1")
        engine.refreshIfStale()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.requests, [])

        let other = World()
        let noToken = other.engine()
        noToken.setEnabled(true)
        await noToken.syncNow()
        XCTAssertEqual(other.requests, [])
        XCTAssertFalse(noToken.covers("a"))
    }

    func testChangingServersForgetsThePhoneOnTheOldOne() async {
        let world = World()
        let engine = await syncedEngine(world)
        engine.setServerURL("https://mine.exa")
        engine.setServerURL("https://mine.example")
        XCTAssertEqual(world.requests, [], "nothing goes to a half-typed address")
        await engine.syncNow()
        XCTAssertEqual(world.requests.map { "\($0.host)/\($0.path)" },
                       ["mine.example/sync", "alerts.example/unregister"])
        XCTAssertTrue(engine.covers("a"))
    }

    func testABadServerAddressSaysSo() async {
        let world = World()
        let engine = await syncedEngine(world)
        engine.setServerURL("not a server")
        await engine.syncNow()
        XCTAssertEqual(world.requests, [])
        XCTAssertNotNil(engine.syncError)
        XCTAssertFalse(engine.covers("a"))
    }

    func testRefreshOnlySyncsWhenTheLastOneIsOld() async {
        let world = World()
        let engine = await syncedEngine(world)
        engine.refreshIfStale()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.requests, [])
        world.now += AlertSyncEngine.staleAfter + 1
        engine.refreshIfStale()
        await engine.waitUntilIdle()
        XCTAssertEqual(world.paths, ["sync"])
    }
}
