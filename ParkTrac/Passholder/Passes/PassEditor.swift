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

    /// Closes the current pass year into a `PassPeriod`, then moves on to the new pass. If the old
    /// year can't be saved nothing changes, because moving on without it would lose that year.
    func renew(cost: Double, expiry: Date, tierRaw: String, epic: Bool?, book: SavingsBook, name: String,
               in context: ModelContext, saver: ActivityLogger.Saver = ActivityLogger.defaultSaver) throws {
        let old = details
        let current = book.passes.first { $0.isCurrent && $0.resort == resort.rawValue && $0.holder == holder }
        let firstVisit = book.visits.filter { $0.resort == resort.rawValue && $0.holders.contains(holder) }.map(\.date).min()
        let period = PassPeriod(resort: resort.rawValue, tier: old.tierRaw, cost: old.cost, startDate: current?.start ?? firstVisit ?? .now,
                                endDate: .now, holder: PassHolders.store(holder))
        try ActivityLogger.insert([period], in: context, saver: saver)
        setCost(cost)
        setExpiry(expiry)
        setTier(tierRaw)
        if let epic { setEpic(epic) }
        // The guest's own record; the pass year above is already safe if this has to wait
        if !isMine { try saver(context) }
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
