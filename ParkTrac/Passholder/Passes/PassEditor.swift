import SwiftUI
import SwiftData

/// Reads and changes one person's pass at one resort, wherever it's kept: yours in `AppState`,
/// anyone else's on their `Guest` record. Every screen that edits a pass goes through here.
@MainActor
struct PassEditor {
    let resort: ParkGroup
    let holder: String
    let appState: AppState
    let guests: [Guest]

    private var guest: Guest? { holder == PassHolders.me ? nil : guests.first { PassHolders.guestKey($0.name) == holder } }
    var isMine: Bool { holder == PassHolders.me }

    var details: PassDetails {
        PassBook.details(resort, holder: holder, appState: appState, guests: guests) ?? PassDetails(tierRaw: "", cost: 0)
    }

    // MARK: Changing

    /// Picks another pass, or none. What's already logged keeps the value it had: purchases from
    /// before discounts were saved with them are worked out from the pass held that day, so their
    /// discount is written down first, still marked as an estimate.
    func changeTier(_ raw: String, book: SavingsBook, in context: ModelContext) {
        guard raw != details.tierRaw else { return }
        if keepOlderDiscounts(book: book, in: context) { context.saveOrReport("Your pass") }
        setTier(raw)
    }

    /// True if anything was written
    @discardableResult
    func keepOlderDiscounts(book: SavingsBook, in context: ModelContext) -> Bool {
        guard let pass = book.passes.first(where: { $0.isCurrent && $0.resort == resort.rawValue && $0.holder == holder }) else { return false }
        let name = resort.rawValue
        let found = (try? context.fetch(FetchDescriptor<PurchaseLog>(predicate: #Predicate { $0.resort == name && $0.discountBasis == "" && $0.isAPEligible }))) ?? []
        var wrote = false
        for purchase in found {
            let entry = purchase.ledgerEntry
            guard entry.holder == holder, book.pass(resort: name, holder: holder, on: purchase.date)?.id == pass.id else { continue }
            let discount = book.discount(of: entry).amount
            // Nothing worked out yet: picking a pass is what will
            guard discount != 0 else { continue }
            purchase.listAmount = Money.double(entry.paid + discount)
            purchase.discountAmount = Money.double(discount)
            purchase.discountRate = Money.double(pass.rate(for: purchase.category))
            purchase.discountBasis = DiscountBasis.suggested.rawValue
            purchase.passTierRaw = pass.tierRaw
            wrote = true
        }
        return wrote
    }

    func setTier(_ raw: String) {
        if let guest {
            switch resort {
            case .disney:
                guest.disneyPassTier = raw
                guest.hasDisneyPass = raw != DisneyPassTier.none.rawValue
            case .universal:
                guest.universalPassTier = raw
                if raw != UniversalPassTier.none.rawValue { guest.hasUniversalPass = true }
            case .seaworld:
                guest.seaworldPassTier = raw
                if raw != SeaWorldPassTier.none.rawValue { guest.hasSeaWorldPass = true }
            }
        } else if isMine {
            switch resort {
            case .disney:    appState.disneyPassTier = DisneyPassTier(rawValue: raw) ?? .none
            case .universal: appState.universalPassTier = UniversalPassTier(rawValue: raw) ?? .none
            case .seaworld:  appState.seaworldPassTier = SeaWorldPassTier(rawValue: raw) ?? .none
            }
        }
    }

    func setCost(_ cost: Double) {
        if let guest {
            switch resort {
            case .disney:    guest.disneyPassCost = cost
            case .universal: guest.universalPassCost = cost
            case .seaworld:  guest.seaworldPassCost = cost
            }
        } else if isMine {
            switch resort {
            case .disney:    appState.disneyPassCost = cost
            case .universal: appState.universalPassCost = cost
            case .seaworld:  appState.seaworldPassCost = cost
            }
        }
    }

    func setExpiry(_ date: Date?) {
        if let guest {
            switch resort {
            case .disney:    guest.disneyPassExpiry = date
            case .universal: guest.universalPassExpiry = date
            case .seaworld:  guest.seaworldPassExpiry = date
            }
        } else if isMine {
            switch resort {
            case .disney:    appState.disneyPassExpiry = date
            case .universal: appState.universalPassExpiry = date
            case .seaworld:  appState.seaworldPassExpiry = date
            }
        }
    }

    func setEpic(_ on: Bool) {
        if let guest { guest.hasEpicUniverse = on } else if isMine { appState.universalPassEpic = on }
    }
    func setVolcanoBay(_ on: Bool) {
        if let guest { guest.universalPassVolcanoBay = on } else if isMine { appState.universalPassVolcanoBay = on }
    }

    // MARK: Renewing

    /// Closes the current pass year into a `PassPeriod` and moves on to the new pass. If that can't
    /// be saved nothing changes: moving on without the old year would lose it, and a closed year
    /// with the old pass still open would be closed a second time by trying again.
    func renew(cost: Double, expiry: Date, tierRaw: String, epic: Bool?, book: SavingsBook, name: String,
               in context: ModelContext, saver: ActivityLogger.Saver = ActivityLogger.defaultSaver) throws {
        let old = details
        let current = book.passes.first { $0.isCurrent && $0.resort == resort.rawValue && $0.holder == holder }
        let firstLogged = book.firstLogged(resort: resort.rawValue, holder: holder)
        let period = PassPeriod(resort: resort.rawValue, tier: old.tierRaw, cost: old.cost, startDate: current?.start ?? firstLogged ?? .now,
                                endDate: .now, holder: PassHolders.store(holder))
        func moveOn() {
            setCost(cost)
            setExpiry(expiry)
            setTier(tierRaw)
            if let epic { setEpic(epic) }
        }
        // A guest's pass is a saved record, so it goes in the same save. Yours is a setting.
        let before = guest.map(GuestPassSnapshot.init)
        do {
            try ActivityLogger.insert([period], in: context, saver: saver) { if !isMine { moveOn() } }
        } catch {
            // Older iOS versions take the new record out in a rollback but leave this one changed
            if let guest { before?.restore(guest) }
            throw error
        }
        if isMine { moveOn() }
        scheduleReminder(expiry: expiry, tierRaw: tierRaw, name: name)
    }

    func scheduleReminder(expiry: Date, tierRaw: String, name: String) {
        guard let date = Self.reminderDate(expiry) else { return }
        let pass = PassDetails.tierName(tierRaw, resort: resort)
        NotificationService.shared.schedulePassRenewalReminder(resort: resort.rawValue, passName: isMine ? pass : "\(name)'s \(pass)", date: date)
    }

    static func reminderDate(_ expiry: Date) -> Date? { Calendar.current.date(byAdding: .day, value: -30, to: expiry) }

    // MARK: What's sold

    static func tiers(_ resort: ParkGroup, current: String) -> [String] {
        switch resort {
        case .disney:    return DisneyPassTier.allCases.map(\.rawValue)
        case .universal: return UniversalPassTier.pickerOptions(current: UniversalPassTier(rawValue: current) ?? .none).map(\.rawValue)
        case .seaworld:  return SeaWorldPassTier.allCases.map(\.rawValue)
        }
    }

    static func referencePrice(_ resort: ParkGroup, tierRaw: String, epic: Bool, volcanoBay: Bool) -> Double? {
        switch resort {
        case .disney:    return DisneyPassTier(rawValue: tierRaw).flatMap(PassDiscountRates.referencePrice)
        case .universal: return UniversalPassTier(rawValue: tierRaw).flatMap { PassDiscountRates.referencePrice($0, epic: epic, volcanoBay: volcanoBay) }
        case .seaworld:  return SeaWorldPassTier(rawValue: tierRaw).flatMap(PassDiscountRates.referencePrice)
        }
    }

    static func nextTier(_ resort: ParkGroup, after raw: String) -> String? {
        switch resort {
        case .disney:    return DisneyPassTier(rawValue: raw).flatMap(PassUpgradeAdvisor.nextTier)?.rawValue
        case .universal: return UniversalPassTier(rawValue: raw).flatMap(PassUpgradeAdvisor.nextTier)?.rawValue
        case .seaworld:  return SeaWorldPassTier(rawValue: raw).flatMap(PassUpgradeAdvisor.nextTier)?.rawValue
        }
    }
}

/// A guest's passes before a change, to put back if it can't be saved.
private struct GuestPassSnapshot {
    private let disney: (on: Bool, tier: String, cost: Double, expiry: Date?)
    private let universal: (on: Bool, tier: String, cost: Double, expiry: Date?)
    private let seaworld: (on: Bool, tier: String, cost: Double, expiry: Date?)
    private let epic: Bool

    init(_ g: Guest) {
        disney = (g.hasDisneyPass, g.disneyPassTier, g.disneyPassCost, g.disneyPassExpiry)
        universal = (g.hasUniversalPass, g.universalPassTier, g.universalPassCost, g.universalPassExpiry)
        seaworld = (g.hasSeaWorldPass, g.seaworldPassTier, g.seaworldPassCost, g.seaworldPassExpiry)
        epic = g.hasEpicUniverse
    }

    func restore(_ g: Guest) {
        (g.hasDisneyPass, g.disneyPassTier, g.disneyPassCost, g.disneyPassExpiry) = disney
        (g.hasUniversalPass, g.universalPassTier, g.universalPassCost, g.universalPassExpiry) = universal
        (g.hasSeaWorldPass, g.seaworldPassTier, g.seaworldPassCost, g.seaworldPassExpiry) = seaworld
        g.hasEpicUniverse = epic
    }
}
