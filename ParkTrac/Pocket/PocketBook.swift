import SwiftData
import SwiftUI

// The one place saved records become ledger rows. If a record gains real discount fields (or the
// shared savings calculator arrives), change `PocketPurchase(_:ref:)` and `PocketVisit(_:ref:)`
// here; no screen reads the models for math.

// MARK: - Records → rows

extension PocketVisit {
    init(_ saving: VisitSaving, ref: Int) {
        self.init(ref: ref, date: saving.date, resort: saving.resort, place: saving.note, gate: saving.gateValue,
                  holders: saving.holders, parking: saving.parkingValue, parkingType: saving.parkingType,
                  parkingHolders: [PassHolders.key(saving.parkingHolder)])
    }
}

extension PocketPurchase {
    init(_ log: PurchaseLog, ref: Int) {
        self.init(ref: ref, date: log.date, resort: log.resort, category: log.category, place: log.note, amount: log.amount,
                  eligible: log.isAPEligible, holder: PassHolders.key(log.passHolder))
    }
}

extension PocketRide {
    init(_ log: RideLog, ref: Int) {
        self.init(ref: ref, date: log.riddenAt, resort: log.resort, name: log.rideName, park: log.parkName, rideId: log.rideId)
    }
}

// MARK: - Passes

/// One person's pass at one resort, from Settings (you) or the party list (everyone else).
struct PocketPassCard: Identifiable, Equatable {
    enum Tier: Equatable {
        case disney(DisneyPassTier)
        case universal(UniversalPassTier)
        case seaworld(SeaWorldPassTier)

        var name: String {
            switch self {
            case .disney(let tier):    return tier.rawValue
            case .universal(let tier): return tier.displayName
            case .seaworld(let tier):  return tier.rawValue
            }
        }

        var isNone: Bool {
            switch self {
            case .disney(let tier):    return tier == .none
            case .universal(let tier): return tier == .none
            case .seaworld(let tier):  return tier == .none
            }
        }

        var rates: PocketRates {
            switch self {
            case .disney(let tier):
                return PocketRates(food: PassDiscountRates.disneyFoodRate(tier), merch: PassDiscountRates.disneyMerchRate(tier))
            case .universal(let tier):
                return PocketRates(food: PassDiscountRates.universalFoodRate(tier), merch: PassDiscountRates.universalMerchRate(tier))
            case .seaworld(let tier):
                return PocketRates(food: PassDiscountRates.seaworldFoodRate(tier), merch: PassDiscountRates.seaworldMerchRate(tier))
            }
        }
    }

    let resort: ParkGroup
    let holder: String
    let holderName: String
    let tier: Tier
    var hasEpic = false
    var hasVolcanoBay = false
    let cost: Double
    let expiry: Date?
    /// The last renewal; nil with none on record, which counts everything ever logged
    var yearStart: Date? = nil

    var id: String { PocketLedger.rateKey(resort: resort.rawValue, holder: holder) }
    var isMine: Bool { holder == PassHolders.me }

    var addOns: [String] {
        (hasEpic ? ["Epic Universe"] : []) + (hasVolcanoBay ? ["Volcano Bay"] : [])
    }

    func isBlockedOut(_ date: Date) -> Bool {
        switch tier {
        case .disney(let tier):    return BlockOutService.isBlockedOut(date, disney: tier)
        case .universal(let tier): return BlockOutService.isBlockedOut(date, universal: tier)
        case .seaworld(let tier):  return BlockOutService.isBlockedOut(date, seaworld: tier)
        }
    }

    func unlocks(_ offer: APOffer) -> Bool {
        guard offer.resort == resort.rawValue else { return false }
        switch tier {
        case .disney(let tier):
            return offer.isUnlocked(disneyTier: tier, universalTier: .none, seaworldTier: .none)
        case .universal(let tier):
            return offer.isUnlocked(disneyTier: .none, universalTier: tier, seaworldTier: .none)
        case .seaworld(let tier):
            return offer.isUnlocked(disneyTier: .none, universalTier: .none, seaworldTier: tier)
        }
    }

    /// Yours first, then the party's, in the app's resort order. A pass needs a tier to count.
    static func all(appState: AppState, guests: [Guest], periods: [PassPeriod]) -> [PocketPassCard] {
        func start(_ resort: ParkGroup, _ holder: String) -> Date? {
            PassPeriodStats.currentPeriodStart(
                pastPeriods: periods.filter { PassHolders.key($0.holder) == holder }.map { (resort: $0.resort, endDate: $0.endDate) },
                resort: resort.rawValue)
        }
        let me = appState.raterOneLabel
        var cards = [
            PocketPassCard(resort: .disney, holder: PassHolders.me, holderName: me, tier: .disney(appState.disneyPassTier),
                           cost: appState.disneyPassCost, expiry: appState.disneyPassExpiry),
            PocketPassCard(resort: .universal, holder: PassHolders.me, holderName: me, tier: .universal(appState.universalPassTier),
                           hasEpic: appState.universalPassEpic, hasVolcanoBay: appState.universalPassVolcanoBay,
                           cost: appState.universalPassCost, expiry: appState.universalPassExpiry),
            PocketPassCard(resort: .seaworld, holder: PassHolders.me, holderName: me, tier: .seaworld(appState.seaworldPassTier),
                           cost: appState.seaworldPassCost, expiry: appState.seaworldPassExpiry),
        ]
        for guest in guests where !guest.name.trimmingCharacters(in: .whitespaces).isEmpty {
            let key = PassHolders.guestKey(guest.name)
            if guest.hasDisneyPass {
                cards.append(PocketPassCard(resort: .disney, holder: key, holderName: guest.name,
                                            tier: .disney(DisneyPassTier(rawValue: guest.disneyPassTier) ?? .none),
                                            cost: guest.disneyPassCost, expiry: guest.disneyPassExpiry))
            }
            if guest.hasUniversalPass {
                cards.append(PocketPassCard(resort: .universal, holder: key, holderName: guest.name,
                                            tier: .universal(UniversalPassTier(rawValue: guest.universalPassTier) ?? .none),
                                            hasEpic: guest.hasEpicUniverse, hasVolcanoBay: guest.universalPassVolcanoBay,
                                            cost: guest.universalPassCost, expiry: guest.universalPassExpiry))
            }
            if guest.hasSeaWorldPass {
                cards.append(PocketPassCard(resort: .seaworld, holder: key, holderName: guest.name,
                                            tier: .seaworld(SeaWorldPassTier(rawValue: guest.seaworldPassTier) ?? .none),
                                            cost: guest.seaworldPassCost, expiry: guest.seaworldPassExpiry))
            }
        }
        return cards.filter { !$0.tier.isNone }.map { card in
            var card = card
            card.yearStart = start(card.resort, card.holder)
            return card
        }
    }
}

// MARK: - Book

/// Saved records, the ledger worked out from them, and the household's passes. Built once per
/// redraw at the top of a screen and handed down.
struct PocketBook {
    struct Holder: Identifiable, Equatable {
        let key: String
        let name: String
        var id: String { key }
    }

    /// Records a screen was opened with. Ids, not places in a list, so an edit or delete elsewhere
    /// can't point it at the wrong ones.
    struct Selection: Hashable {
        var visits: Set<PersistentIdentifier> = []
        var purchases: Set<PersistentIdentifier> = []
        var rides: Set<PersistentIdentifier> = []
    }

    let visits: [VisitSaving]
    let purchases: [PurchaseLog]
    let rides: [RideLog]
    let passes: [PocketPassCard]
    /// You, then guests with a pass or with something credited to them
    let holders: [Holder]
    let ledger: PocketLedger

    init(visits: [VisitSaving], purchases: [PurchaseLog], rides: [RideLog], passes: [PocketPassCard],
         me: String, hidden: Set<PersistentIdentifier> = []) {
        self.visits = visits
        self.purchases = purchases
        self.rides = rides
        self.passes = passes

        // Records from resorts the app no longer covers stay saved but aren't shown
        func shown(_ resort: String, _ id: PersistentIdentifier) -> Bool {
            ParkGroup(rawValue: resort) != nil && !hidden.contains(id)
        }
        let ledger = PocketLedger(
            visits: visits.enumerated().compactMap { shown($1.resort, $1.persistentModelID) ? PocketVisit($1, ref: $0) : nil },
            purchases: purchases.enumerated().compactMap { shown($1.resort, $1.persistentModelID) ? PocketPurchase($1, ref: $0) : nil },
            rides: rides.enumerated().compactMap { shown($1.resort, $1.persistentModelID) ? PocketRide($1, ref: $0) : nil },
            rates: Dictionary(passes.map { ($0.id, $0.tier.rates) }, uniquingKeysWith: { first, _ in first }))
        self.ledger = ledger

        var names = Dictionary(passes.map { ($0.holder, $0.holderName) }, uniquingKeysWith: { first, _ in first })
        for key in ledger.visits.flatMap({ $0.holders + $0.parkingHolders }) + ledger.purchases.map(\.holder) where names[key] == nil {
            names[key] = Self.name(of: key)
        }
        names[PassHolders.me] = me
        holders = [Holder(key: PassHolders.me, name: me)]
            + names.filter { $0.key != PassHolders.me }.map { Holder(key: $0.key, name: $0.value) }.sorted { $0.name < $1.name }
    }

    /// "guest:Sam" → "Sam", for someone no longer in the party
    private static func name(of key: String) -> String {
        key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key
    }

    func holderName(_ key: String) -> String { holders.first { $0.key == key }?.name ?? Self.name(of: key) }

    /// This pass year's value against what the pass cost
    func recovery(_ card: PocketPassCard) -> PocketRecovery {
        PocketRecovery(totals: yearLedger(card).totals, cost: card.cost)
    }

    func yearLedger(_ card: PocketPassCard) -> PocketLedger {
        ledger.filtered(resort: card.resort.rawValue, holder: card.holder, from: card.yearStart)
    }

    func selection(_ entries: PocketEntries) -> Selection {
        Selection(visits: Set(entries.visits.map { visits[$0].persistentModelID }),
                  purchases: Set(entries.purchases.map { purchases[$0].persistentModelID }),
                  rides: Set(entries.rides.map { rides[$0].persistentModelID }))
    }

    /// The ledger cut down to what a screen was opened with, minus anything deleted since
    func ledger(_ selection: Selection) -> PocketLedger {
        PocketLedger(visits: ledger.visits.filter { selection.visits.contains(visits[$0.ref].persistentModelID) },
                     purchases: ledger.purchases.filter { selection.purchases.contains(purchases[$0.ref].persistentModelID) },
                     rides: ledger.rides.filter { selection.rides.contains(rides[$0.ref].persistentModelID) },
                     rates: ledger.rates)
    }
}

// MARK: - Reading it

/// Loads everything the tools use and hands its content one `PocketBook`. Each screen that needs
/// history has one of these at its root.
struct PocketReader<Content: View>: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \VisitSaving.date, order: .reverse) private var visits: [VisitSaving]
    @Query(sort: \PurchaseLog.date, order: .reverse) private var purchases: [PurchaseLog]
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var rides: [RideLog]
    @Query(sort: \Guest.name) private var guests: [Guest]
    @Query private var periods: [PassPeriod]
    @ViewBuilder let content: (PocketBook) -> Content

    var body: some View {
        content(PocketBook(visits: visits, purchases: purchases, rides: rides,
                           passes: PocketPassCard.all(appState: appState, guests: guests, periods: periods),
                           me: appState.raterOneLabel, hidden: UndoDeleteCenter.shared.hiddenIds))
    }
}
