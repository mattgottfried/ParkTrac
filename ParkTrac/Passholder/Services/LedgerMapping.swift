import SwiftUI
import SwiftData

// MARK: - Record keys

/// Short, stable-for-this-launch text ids for saved records. Describing a `PersistentIdentifier`
/// as text is slow, and the ledger needs an id per line.
final class RecordKeys {
    static let shared = RecordKeys()
    private var keys: [PersistentIdentifier: String] = [:]
    private var identifiers: [String: PersistentIdentifier] = [:]

    func key(_ model: some PersistentModel) -> String {
        let id = model.persistentModelID
        if let key = keys[id] { return key }
        let key = "r\(keys.count)"
        keys[id] = key
        identifiers[key] = id
        return key
    }

    /// Back to the record a ledger line came from
    func identifier(for key: String) -> PersistentIdentifier? { identifiers[key] }
}

// MARK: - People

/// Someone whose pass can be used. `key` is a `PassHolders` key.
struct PassPerson: Identifiable, Equatable, Hashable {
    let key: String
    let name: String
    /// Resorts (raw values) where they hold a pass with a tier picked
    var passResorts: Set<String> = []
    var id: String { key }

    func hasPass(at resort: ParkGroup) -> Bool { passResorts.contains(resort.rawValue) }
}

// MARK: - Passes

/// One person's pass at one resort, read from wherever it's kept: yours in `AppState`, anyone
/// else's on their `Guest` record.
struct PassDetails: Equatable {
    var tierRaw: String
    var cost: Double
    var expiry: Date?
    var epic = false
    var volcanoBay = false

    var hasPass: Bool { !tierRaw.isEmpty && tierRaw != "None" }

    static func tierName(_ raw: String, resort: ParkGroup) -> String {
        resort == .universal ? UniversalPassTier.displayName(forRaw: raw) : raw
    }
}

enum PassBook {
    static func details(_ resort: ParkGroup, holder: String, appState: AppState, guests: [Guest]) -> PassDetails? {
        if holder == PassHolders.me {
            switch resort {
            case .disney:
                return PassDetails(tierRaw: appState.disneyPassTier.rawValue, cost: appState.disneyPassCost, expiry: appState.disneyPassExpiry)
            case .universal:
                return PassDetails(tierRaw: appState.universalPassTier.rawValue, cost: appState.universalPassCost,
                                   expiry: appState.universalPassExpiry, epic: appState.universalPassEpic,
                                   volcanoBay: appState.universalPassVolcanoBay)
            case .seaworld:
                return PassDetails(tierRaw: appState.seaworldPassTier.rawValue, cost: appState.seaworldPassCost, expiry: appState.seaworldPassExpiry)
            }
        }
        guard let g = guests.first(where: { PassHolders.guestKey($0.name) == holder }), g.hasPass(at: resort) else { return nil }
        switch resort {
        case .disney:
            return PassDetails(tierRaw: g.disneyPassTier, cost: g.disneyPassCost, expiry: g.disneyPassExpiry)
        case .universal:
            return PassDetails(tierRaw: g.universalPassTier, cost: g.universalPassCost, expiry: g.universalPassExpiry,
                               epic: g.hasEpicUniverse, volcanoBay: g.universalPassVolcanoBay)
        case .seaworld:
            return PassDetails(tierRaw: g.seaworldPassTier, cost: g.seaworldPassCost, expiry: g.seaworldPassExpiry)
        }
    }

    /// You first, then guests with a pass anywhere.
    static func people(appState: AppState, guests: [Guest]) -> [PassPerson] {
        func resorts(_ holder: String) -> Set<String> {
            Set(ParkGroup.allCases.filter { details($0, holder: holder, appState: appState, guests: guests)?.hasPass ?? false }.map(\.rawValue))
        }
        let others = guests
            .filter { $0.hasAnyPass && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { PassPerson(key: PassHolders.guestKey($0.name), name: $0.name, passResorts: resorts(PassHolders.guestKey($0.name))) }
        return [PassPerson(key: PassHolders.me, name: appState.raterOneLabel, passResorts: resorts(PassHolders.me))] + others
    }

    /// Every current pass and every closed pass year.
    static func passes(people: [PassPerson], periods: [PassPeriod], appState: AppState, guests: [Guest]) -> [LedgerPass] {
        var result = periods.compactMap { period -> LedgerPass? in
            guard let resort = ParkGroup(rawValue: period.resort) else { return nil }
            return pass(id: RecordKeys.shared.key(period), resort: resort, holder: PassHolders.key(period.holder), tierRaw: period.tier,
                        cost: period.cost, start: period.startDate, end: period.endDate, expiry: nil)
        }
        for person in people {
            for resort in ParkGroup.allCases {
                guard let details = details(resort, holder: person.key, appState: appState, guests: guests), details.hasPass else { continue }
                let start = result.filter { $0.resort == resort.rawValue && $0.holder == person.key }.compactMap(\.end).max()
                result.append(pass(id: currentId(resort, holder: person.key), resort: resort, holder: person.key, tierRaw: details.tierRaw,
                                   cost: details.cost, start: start, end: nil, expiry: details.expiry))
            }
        }
        return result
    }

    static func currentId(_ resort: ParkGroup, holder: String) -> String { "now|\(resort.rawValue)|\(holder)" }

    private static func pass(id: String, resort: ParkGroup, holder: String, tierRaw: String, cost: Double,
                             start: Date?, end: Date?, expiry: Date?) -> LedgerPass {
        LedgerPass(id: id, resort: resort.rawValue, holder: holder, tierRaw: tierRaw,
                   tierName: PassDetails.tierName(tierRaw, resort: resort), cost: Money.from(cost), start: start, end: end, expiry: expiry,
                   foodRate: DiscountRules.rate(resort: resort, tierRaw: tierRaw, category: SpendCategory.food),
                   merchRate: DiscountRules.rate(resort: resort, tierRaw: tierRaw, category: SpendCategory.merchandise))
    }
}

// MARK: - Saved records → ledger

extension VisitSaving {
    /// The park's short name. Older visits kept it in `note` unless a note was typed.
    var parkName: String {
        if !park.isEmpty { return park }
        guard let group = ParkGroup(rawValue: resort) else { return "" }
        return PassPark.named(note, resort: group)?.name ?? ""
    }

    /// Your own note, without the park name older visits stored there
    var typedNote: String {
        if note == park { return "" }
        return park.isEmpty && !parkName.isEmpty ? "" : note
    }

    var ledgerEntry: LedgerVisit {
        let parkName = parkName
        return LedgerVisit(id: RecordKeys.shared.key(self), date: date, resort: resort, park: parkName, admission: Money.from(gateValue),
                           admissionMethod: AdmissionMethod(rawValue: admissionMethod) ?? .legacy, holders: holders,
                           parking: Money.from(parkingValue), parkingHolders: parkingHolders,
                           title: parkName.isEmpty ? (note.isEmpty ? resort : note) : parkName)
    }
}

extension PurchaseLog {
    var title: String { note.isEmpty ? category : note }
    var basis: DiscountBasis { DiscountBasis(rawValue: discountBasis) ?? .legacy }

    var ledgerEntry: LedgerPurchase {
        let extras = Money.from(taxAmount) + Money.from(tipAmount) + Money.from(ineligibleAmount)
        return LedgerPurchase(id: RecordKeys.shared.key(self), date: date, resort: resort, park: park, category: category,
                              paid: Money.from(amount), discount: discountAmount.map(Money.from), basis: basis,
                              isEligible: isAPEligible, extras: amount < 0 ? -extras : extras, holder: PassHolders.key(passHolder), title: title)
    }
}

// MARK: - Store

/// The ledger, kept up to date for every screen. Views read `book` and ask it questions, so a
/// total on Home, Savings or Activity can't disagree with another one.
@Observable
final class SavingsStore {
    static let shared = SavingsStore()

    private(set) var book = SavingsBook()
    private(set) var people: [PassPerson] = []
    private(set) var isLoaded = false
    /// The latest ride logged, which says which park you're in
    private(set) var lastRide: LastRide?

    struct LastRide: Equatable {
        let resort, park: String
        let date: Date
    }

    func update(lastRide: LastRide?) {
        if self.lastRide != lastRide { self.lastRide = lastRide }
    }

    /// Assigns only what changed, so screens redraw only when a figure could have.
    func update(book: SavingsBook, people: [PassPerson]) {
        if self.book != book { self.book = book }
        if self.people != people { self.people = people }
        if !isLoaded { isLoaded = true }
    }

    func name(for key: String) -> String {
        if let person = people.first(where: { $0.key == key }) { return person.name }
        return key.hasPrefix("guest:") ? String(key.dropFirst("guest:".count)) : "You"
    }

    /// People with a pass at a resort; you alone when nobody has one.
    func people(at resort: ParkGroup) -> [PassPerson] {
        let held = people.filter { $0.hasPass(at: resort) }
        return held.isEmpty ? Array(people.prefix(1)) : held
    }

    func currentTier(at resort: ParkGroup, holder: String) -> String {
        book.passes.first { $0.isCurrent && $0.resort == resort.rawValue && $0.holder == holder }?.tierRaw ?? ""
    }

    /// The usual discount of the pass held on the day of a purchase, for ones saved without their own
    func legacyRate(for purchase: PurchaseLog) -> Decimal {
        book.pass(resort: purchase.resort, holder: PassHolders.key(purchase.passHolder), on: purchase.date)?.rate(for: purchase.category) ?? 0
    }
}

extension SavingsStore {
    /// The ledger and the people in it, from saved records.
    static func build(visits: [VisitSaving], purchases: [PurchaseLog], periods: [PassPeriod], guests: [Guest], appState: AppState,
                      hidden: Set<PersistentIdentifier> = []) -> (book: SavingsBook, people: [PassPerson]) {
        let people = PassBook.people(appState: appState, guests: guests)
        var book = SavingsBook(
            visits: visits.filter { !hidden.contains($0.persistentModelID) && ParkGroup(rawValue: $0.resort) != nil }.map(\.ledgerEntry),
            purchases: purchases.filter { !hidden.contains($0.persistentModelID) && ParkGroup(rawValue: $0.resort) != nil }.map(\.ledgerEntry),
            passes: PassBook.passes(people: people, periods: periods.filter { !hidden.contains($0.persistentModelID) },
                                    appState: appState, guests: guests))
        book.startFirstYearsAtFirstEntry()
        return (book, people)
    }
}

/// Reads the saved records once for the whole app and hands the result to `SavingsStore`. Invisible;
/// lives at the root so the ledger is ready whichever tab opens first. It reads every field it
/// uses while drawing, so an edit anywhere — here, or arriving from iCloud — updates the totals.
struct SavingsFeed: View {
    let store: SavingsStore
    @Environment(AppState.self) private var appState
    @Query private var visits: [VisitSaving]
    @Query private var purchases: [PurchaseLog]
    @Query private var periods: [PassPeriod]
    @Query(sort: \Guest.name) private var guests: [Guest]
    @Query private var lastRides: [RideLog]

    init(store: SavingsStore) {
        self.store = store
        var latest = FetchDescriptor<RideLog>(sortBy: [SortDescriptor(\.riddenAt, order: .reverse)])
        latest.fetchLimit = 1
        _lastRides = Query(latest)
    }

    private var lastRide: SavingsStore.LastRide? {
        lastRides.first.map { SavingsStore.LastRide(resort: $0.resort, park: $0.parkName, date: $0.riddenAt) }
    }

    private struct Snapshot: Equatable {
        let book: SavingsBook
        let people: [PassPerson]
    }

    private var snapshot: Snapshot {
        let built = SavingsStore.build(visits: visits, purchases: purchases, periods: periods, guests: guests, appState: appState,
                                       hidden: UndoDeleteCenter.shared.hiddenIds)
        return Snapshot(book: built.book, people: built.people)
    }

    var body: some View {
        let snapshot = snapshot
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: snapshot, initial: true) { _, new in store.update(book: new.book, people: new.people) }
            .onChange(of: lastRide, initial: true) { _, new in store.update(lastRide: new) }
    }
}
