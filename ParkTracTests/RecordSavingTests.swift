import XCTest
import SwiftData
@testable import ParkTrac

/// An empty copy of the app's data in memory. Keep the container for as long as its context is used.
@MainActor
func makeTestContainer() throws -> ModelContainer {
    let schema = Schema(PersistenceController.userModels + PersistenceController.telemetryModels)
    return try ModelContainer(for: schema, configurations: [
        ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
}

/// Saves that fail: nothing is lost, nothing is added twice, and nothing else is undone.
@MainActor
final class RecordSavingTests: XCTestCase {

    private let diskFull = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)

    private func count<T: PersistentModel>(_ type: T.Type, _ container: ModelContainer) throws -> Int {
        // A new context sees only what was really saved
        try ModelContext(container).fetchCount(FetchDescriptor<T>())
    }

    private func plan(_ title: String) -> PlanItem {
        PlanItem(title: title, kind: "ride", rideId: title, parkName: "EPCOT", resort: ParkGroup.disney.rawValue)
    }

    // MARK: Adding

    func testAFailedAddTakesOutOnlyTheNewRecordAndARetryAddsItOnce() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let existing = plan("Soarin'")
        try context.insertAndSave(existing)

        // Two changes the guest hasn't saved yet
        existing.isDone = true
        context.insert(plan("Test Track"))

        try RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertThrowsError(try context.insertAndSave(plan("Frozen Ever After")))
        }
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<PlanItem>()).map(\.title)), ["Soarin'", "Test Track"])
        XCTAssertTrue(existing.isDone)
        XCTAssertEqual(try count(PlanItem.self, container), 1, "nothing may be saved by a failed save")

        try context.insertAndSave(plan("Frozen Ever After"))
        let saved = try ModelContext(container).fetch(FetchDescriptor<PlanItem>())
        XCTAssertEqual(saved.map(\.title).sorted(), ["Frozen Ever After", "Soarin'", "Test Track"])
        XCTAssertEqual(saved.first { $0.title == "Soarin'" }?.isDone, true)
    }

    /// Not simulated: the store on disk really refuses to be written.
    func testAStoreThatRefusesWrites() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "readonly.store")
        let schema = Schema([PlanItem.self])
        _ = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none)])
        let context = container.mainContext
        context.autosaveEnabled = false
        XCTAssertThrowsError(try context.insertAndSave(plan("Soarin'")))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlanItem>()), 0)
    }

    // MARK: Really refused

    /// An app's store on disk, as the phone has it
    private func makeDiskContainer() throws -> ModelContainer {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let schema = Schema([PlanItem.self, RideLog.self])
        return try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: folder.appending(path: "app.store"), cloudKitDatabase: .none)])
    }

    /// No file can grow while `work` runs, so the store itself refuses the save, as on a full disk.
    /// A simulated failure stops before the store, and so misses what the store does with it.
    private func withFullDisk(_ work: () throws -> Void) rethrows {
        signal(SIGXFSZ, SIG_IGN)
        var usual = rlimit()
        getrlimit(RLIMIT_FSIZE, &usual)
        var full = usual
        full.rlim_cur = 1
        setrlimit(RLIMIT_FSIZE, &full)
        defer { setrlimit(RLIMIT_FSIZE, &usual) }
        try work()
    }

    private func saved(_ container: ModelContainer) throws -> [String] {
        try ModelContext(container).fetch(FetchDescriptor<PlanItem>()).map { $0.title + ($0.isDone ? " (done)" : "") }.sorted()
    }

    func testARetryAfterAFullDiskAddsTheRecordOnce() throws {
        let container = try makeDiskContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        try context.insertAndSave(plan("Soarin'"))

        try withFullDisk {
            XCTAssertThrowsError(try context.insertAndSave(plan("Test Track")))
            XCTAssertThrowsError(try context.insertAndSave(plan("Test Track")))
        }
        XCTAssertEqual(try saved(container), ["Soarin'"])

        // Nothing is read from `context` before this: reading it clears what the refused save left
        // behind, and would hide a second copy
        try context.insertAndSave(plan("Test Track"))
        XCTAssertEqual(try saved(container), ["Soarin'", "Test Track"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlanItem>()), 2)
    }

    func testARefusedRecordIsNotSavedWithTheNextChange() throws {
        let container = try makeDiskContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let existing = plan("Soarin'")
        try context.insertAndSave(existing)

        try withFullDisk { XCTAssertThrowsError(try context.insertAndSave(plan("Test Track"))) }
        existing.isDone = true
        try context.save()   // as an automatic save does
        XCTAssertEqual(try saved(container), ["Soarin' (done)"])
    }

    /// The banner's Try Again saves what is still waiting, new records included
    func testTryingAgainAfterAFullDiskSavesAWaitingRecordOnce() throws {
        let container = try makeDiskContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        defer { SaveFailureCenter.shared.dismiss() }

        context.insert(plan("Soarin'"))
        try withFullDisk {
            XCTAssertFalse(context.saveOrReport("Your plan"))
            XCTAssertFalse(context.saveOrReport("Your plan"))
        }
        XCTAssertTrue(context.saveOrReport("Your plan"))
        XCTAssertEqual(try saved(container), ["Soarin'"])
    }

    func testChangesThatWereWaitingSurviveAFullDiskAndTheRetry() throws {
        let container = try makeDiskContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let changed = plan("Soarin'"), removed = plan("Living with the Land")
        try context.insertAndSave([changed, removed])

        changed.isDone = true
        context.delete(removed)
        try withFullDisk { XCTAssertThrowsError(try context.insertAndSave(plan("Test Track"))) }
        XCTAssertTrue(changed.isDone)
        XCTAssertEqual(try saved(container), ["Living with the Land", "Soarin'"], "nothing may be saved by a refused save")

        try context.insertAndSave(plan("Test Track"))
        XCTAssertEqual(try saved(container), ["Soarin' (done)", "Test Track"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlanItem>()), 2)
    }

    /// The tick and the ride it logs are one save: never one without the other.
    func testAUsedReturnAndItsRideAreSavedTogether() throws {
        let container = try makeDiskContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let item = PlanItem(title: "TRON", kind: "aap", rideId: "test-tron", parkName: "Magic Kingdom",
                            resort: ParkGroup.disney.rawValue)
        try context.insertAndSave(item)

        try withFullDisk { XCTAssertThrowsError(try ReturnTimeLogger.markAccessPassUsed(item, context: context)) }
        XCTAssertFalse(item.isDone)
        XCTAssertEqual(try saved(container), ["TRON"])
        XCTAssertEqual(try count(RideLog.self, container), 0)

        try ReturnTimeLogger.markAccessPassUsed(item, context: context)
        XCTAssertEqual(try saved(container), ["TRON (done)"])
        XCTAssertEqual(try count(RideLog.self, container), 1)
    }

    // MARK: Changing

    func testAFailedChangeStaysWaitingAndTheBannerCanRetry() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let item = plan("Soarin'")
        try context.insertAndSave(item)
        SaveFailureCenter.shared.dismiss()

        item.isDone = true
        RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertFalse(context.saveOrReport("Your plan"))
        }
        XCTAssertEqual(SaveFailureCenter.shared.current?.title, "Your plan wasn't saved")
        XCTAssertTrue(item.isDone)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<PlanItem>()).first?.isDone, false)

        SaveFailureCenter.shared.retry()
        XCTAssertNil(SaveFailureCenter.shared.current)
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<PlanItem>()).first?.isDone, true)
    }

    func testStorageFullIsFoundInsideOtherErrors() {
        let wrapped = NSError(domain: "SwiftData", code: 1, userInfo: [NSUnderlyingErrorKey: diskFull])
        XCTAssertTrue(SaveFailure.isStorageFull(diskFull))
        XCTAssertTrue(SaveFailure.isStorageFull(wrapped))
        XCTAssertFalse(SaveFailure.isStorageFull(NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)))
    }

    /// Error text can name files, so it never goes into the log or the shared details.
    func testErrorsAreDescribedWithoutTheirText() {
        let error = NSError(domain: "SwiftData", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Secret name", NSUnderlyingErrorKey: diskFull])
        XCTAssertEqual(RecordSaving.describe(error), "SwiftData 1 < NSCocoaErrorDomain 640")
    }

    // MARK: Return times

    func testAReturnThatCantBeSavedStartsOver() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let price = { PurchaseLog(amount: 22, category: "Lightning Lane", resort: ParkGroup.disney.rawValue,
                                  note: "TRON", isAPEligible: false) }
        let start = Date.now.addingTimeInterval(3600)
        func log() throws {
            try ReturnTimeLogger.logLightningLaneNow(rideId: "tron", rideName: "TRON", parkName: "Magic Kingdom",
                                                     returnStart: start, returnEnd: nil, purchase: price(), context: context)
        }
        try RecordSaving.$simulatedFailure.withValue(diskFull) { XCTAssertThrowsError(try log()) }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlanItem>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PurchaseLog>()), 0)

        try log()
        XCTAssertEqual(try count(PlanItem.self, container), 1)
        XCTAssertEqual(try count(PurchaseLog.self, container), 1, "one return, one price")
        LiveActivityManager.endReturnTime()
    }

    func testAUsedReturnIsOpenAgainWhenItCantBeSaved() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let item = PlanItem(title: "TRON", kind: "aap", rideId: "test-tron", parkName: "Magic Kingdom",
                            resort: ParkGroup.disney.rawValue)
        try context.insertAndSave(item)
        try RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertThrowsError(try ReturnTimeLogger.markAccessPassUsed(item, context: context))
        }
        XCTAssertFalse(item.isDone)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RideLog>()), 0)
    }

    // MARK: Dining emails

    func testADiningEmailNeverSaysSavedWhenItIsnt() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        func reservation() -> DiningReservation {
            DiningReservation(restaurantName: "Le Cellier", resort: ParkGroup.disney.rawValue, date: .now)
        }
        try RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertThrowsError(try AddDiningReservationFromEmailIntent.save(reservation(), in: context, storage: .cloud))
        }
        // Saving "works" in a temporary store, but the reservation would be gone next launch
        XCTAssertThrowsError(try AddDiningReservationFromEmailIntent.save(reservation(), in: context, storage: .inMemory))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DiningReservation>()), 0)

        try AddDiningReservationFromEmailIntent.save(reservation(), in: context, storage: .localOnly)
        XCTAssertEqual(try count(DiningReservation.self, container), 1)
    }

    // MARK: Bucket list

    func testSeedingTwiceOrAfterAFailureAddsNothingTwice() async throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        context.autosaveEnabled = false
        let service = BucketListService.shared

        await RecordSaving.$simulatedFailure.withValue(diskFull) {
            do {
                try await service.seedRestaurants(context: context)
                XCTFail("a failed save must be reported")
            } catch {}
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BucketRestaurant>()), 0)

        try await service.seedRestaurants(context: context)
        try await service.seedHotels(context: context)
        try await service.seedCharacters(context: context)
        let first = (try count(BucketRestaurant.self, container), try count(HotelStay.self, container),
                     try count(CharacterMeet.self, container))
        XCTAssertGreaterThan(first.0, 100)
        XCTAssertGreaterThan(first.1, 10)
        XCTAssertGreaterThan(first.2, 10)

        try await service.seedRestaurants(context: context)
        try await service.seedHotels(context: context)
        try await service.seedCharacters(context: context)
        XCTAssertEqual(try count(BucketRestaurant.self, container), first.0)
        XCTAssertEqual(try count(HotelStay.self, container), first.1)
        XCTAssertEqual(try count(CharacterMeet.self, container), first.2)
    }
}
