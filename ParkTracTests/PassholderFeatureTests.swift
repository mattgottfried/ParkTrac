import XCTest
import SwiftData
@testable import ParkTrac

/// Renewals, suggestions, exports, recaps and links: the passholder features that touch the app's
/// own types. Everything saved goes to a throwaway in-memory store.
@MainActor
final class PassholderFeatureTests: XCTestCase {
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

    /// Sam's Disney pass, and a store that knows about it. Sam rather than "you", so nothing is
    /// written to this device's own settings.
    private func sam(tier: DisneyPassTier = .sorcerer, cost: Double = 1099) throws -> (guest: Guest, store: SavingsStore, appState: AppState) {
        let guest = Guest(name: "Sam", hasDisneyPass: true, disneyPassTier: tier.rawValue)
        guest.disneyPassCost = cost
        context.insert(guest)
        try context.save()
        let appState = AppState()
        let store = SavingsStore()
        try reload(store, appState)
        return (guest, store, appState)
    }

    private func reload(_ store: SavingsStore, _ appState: AppState) throws {
        let built = SavingsStore.build(visits: try context.fetch(FetchDescriptor<VisitSaving>()),
                                       purchases: try context.fetch(FetchDescriptor<PurchaseLog>()),
                                       periods: try context.fetch(FetchDescriptor<PassPeriod>()),
                                       guests: try context.fetch(FetchDescriptor<Guest>()), appState: appState)
        store.update(book: built.book, people: built.people)
    }

    private let samKey = PassHolders.guestKey("Sam")
    private func mine(_ scope: SavingsScope) -> SavingsQuery {
        SavingsQuery(resorts: [ParkGroup.disney.rawValue], holders: [samKey], scope: scope)
    }

    // MARK: Renewing

    func testRenewalKeepsTheOldYearAndItsRates() throws {
        let (guest, store, appState) = try sam()
        // $90 of dinner at 10% off, saved before the renewal
        var dinner = PurchaseDraft(resort: ParkGroup.disney.rawValue, category: SpendCategory.food, method: .after, amount: 90, rate: d("0.1"))
        dinner.holder = samKey
        dinner.date = .now.addingTimeInterval(-30 * 86_400)
        try ActivityLogger.savePurchase(dinner, in: context)
        try reload(store, appState)
        XCTAssertEqual(store.book.summary(mine(.passYear)).totalValue, 10)

        let editor = PassEditor(resort: .disney, holder: samKey, appState: appState, guests: [guest])
        let expiry = Date.now.addingTimeInterval(365 * 86_400)
        try editor.renew(cost: 1199, expiry: expiry, tierRaw: DisneyPassTier.incredi.rawValue, epic: nil, book: store.book, name: "Sam", in: context)
        try reload(store, appState)

        XCTAssertEqual(guest.disneyPassTier, DisneyPassTier.incredi.rawValue)
        XCTAssertEqual(guest.disneyPassCost, 1199)
        XCTAssertEqual(store.book.summary(mine(.passYear)).totalValue, 0, "the new year starts empty")
        XCTAssertEqual(store.book.summary(mine(.passYear)).passCost, 1199)
        let past = store.book.summary(mine(.pastYears(passId: nil)))
        XCTAssertEqual(past.totalValue, 10)
        XCTAssertEqual(past.passCost, 1099)
        let lifetime = store.book.summary(mine(.lifetime))
        XCTAssertEqual(lifetime.totalValue, 10)
        XCTAssertEqual(lifetime.passCost, 2298)
    }

    func testRenewalThatCannotBeSavedChangesNothing() throws {
        let (guest, store, appState) = try sam()
        let editor = PassEditor(resort: .disney, holder: samKey, appState: appState, guests: [guest])
        XCTAssertThrowsError(try editor.renew(cost: 1199, expiry: .now, tierRaw: DisneyPassTier.incredi.rawValue, epic: nil,
                                              book: store.book, name: "Sam", in: context) { _ in throw DiskFull() })
        XCTAssertEqual(guest.disneyPassTier, DisneyPassTier.sorcerer.rawValue)
        XCTAssertEqual(guest.disneyPassCost, 1099)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PassPeriod>()), 0)
    }

    /// The closed year and the guest's new pass are one save, so trying again can't close it twice
    func testARenewalTriedAgainClosesTheYearOnce() throws {
        let (guest, store, appState) = try sam()
        let editor = PassEditor(resort: .disney, holder: samKey, appState: appState, guests: [guest])
        func renew(_ saver: ActivityLogger.Saver) throws {
            try editor.renew(cost: 1199, expiry: .now, tierRaw: DisneyPassTier.incredi.rawValue, epic: nil, book: store.book, name: "Sam",
                             in: context, saver: saver)
        }
        XCTAssertThrowsError(try renew { _ in throw DiskFull() })
        XCTAssertEqual(guest.disneyPassCost, 1099, "the form can be tried again with the old pass still there")
        try renew(ActivityLogger.defaultSaver)
        let years = try context.fetch(FetchDescriptor<PassPeriod>())
        XCTAssertEqual(years.map(\.cost), [1099])
        XCTAssertEqual(years.map(\.tier), [DisneyPassTier.sorcerer.rawValue])
        XCTAssertEqual(guest.disneyPassCost, 1199)
    }

    /// Purchases from before discounts were saved with them go by the pass, until the pass changes
    func testRemovingAPassKeepsWhatOlderPurchasesSaved() throws {
        let (guest, store, appState) = try sam()
        let shirt = PurchaseLog(amount: 80, category: SpendCategory.merchandise, resort: ParkGroup.disney.rawValue, note: "Shirt",
                                isAPEligible: true, passHolder: samKey)
        context.insert(shirt)
        try context.save()
        try reload(store, appState)
        let before = store.book.summary(mine(.lifetime)).estimatedDiscounts
        XCTAssertEqual(before, 20)

        let editor = PassEditor(resort: .disney, holder: samKey, appState: appState, guests: [guest])
        editor.changeTier(DisneyPassTier.none.rawValue, book: store.book, in: context)
        try reload(store, appState)
        XCTAssertFalse(editor.details.hasPass)
        let after = store.book.summary(mine(.lifetime))
        XCTAssertEqual(after.estimatedDiscounts, before)
        XCTAssertEqual(after.confirmedDiscounts, 0, "and it's still only an estimate")
    }

    // MARK: Suggesting a visit

    func testSuggestedVisitHasAPriceAndOneCarsParking() throws {
        let (_, store, _) = try sam()
        let prefs = PassholderPrefs(local: UserDefaults(suiteName: "PassholderFeatureTests")!)
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 14, hour: 12))!
        let draft = VisitDraft.suggested(resort: .disney, park: "EPCOT", date: day, store: store, prefs: prefs, viewModel: nil)
        XCTAssertEqual(draft.holders, [samKey])
        XCTAssertEqual(draft.parking, .standard)
        XCTAssertEqual(draft.parkingHolders, [samKey])
        XCTAssertGreaterThan(draft.admission, 0, "no connection needed for a price")
        XCTAssertEqual(draft.total(check: .new), draft.admission + draft.parkingPrice)
        XCTAssertNil(draft.problem)
    }

    func testSecondParkSuggestsNoSecondParking() throws {
        let (_, store, appState) = try sam()
        let prefs = PassholderPrefs(local: UserDefaults(suiteName: "PassholderFeatureTests")!)
        let first = VisitDraft.suggested(resort: .disney, park: "EPCOT", store: store, prefs: prefs, viewModel: nil)
        try ActivityLogger.saveVisit(first.entry(check: .new), in: context)
        try reload(store, appState)
        let second = VisitDraft.suggested(resort: .disney, park: "Magic Kingdom", store: store, prefs: prefs, viewModel: nil)
        guard case .parkHop = second.check(in: store.book) else { return XCTFail("a second park the same day is a park hop") }
        XCTAssertEqual(second.parking, .none)
        XCTAssertEqual(second.total(check: second.check(in: store.book)), 0, "one ticket and one car a day")
        XCTAssertEqual(store.book.summary(mine(.passYear)).visits, 1)
    }

    func testEveryParkHasAnOfflinePriceOrSaysSo() {
        for resort in ParkGroup.allCases {
            for park in PassPark.parks(at: resort) {
                if let quote = AdmissionPricing.offline(park: park, date: .now) {
                    XCTAssertGreaterThan(quote.amount, 0, park.name)
                }
            }
        }
        for option in [PassParkOption.epcot, .epicUniverse, .discoveryCove] {
            XCTAssertNotNil(PassPark.named(option.rawValue, resort: option.resort), option.rawValue)
        }
    }

    // MARK: Siri

    func testSavingsAnswer() {
        var summary = SavingsSummary()
        XCTAssertTrue(PassSavingsAnswer.text(summary, resort: "Disney").contains("haven't added"))
        summary.passes = [LedgerPass(id: "p", resort: "r", holder: "self", cost: 1099)]
        summary.estimatedAdmission = 800
        summary.confirmedDiscounts = 50
        summary.visits = 4
        summary.visitsToBreakEven = 2
        let short = PassSavingsAnswer.text(summary, resort: "Disney")
        XCTAssertTrue(short.contains("$850 of value"), short)
        XCTAssertTrue(short.contains("$249 to go"), short)
        XCTAssertTrue(short.contains("2 more visits"), short)
        summary.estimatedAdmission = 1_200
        XCTAssertTrue(PassSavingsAnswer.text(summary, resort: "Disney").contains("$151 more than you paid"))
        summary.passes = [LedgerPass(id: "p", resort: "r", holder: "self", cost: 0)]
        XCTAssertTrue(PassSavingsAnswer.text(summary, resort: "Disney").contains("Add what you paid"), "no price, so no claim about breaking even")
    }

    // MARK: Exports

    func testPurchaseExportKeepsOldColumnsFirst() throws {
        var draft = PurchaseDraft(resort: ParkGroup.disney.rawValue, park: "EPCOT", location: "Le Cellier", category: SpendCategory.food,
                                  method: .before, amount: 100, rate: d("0.1"), tax: d("6.50"), tip: 18)
        draft.isConfirmed = true
        let model = try ActivityLogger.savePurchase(draft, in: context)
        let lines = DataExport.purchases([model]).text.split(whereSeparator: \.isNewline)
        XCTAssertTrue(lines[0].hasPrefix("Date,Resort,Category,Amount,Note,"))
        XCTAssertTrue(lines[1].contains("114.50"), String(lines[1]))
        XCTAssertTrue(lines[1].contains("Confirmed"), String(lines[1]))
    }

    func testVisitExport() throws {
        let visit = VisitSaving(date: .now, resort: ParkGroup.disney.rawValue, gateValue: 189, parkingValue: 30, parkingType: "Standard")
        visit.park = "EPCOT"
        let text = DataExport.visits([visit]) { _ in "Me" }.text
        XCTAssertTrue(text.contains("EPCOT"))
        XCTAssertTrue(text.contains("219.00"), text)
    }

    /// Activity's export is written when it's shared, so it has whatever is saved by then
    func testSharedExportReadsWhatIsSavedNow() throws {
        let purchases = RecordExport(kind: .purchases, container: container), visits = RecordExport(kind: .visits, container: container)
        XCTAssertFalse(try purchases.file().text.contains("Le Cellier"))
        let draft = PurchaseDraft(resort: ParkGroup.disney.rawValue, park: "EPCOT", location: "Le Cellier", category: SpendCategory.food,
                                  method: .before, amount: 100)
        try ActivityLogger.savePurchase(draft, in: container.mainContext)
        let visit = VisitSaving(date: .now, resort: ParkGroup.disney.rawValue, gateValue: 189, parkingValue: 30, parkingType: "Standard")
        try container.mainContext.insertAndSave(visit)
        XCTAssertTrue(try purchases.file().text.contains("Le Cellier"))
        XCTAssertTrue(try visits.file().text.contains("219.00"))
    }

    // MARK: Recaps

    func testDayRecapWithoutMoneyHasNoAmounts() {
        var recap = DayRecap(date: .now, resortName: "Walt Disney World", rides: [], spent: 84, currencyCode: "USD")
        recap.parks = ["EPCOT"]
        recap.value.confirmedDiscounts = 12
        let shared = recap.withoutMoney
        XCTAssertEqual(shared.spent, 0)
        XCTAssertEqual(shared.value, SavingsSummary())
        XCTAssertEqual(shared.parks, ["EPCOT"])
    }

    func testPassYearRecap() {
        let now = Date.now
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        func visit(_ id: String, _ park: String, _ days: Double) -> LedgerVisit {
            LedgerVisit(id: id, date: ago(days), resort: ParkGroup.disney.rawValue, park: park, admission: 180, admissionMethod: .published,
                        holders: ["self"], parking: 0, parkingHolders: [], title: park)
        }
        let pass = LedgerPass(id: "p", resort: ParkGroup.disney.rawValue, holder: "self", tierName: "Sorcerer Pass", cost: 1099, start: ago(100))
        let book = SavingsBook(visits: [visit("1", "EPCOT", 10), visit("2", "EPCOT", 20), visit("3", "Magic Kingdom", 30), visit("4", "EPCOT", 200)],
                               purchases: [], passes: [pass])
        let recap = PassYearRecap(result: PassYearResult(pass: pass, summary: book.summary(SavingsQuery())), holderName: "Me", book: book,
                                  rides: [("Test Track", ago(10)), ("Test Track", ago(20)), ("Before", ago(200))])
        XCTAssertEqual(recap.parks.first?.name, "EPCOT")
        XCTAssertEqual(recap.parks.first?.days, 2, "the visit before this pass year isn't in it")
        XCTAssertEqual(recap.rides, 2)
        XCTAssertEqual(recap.topRide, "Test Track × 2")
        XCTAssertFalse(recap.text(includesMoney: false).contains("$"))
    }

    // MARK: Getting around

    func testRouterKeepsEachTabsPlace() {
        let router = DeepLinkRouter.shared
        defer {
            router.show(nil, in: .savings)
            router.show(nil, in: .trips)
            router.show(nil, in: .bucketList)
        }
        router.show(nil, in: .savings)
        router.push(.passes)
        router.show(.activity(ActivityFilter()), in: .trips)
        XCTAssertEqual(router.tab, .trips)
        XCTAssertEqual(router.savingsPath, [.passes], "another tab's screens stay open")
        router.tab = .parks
        router.push(.howItWorks)
        XCTAssertEqual(router.tab, .savings, "the map has no stack of its own")
        XCTAssertEqual(router.savingsPath, [.howItWorks])
    }
}
