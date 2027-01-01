import XCTest
import SwiftData
@testable import ParkTrac

/// Saving, editing and undoing visits and purchases, in a throwaway in-memory store.
@MainActor
final class ActivityLoggerTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private struct DiskFull: Error {}

    override func setUp() async throws {
        let schema = Schema([VisitSaving.self, PurchaseLog.self, PassPeriod.self, Guest.self])
        container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none),
        ])
    }

    private func d(_ text: String) -> Decimal { Decimal(string: text)! }
    private func count<T: PersistentModel>(_ type: T.Type) throws -> Int { try context.fetchCount(FetchDescriptor<T>()) }

    private func dinner() -> PurchaseDraft {
        PurchaseDraft(resort: ParkGroup.disney.rawValue, park: "EPCOT", location: "Le Cellier", category: SpendCategory.food,
                      method: .before, amount: 100, rate: d("0.1"), tax: 6, tip: 18, holder: PassHolders.me, tierRaw: "Sorcerer Pass")
    }

    private func visit(entryId: String = "v1") -> ActivityLogger.VisitEntry {
        ActivityLogger.VisitEntry(
            entryId: entryId, resort: .disney, park: "EPCOT", date: .now,
            plan: VisitRules.plan(holders: [PassHolders.me, "guest:Sam"], admission: 180, method: .published, parking: 30,
                                  parkingHolders: [PassHolders.me], check: .new, countHopAdmission: false),
            publishedPrice: 180, parkingType: "Standard", note: "")
    }

    // MARK: Purchases

    func testPurchaseKeepsItsDiscountRateAndTier() throws {
        let saved = try ActivityLogger.savePurchase(dinner(), in: context)
        XCTAssertEqual(saved.amount, 114, "90 after discount + 6 tax + 18 tip")
        XCTAssertEqual(saved.discountAmount, 10)
        XCTAssertEqual(saved.discountRate, 0.1)
        XCTAssertEqual(saved.passTierRaw, "Sorcerer Pass")
        XCTAssertEqual(saved.basis, .suggested)
        XCTAssertEqual(saved.passHolder, "", "yours is stored as empty, like every older record")
        XCTAssertEqual(try count(PurchaseLog.self), 1)
    }

    func testRetryDoesNotDuplicate() throws {
        let draft = dinner()
        try ActivityLogger.savePurchase(draft, in: context)
        try ActivityLogger.savePurchase(draft, in: context)
        XCTAssertEqual(try count(PurchaseLog.self), 1)
        try ActivityLogger.saveVisit(visit(), in: context)
        try ActivityLogger.saveVisit(visit(), in: context)
        XCTAssertEqual(try count(VisitSaving.self), 1)
    }

    func testFailedSaveLeavesNothingBehindAndCanBeRetried() throws {
        let draft = dinner()
        XCTAssertThrowsError(try ActivityLogger.savePurchase(draft, in: context) { _ in throw DiskFull() })
        XCTAssertEqual(try count(PurchaseLog.self), 0)
        try ActivityLogger.savePurchase(draft, in: context)
        XCTAssertEqual(try count(PurchaseLog.self), 1)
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

    func testARetryAfterAFullDiskAddsOneAndKeepsWhatWasWaiting() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "logger-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = Schema([VisitSaving.self, PurchaseLog.self])
        let onDisk = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, url: folder.appending(path: "app.store"), cloudKitDatabase: .none)])
        let context = onDisk.mainContext
        context.autosaveEnabled = false
        func notes() throws -> [String] { try ModelContext(onDisk).fetch(FetchDescriptor<PurchaseLog>()).map(\.note).sorted() }

        let lunch = try ActivityLogger.savePurchase(dinner(), in: context)
        lunch.note = "Changed"   // still waiting to be saved
        var hat = dinner()
        hat.location = "Creations Shop"
        try withFullDisk {
            XCTAssertThrowsError(try ActivityLogger.savePurchase(hat, in: context))
            XCTAssertThrowsError(try ActivityLogger.savePurchase(hat, in: context))
        }
        XCTAssertEqual(try notes(), ["Le Cellier"])
        XCTAssertEqual(lunch.note, "Changed")
        try ActivityLogger.savePurchase(hat, in: context)
        XCTAssertEqual(try notes(), ["Changed", "Creations Shop"])
    }

    /// The app-wide way of saving is the one used, and a full iPhone is recognized underneath
    func testAFullDiskIsExplained() throws {
        let diskFull = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        try RecordSaving.$simulatedFailure.withValue(diskFull) {
            XCTAssertThrowsError(try ActivityLogger.savePurchase(dinner(), in: context)) { error in
                XCTAssertTrue(SaveFailure.isStorageFull(error))
                XCTAssertTrue(error.localizedDescription.contains("out of storage"), error.localizedDescription)
            }
        }
        XCTAssertEqual(try count(PurchaseLog.self), 0)
    }

    func testAnUndoThatCannotBeSavedSaysSoAndCanBeRetried() throws {
        let saved = try ActivityLogger.savePurchase(dinner(), in: context)
        var isFull = true
        LogCenter.shared.didSave("Saved", detail: "") { [context] in
            try ActivityLogger.remove([saved], in: context) { context in
                if isFull { throw DiskFull() }
                try context.save()
            }
        }
        LogCenter.shared.undo()
        XCTAssertEqual(SaveFailureCenter.shared.current?.title, "Your undo wasn't saved")
        isFull = false
        SaveFailureCenter.shared.retry()
        XCTAssertNil(SaveFailureCenter.shared.current)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<PurchaseLog>()), 0)
    }

    func testFailedEditPutsTheOldValuesBack() throws {
        let saved = try ActivityLogger.savePurchase(dinner(), in: context)
        var edit = PurchaseDraft(editing: saved, legacyRate: 0)
        edit.amount = 5
        edit.location = "Somewhere else"
        XCTAssertThrowsError(try ActivityLogger.updatePurchase(saved, with: edit, in: context) { _ in throw DiskFull() })
        XCTAssertEqual(saved.amount, 114)
        XCTAssertEqual(saved.note, "Le Cellier")
    }

    func testReopeningAPurchaseChangesNothing() throws {
        let saved = try ActivityLogger.savePurchase(dinner(), in: context)
        let draft = PurchaseDraft(editing: saved, legacyRate: 0)
        XCTAssertEqual(draft.breakdown.paid, 114)
        XCTAssertEqual(draft.breakdown.discount, 10)
        XCTAssertEqual(draft.basis, .suggested)
        try ActivityLogger.updatePurchase(saved, with: draft, in: context)
        XCTAssertEqual(saved.amount, 114)
        XCTAssertEqual(saved.discountAmount, 10)
    }

    /// A note added later doesn't turn the usual rate into money off a receipt
    func testEditingAnEstimateLeavesItAnEstimate() throws {
        var snack = dinner()
        snack.amount = d("10.05"); snack.tax = 0; snack.tip = 0
        let saved = try ActivityLogger.savePurchase(snack, in: context)
        var edit = PurchaseDraft(editing: saved, legacyRate: 0)
        edit.memo = "Shared"
        try ActivityLogger.updatePurchase(saved, with: edit, in: context)
        XCTAssertEqual(saved.basis, .suggested)
        XCTAssertEqual(saved.discountAmount, 1.01)
        XCTAssertEqual(saved.amount, 9.04, accuracy: 0.001)
        XCTAssertFalse(edit.isSuggestedRate, "a new date doesn't bring in today's rate")
    }

    func testEditingAnOlderPurchaseKeepsItsWorkedOutDiscount() throws {
        let old = PurchaseLog(amount: 90, category: SpendCategory.food, resort: ParkGroup.disney.rawValue, note: "Le Cellier", isAPEligible: true)
        context.insert(old)
        let draft = PurchaseDraft(editing: old, legacyRate: d("0.1"))
        XCTAssertEqual(draft.breakdown.discount, 10)
        XCTAssertEqual(draft.breakdown.paid, 90)
        XCTAssertEqual(draft.basis, .suggested, "still only an estimate")
    }

    func testRefundIsNegative() throws {
        var draft = dinner()
        draft.isRefund = true
        let saved = try ActivityLogger.savePurchase(draft, in: context)
        XCTAssertEqual(saved.amount, -114)
        XCTAssertEqual(saved.discountAmount, -10)
        let reopened = PurchaseDraft(editing: saved, legacyRate: 0)
        XCTAssertTrue(reopened.isRefund)
        XCTAssertEqual(reopened.breakdown.paid, 114)
    }

    func testSavingWithNothingBought() throws {
        let saved = try ActivityLogger.saveSaving(
            SavingDraft(resort: ParkGroup.disney.rawValue, title: "Free popcorn", value: d("6.25"), isConfirmed: true), in: context)
        XCTAssertEqual(saved.amount, 0)
        let book = SavingsBook(purchases: [saved.ledgerEntry])
        XCTAssertEqual(book.summary(SavingsQuery(scope: .lifetime)).confirmedDiscounts, d("6.25"))
    }

    // MARK: Visits

    func testVisitValueMatchesTheLedger() throws {
        let saved = try ActivityLogger.saveVisit(visit(), in: context)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].totalValue, 390)
        let book = SavingsBook(visits: saved.map(\.ledgerEntry))
        XCTAssertEqual(book.summary(SavingsQuery(scope: .lifetime)).totalValue, 390)
        XCTAssertEqual(book.summary(SavingsQuery(holders: ["guest:Sam"], scope: .lifetime)).totalValue, 180)
    }

    func testUndoRemovesOnlyWhatWasSaved() throws {
        try ActivityLogger.savePurchase(dinner(), in: context)
        let saved = try ActivityLogger.saveVisit(visit(), in: context)
        try ActivityLogger.remove(saved, in: context)
        XCTAssertEqual(try count(VisitSaving.self), 0)
        XCTAssertEqual(try count(PurchaseLog.self), 1)
    }

    func testOlderVisitKeepsItsParkFromTheNote() {
        let old = VisitSaving(resort: ParkGroup.universal.rawValue, gateValue: 150, note: "Epic Universe", parkingValue: 35, parkingType: "Standard")
        XCTAssertEqual(old.parkName, "Epic Universe")
        XCTAssertEqual(old.typedNote, "")
        XCTAssertEqual(old.totalValue, 185)
        XCTAssertEqual(old.ledgerEntry.parkingHolders, [PassHolders.me])
    }

    // MARK: Names and places

    func testParkNamesFromTheLiveFeed() {
        XCTAssertEqual(PassPark.named("Disney's Hollywood Studios", resort: .disney)?.name, "Hollywood Studios")
        XCTAssertEqual(PassPark.named("Disney's Animal Kingdom Theme Park", resort: .disney)?.name, "Animal Kingdom")
        XCTAssertNil(PassPark.named("Animal Kingdom Lodge", resort: .disney))
        XCTAssertEqual(PassPark.named("Universal's Epic Universe", resort: .universal)?.name, "Epic Universe")
        XCTAssertEqual(PassPark.named("Aquatica Orlando", resort: .seaworld)?.name, "Aquatica Orlando")
        XCTAssertNil(PassPark.named("Date night", resort: .disney))
    }

    func testPlaceKeyKeepsOddNames() {
        let place = PlaceKey(resort: "R", category: "Food", park: "EPCOT", name: "Fish | Chips")
        XCTAssertEqual(PlaceKey(text: place.text), place)
        XCTAssertNil(PlaceKey(text: "broken"))
    }

    func testDiscountRules() {
        XCTAssertEqual(DiscountRules.rate(resort: .seaworld, tierRaw: "Platinum Pass", category: SpendCategory.merchandise), d("0.3"))
        XCTAssertEqual(DiscountRules.rate(resort: .disney, tierRaw: "None", category: SpendCategory.food), 0)
        XCTAssertEqual(DiscountRules.rate(resort: .disney, tierRaw: "Sorcerer Pass", category: SpendCategory.parking), 0)
        XCTAssertNil(DiscountRules.isEligible(location: "My own place", park: "", category: SpendCategory.food, resort: ParkGroup.disney.rawValue))
        XCTAssertEqual(DiscountRules.isEligible(location: DiscountRules.outdoorCart, park: "EPCOT", category: SpendCategory.food,
                                                resort: ParkGroup.disney.rawValue), false)
        // Universal's list includes its carts
        XCTAssertEqual(DiscountRules.isEligible(location: DiscountRules.outdoorCart, park: "Islands of Adventure",
                                                category: SpendCategory.food, resort: ParkGroup.universal.rawValue), true)
    }
}
