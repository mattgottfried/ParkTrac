import SwiftUI
import SwiftData

/// "Your pass costs $9.40 per visit so far" — the pass price amortized across how many times
/// it's actually been used this year (each logged `VisitSaving` is one park entry it covered).
enum PassSavingsCalculator {
    static func costPerVisit(passCost: Double, visits: Int) -> Double? {
        guard passCost > 0, visits > 0 else { return nil }
        return passCost / Double(visits)
    }

    /// Visits still needed to fully recover the pass cost, extrapolating from the average savings
    /// per visit so far. nil once already broken even, or without enough data (no visits, or no
    /// savings yet) to extrapolate from.
    static func visitsToBreakEven(passCost: Double, totalSavings: Double, visits: Int) -> Int? {
        guard passCost > totalSavings, visits > 0 else { return nil }
        let avgPerVisit = totalSavings / Double(visits)
        guard avgPerVisit > 0 else { return nil }
        return Int(((passCost - totalSavings) / avgPerVisit).rounded(.up))
    }
}

/// Pass-period bookkeeping: tapping "I Renewed" snapshots the ending period's cost into a
/// `PassPeriod` row, and `AppState`'s cost/expiry/tier fields move on to represent the new,
/// still-open period. Lifetime numbers (below) are unaffected by renewing; "this pass year"
/// numbers reset to start counting from the renewal date.
enum PassPeriodStats {
    /// The current (ongoing) period's start for a resort — the end of its most recent past
    /// period, or nil with no renewal history yet (lifetime and this-period are then identical).
    static func currentPeriodStart(pastPeriods: [(resort: String, endDate: Date)], resort: String) -> Date? {
        pastPeriods.filter { $0.resort == resort }.map(\.endDate).max()
    }

    /// Every pass ever paid for this resort — past periods' costs plus the current, still-open one.
    static func lifetimeCost(pastPeriods: [(resort: String, cost: Double)], resort: String, currentCost: Double) -> Double {
        pastPeriods.filter { $0.resort == resort }.map(\.cost).reduce(0, +) + currentCost
    }

    /// How much the pass has cost across every renewal — "$769 → $999 over 3 renewals (+30%)".
    /// nil with no renewal history yet (nothing to trend).
    static func costTrend(pastPeriods: [(resort: String, cost: Double, startDate: Date)], resort: String, currentCost: Double) -> PassCostTrend? {
        let periods = pastPeriods.filter { $0.resort == resort }.sorted { $0.startDate < $1.startDate }
        guard let first = periods.first else { return nil }
        return PassCostTrend(firstCost: first.cost, currentCost: currentCost, renewalCount: periods.count)
    }

    /// Which pass year (past periods, plus the current still-open one) had the best ROI —
    /// "your best pass year" — once there are at least 2 years to compare. `years` only needs
    /// gate/parking savings, not the discount-rate math (a looser, best-effort fun stat, same
    /// spirit as `DayRecap.costPerRide`), since a past period's tier-specific discount rate
    /// isn't worth re-deriving here.
    static func bestPassYear(years: [PassYear], resort: String) -> PassYear? {
        let matches = years.filter { $0.resort == resort }
        guard matches.count >= 2 else { return nil }
        return matches.max { $0.netSavings < $1.netSavings }
    }

    /// Cost per visit for each pass year (past periods plus the current one), chronological —
    /// nil entries are years with no logged visits (yet). nil overall with fewer than 2 years.
    static func costPerVisitTrend(years: [(startDate: Date, cost: Double, visitCount: Int)]) -> [Double?]? {
        guard years.count >= 2 else { return nil }
        return years.sorted { $0.startDate < $1.startDate }
            .map { PassSavingsCalculator.costPerVisit(passCost: $0.cost, visits: $0.visitCount) }
    }

    /// "$192 → $90 → $64" for display, skipping years with no visits yet.
    static func costPerVisitTrendText(_ trend: [Double?]) -> String {
        trend.map { perVisit in perVisit.map { String(format: "$%.0f", $0) } ?? "–" }
            .joined(separator: " → ")
    }
}

struct PassCostTrend: Equatable {
    let firstCost: Double
    let currentCost: Double
    let renewalCount: Int
    var percentChange: Double? {
        guard firstCost > 0 else { return nil }
        return (currentCost - firstCost) / firstCost * 100
    }
}

struct PassYear: Equatable {
    let resort: String
    let tier: String
    let startDate: Date
    let endDate: Date?       // nil = still open (the current year)
    let cost: Double
    let visitCount: Int
    let netSavings: Double
}

/// Discount rates by tier (not just the currently-selected one) — needed both by
/// `PassSavingsView`'s own tier and by `PassUpgradeAdvisor`'s "what if I upgraded" comparison.
/// Source: Official Disney/Universal passholder discount pages (verified May 2026).
enum PassDiscountRates {
    /// All Disney AP tiers receive the same discount rates.
    static func disneyMerchRate(_ tier: DisneyPassTier) -> Double { tier != .none ? 0.20 : 0 }
    static func disneyFoodRate(_ tier: DisneyPassTier) -> Double { tier != .none ? 0.10 : 0 }

    /// Universal rates vary by tier.
    static func universalMerchRate(_ tier: UniversalPassTier) -> Double {
        switch tier {
        case .premier:              return 0.15
        case .preferred:            return 0.10
        case .power, .select, .seasonal, .none: return 0
        }
    }
    static func universalFoodRate(_ tier: UniversalPassTier) -> Double {
        switch tier {
        case .premier:              return 0.15
        case .preferred:            return 0.10
        case .power, .select, .seasonal, .none: return 0
        }
    }

    /// SeaWorld Orlando (seaworld.com/orlando/annual-pass/benefits, Dec 2026).
    static func seaworldMerchRate(_ tier: SeaWorldPassTier) -> Double {
        switch tier {
        case .none:     return 0
        case .bronze:   return 0.05
        case .silver:   return 0.10
        case .gold:     return 0.20
        case .platinum: return 0.30
        }
    }
    static func seaworldFoodRate(_ tier: SeaWorldPassTier) -> Double {
        switch tier {
        case .none, .bronze: return 0
        case .silver:        return 0.05
        case .gold:          return 0.10
        case .platinum:      return 0.15
        }
    }

    /// SeaWorld-only pass, sale prices from Florida Review's 2026–27 guide — SeaWorld runs sales
    /// often and passes that add Aquatica or Busch Gardens cost more.
    static func referencePrice(_ tier: SeaWorldPassTier) -> Double? {
        switch tier {
        case .none:     return nil
        case .bronze:   return 171
        case .silver:   return 198
        case .gold:     return 222
        case .platinum: return 351
        }
    }

    /// Typical sticker price for a tier, same figures as the cost field's placeholder text —
    /// used as a reference "what the next tier up usually costs" starting point for the
    /// upgrade advisor (the guest can still type in their own actual price).
    static func referencePrice(_ tier: DisneyPassTier) -> Double? {
        switch tier {
        case .incredi:   return 1399
        case .sorcerer:  return 1099
        case .pirate:    return 769
        case .pixieDust: return 399
        case .none:      return nil
        }
    }
    /// Universal's Florida-resident retail prices (plus tax) from its Dec 1, 2026 press release:
    /// USF/IOA, + Volcano Bay, + Epic Universe, + both. Select is retired (last known price).
    static func referencePrice(_ tier: UniversalPassTier, epic: Bool = false, volcanoBay: Bool = false) -> Double? {
        let p: (twoPark: Double, vb: Double, epic: Double, epicVB: Double)
        switch tier {
        case .premier:   p = (829.99, 1019.99, 1199.99, 1389.99)
        case .preferred: p = (549.99, 659.99, 799.99, 909.99)
        case .power:     p = (389.99, 499.99, 579.99, 689.99)
        case .seasonal:  p = (329.99, 429.99, 449.99, 549.99)
        case .select:    return 229
        case .none:      return nil
        }
        switch (epic, volcanoBay) {
        case (false, false): return p.twoPark
        case (false, true):  return p.vb
        case (true, false):  return p.epic
        case (true, true):   return p.epicVB
        }
    }
}

/// Whether upgrading to the next tier up would be worth it, purely on discount-rate math — this
/// doesn't account for blockout-date access, which is the other real reason to upgrade and isn't
/// quantifiable from data this app has.
enum PassUpgradeAdvisor {
    struct Comparison: Equatable {
        let costDifference: Double        // upgradeCost − currentCost (positive = upgrade costs more)
        let extraDiscountSavings: Double  // discount savings at upgrade rates − at current rates, from spend so far
        var netDifference: Double { costDifference - extraDiscountSavings }
    }

    static func compare(currentCost: Double, upgradeCost: Double, merchSpend: Double, foodSpend: Double,
                        currentMerchRate: Double, currentFoodRate: Double,
                        upgradeMerchRate: Double, upgradeFoodRate: Double) -> Comparison {
        func discountSavings(merchRate: Double, foodRate: Double) -> Double {
            let merch = merchRate > 0 ? merchSpend * merchRate / (1 - merchRate) : 0
            let food = foodRate > 0 ? foodSpend * foodRate / (1 - foodRate) : 0
            return merch + food
        }
        let extra = discountSavings(merchRate: upgradeMerchRate, foodRate: upgradeFoodRate)
            - discountSavings(merchRate: currentMerchRate, foodRate: currentFoodRate)
        return Comparison(costDifference: upgradeCost - currentCost, extraDiscountSavings: extra)
    }

    /// The next tier up in each ladder, or nil already at the top.
    static func nextTier(_ tier: DisneyPassTier) -> DisneyPassTier? {
        let tiers = DisneyPassTier.allCases.filter { $0 != .none }
        guard let idx = tiers.firstIndex(of: tier), idx + 1 < tiers.count else { return nil }
        return tiers[idx + 1]
    }
    static func nextTier(_ tier: UniversalPassTier) -> UniversalPassTier? {
        if tier == .select { return .power }   // retired tier sat between Seasonal and Power
        let tiers = UniversalPassTier.currentLineup
        guard let idx = tiers.firstIndex(of: tier), idx + 1 < tiers.count else { return nil }
        return tiers[idx + 1]
    }
}

extension PassUpgradeAdvisor {
    static func nextTier(_ tier: SeaWorldPassTier) -> SeaWorldPassTier? {
        let tiers = SeaWorldPassTier.allCases.filter { $0 != .none }
        guard let idx = tiers.firstIndex(of: tier), idx + 1 < tiers.count else { return nil }
        return tiers[idx + 1]
    }
}

/// Everything `savingsSummaryCard` needs for one resort, one scope (lifetime or this pass year).
private struct PassScopeNumbers {
    let visitSavings: Double
    let parkingSavings: Double
    let parkingCount: Int
    let merchSpend: Double
    let foodSpend: Double
    let discountSavings: Double
    let totalSavings: Double
    let visitCount: Int
}

struct PassSavingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VisitSaving.date, order: .reverse) private var allSavings: [VisitSaving]
    @Query(sort: \PurchaseLog.date, order: .reverse) private var allPurchases: [PurchaseLog]
    @Query private var allPeriods: [PassPeriod]
    @Query(sort: \Guest.name) private var guests: [Guest]
    /// Whose pass this screen shows (`PassHolders` key)
    @State private var holderKey = PassHolders.me
    @State private var newHolderName = ""
    @State private var saveFailure: SaveFailure?

    @State private var showAddVisit = false
    @State private var showRenewDisney = false
    @State private var showRenewUniversal = false
    @State private var showUpgradeUniversal = false
    @State private var showRenewSeaWorld = false
    @State private var showUpgradeSeaWorld = false

    // MARK: - Pass holder (you, or a party guest with their own pass)

    /// You first, then guests with a pass
    private var holders: [(key: String, name: String)] {
        [(PassHolders.me, appState.raterOneLabel)] + guests
            .filter { $0.hasAnyPass && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { (PassHolders.guestKey($0.name), $0.name) }
    }
    private var holderName: String { holders.first { $0.key == holderKey }?.name ?? appState.raterOneLabel }
    private var selectedGuest: Guest? {
        holderKey == PassHolders.me ? nil : guests.first { PassHolders.guestKey($0.name) == holderKey }
    }

    // The selected holder's pass — AppState for you, the Guest record for anyone else
    private var dTier: DisneyPassTier {
        get { selectedGuest.map { DisneyPassTier(rawValue: $0.disneyPassTier) ?? .none } ?? appState.disneyPassTier }
        nonmutating set {
            if let g = selectedGuest { g.disneyPassTier = newValue.rawValue; g.hasDisneyPass = newValue != .none }
            else { appState.disneyPassTier = newValue }
        }
    }
    private var uTier: UniversalPassTier {
        get { selectedGuest.map { UniversalPassTier(rawValue: $0.universalPassTier) ?? .none } ?? appState.universalPassTier }
        nonmutating set {
            if let g = selectedGuest { g.universalPassTier = newValue.rawValue }
            else { appState.universalPassTier = newValue }
        }
    }
    private var dCost: Double {
        get { selectedGuest?.disneyPassCost ?? appState.disneyPassCost }
        nonmutating set { if let g = selectedGuest { g.disneyPassCost = newValue } else { appState.disneyPassCost = newValue } }
    }
    private var uCost: Double {
        get { selectedGuest?.universalPassCost ?? appState.universalPassCost }
        nonmutating set { if let g = selectedGuest { g.universalPassCost = newValue } else { appState.universalPassCost = newValue } }
    }
    private var dExpiry: Date? {
        get { selectedGuest.map(\.disneyPassExpiry) ?? appState.disneyPassExpiry }
        nonmutating set { if let g = selectedGuest { g.disneyPassExpiry = newValue } else { appState.disneyPassExpiry = newValue } }
    }
    private var uExpiry: Date? {
        get { selectedGuest.map(\.universalPassExpiry) ?? appState.universalPassExpiry }
        nonmutating set { if let g = selectedGuest { g.universalPassExpiry = newValue } else { appState.universalPassExpiry = newValue } }
    }
    private var uEpic: Bool {
        get { selectedGuest?.hasEpicUniverse ?? appState.universalPassEpic }
        nonmutating set { if let g = selectedGuest { g.hasEpicUniverse = newValue } else { appState.universalPassEpic = newValue } }
    }
    private var uVB: Bool {
        get { selectedGuest?.universalPassVolcanoBay ?? appState.universalPassVolcanoBay }
        nonmutating set { if let g = selectedGuest { g.universalPassVolcanoBay = newValue } else { appState.universalPassVolcanoBay = newValue } }
    }

    private var sTier: SeaWorldPassTier {
        get { selectedGuest.map { SeaWorldPassTier(rawValue: $0.seaworldPassTier) ?? .none } ?? appState.seaworldPassTier }
        nonmutating set {
            // The pass flag stays on (like Universal's) so picking "None" doesn't drop the person
            // from "Whose Pass" mid-edit
            if let g = selectedGuest {
                g.seaworldPassTier = newValue.rawValue
                if newValue != .none { g.hasSeaWorldPass = true }
            } else { appState.seaworldPassTier = newValue }
        }
    }
    private var sCost: Double {
        get { selectedGuest?.seaworldPassCost ?? appState.seaworldPassCost }
        nonmutating set { if let g = selectedGuest { g.seaworldPassCost = newValue } else { appState.seaworldPassCost = newValue } }
    }
    private var sExpiry: Date? {
        get { selectedGuest.map(\.seaworldPassExpiry) ?? appState.seaworldPassExpiry }
        nonmutating set { if let g = selectedGuest { g.seaworldPassExpiry = newValue } else { appState.seaworldPassExpiry = newValue } }
    }

    private func cost(_ resort: ParkGroup) -> Double {
        switch resort {
        case .disney: return dCost
        case .universal: return uCost
        case .seaworld: return sCost
        }
    }
    private func tierRaw(_ resort: ParkGroup) -> String {
        switch resort {
        case .disney: return dTier.rawValue
        case .universal: return uTier.rawValue
        case .seaworld: return sTier.rawValue
        }
    }

    /// This holder's past pass years, visits (ticket or parking credited to them) and purchases
    private var pastPeriods: [PassPeriod] { allPeriods.filter { PassHolders.key($0.holder) == holderKey } }
    private var holderSavings: [VisitSaving] {
        allSavings.filter { PassHolders.gateCounts($0, for: holderKey) || PassHolders.parkingCounts($0, for: holderKey) }
    }
    private var holderPurchases: [PurchaseLog] { allPurchases.filter { PassHolders.key($0.passHolder) == holderKey } }
    /// What one visit is worth to this holder
    private func value(_ s: VisitSaving) -> (gate: Double, parking: Double) {
        (PassHolders.gateCounts(s, for: holderKey) ? s.gateValue : 0,
         PassHolders.parkingCounts(s, for: holderKey) ? s.parkingValue : 0)
    }

    // MARK: - Discount rates per pass tier

    private var disneyMerchRate: Double { PassDiscountRates.disneyMerchRate(dTier) }
    private var disneyFoodRate:  Double { PassDiscountRates.disneyFoodRate(dTier) }
    private var universalMerchRate: Double { PassDiscountRates.universalMerchRate(uTier) }
    private var universalFoodRate: Double { PassDiscountRates.universalFoodRate(uTier) }

    private func merchRate(_ resort: ParkGroup) -> Double {
        switch resort {
        case .disney: return disneyMerchRate
        case .universal: return universalMerchRate
        case .seaworld: return PassDiscountRates.seaworldMerchRate(sTier)
        }
    }
    private func foodRate(_ resort: ParkGroup) -> Double {
        switch resort {
        case .disney: return disneyFoodRate
        case .universal: return universalFoodRate
        case .seaworld: return PassDiscountRates.seaworldFoodRate(sTier)
        }
    }

    // MARK: - Pass periods

    private var pastPeriodEndDates: [(resort: String, endDate: Date)] {
        pastPeriods.map { (resort: $0.resort, endDate: $0.endDate) }
    }
    private var pastPeriodCosts: [(resort: String, cost: Double)] {
        pastPeriods.map { (resort: $0.resort, cost: $0.cost) }
    }

    /// nil = no renewal history yet, so "this pass year" and "lifetime" are the same thing.
    private func periodStart(_ resort: ParkGroup) -> Date? {
        PassPeriodStats.currentPeriodStart(pastPeriods: pastPeriodEndDates, resort: resort.rawValue)
    }

    private func lifetimeCost(_ resort: ParkGroup, currentCost: Double) -> Double {
        PassPeriodStats.lifetimeCost(pastPeriods: pastPeriodCosts, resort: resort.rawValue, currentCost: currentCost)
    }

    private func costTrend(_ resort: ParkGroup, currentCost: Double) -> PassCostTrend? {
        let periods = pastPeriods.filter { $0.resort == resort.rawValue }
            .map { (resort: $0.resort, cost: $0.cost, startDate: $0.startDate) }
        return PassPeriodStats.costTrend(pastPeriods: periods, resort: resort.rawValue, currentCost: currentCost)
    }

    /// Gate ticket + parking savings logged within a date range (the discount-free basis for `PassYear`).
    private func visitSavingsNet(resort: ParkGroup, from: Date, to: Date) -> Double {
        savingsInRange(resort: resort, from: from, to: to).map { let v = value($0); return v.gate + v.parking }.reduce(0, +)
    }

    private func visitCount(resort: ParkGroup, from: Date, to: Date) -> Int {
        savingsInRange(resort: resort, from: from, to: to).filter { PassHolders.gateCounts($0, for: holderKey) }.count
    }

    private func savingsInRange(resort: ParkGroup, from: Date, to: Date) -> [VisitSaving] {
        holderSavings.filter { $0.resort == resort.rawValue && $0.date >= from && $0.date < to }
    }

    private func passYears(_ resort: ParkGroup, currentTierRaw: String, currentCost: Double) -> [PassYear] {
        let past = pastPeriods.filter { $0.resort == resort.rawValue }.map { period -> PassYear in
            let visits = visitCount(resort: resort, from: period.startDate, to: period.endDate)
            let net = visitSavingsNet(resort: resort, from: period.startDate, to: period.endDate) - period.cost
            return PassYear(resort: resort.rawValue, tier: period.tier, startDate: period.startDate, endDate: period.endDate,
                            cost: period.cost, visitCount: visits, netSavings: net)
        }
        let currentStart = periodStart(resort) ?? past.map(\.startDate).min() ?? .distantPast
        let currentVisits = visitCount(resort: resort, from: currentStart, to: .distantFuture)
        let currentNet = visitSavingsNet(resort: resort, from: currentStart, to: .distantFuture) - currentCost
        let currentYear = PassYear(resort: resort.rawValue, tier: currentTierRaw, startDate: currentStart, endDate: nil,
                                   cost: currentCost, visitCount: currentVisits, netSavings: currentNet)
        return past + [currentYear]
    }

    private func bestPassYear(_ resort: ParkGroup, currentTierRaw: String, currentCost: Double) -> PassYear? {
        PassPeriodStats.bestPassYear(years: passYears(resort, currentTierRaw: currentTierRaw, currentCost: currentCost), resort: resort.rawValue)
    }

    private func costPerVisitTrend(_ resort: ParkGroup, currentTierRaw: String, currentCost: Double) -> [Double?]? {
        let years = passYears(resort, currentTierRaw: currentTierRaw, currentCost: currentCost)
            .map { (startDate: $0.startDate, cost: $0.cost, visitCount: $0.visitCount) }
        return PassPeriodStats.costPerVisitTrend(years: years)
    }

    /// Discount-free financial comparison against the next tier up, from this pass year's spend
    /// so far. nil already at the top tier.
    private func upgradeComparison(_ resort: ParkGroup, currentTierRaw: String, currentCost: Double) -> (nextTierName: String, comparison: PassUpgradeAdvisor.Comparison)? {
        let thisYear = numbers(resort: resort, since: periodStart(resort),
                               merchRate: merchRate(resort), foodRate: foodRate(resort))
        switch resort {
        case .disney:
            guard let next = PassUpgradeAdvisor.nextTier(dTier) else { return nil }
            let upgradeCost = PassDiscountRates.referencePrice(next) ?? currentCost
            let comparison = PassUpgradeAdvisor.compare(
                currentCost: currentCost, upgradeCost: upgradeCost, merchSpend: thisYear.merchSpend, foodSpend: thisYear.foodSpend,
                currentMerchRate: disneyMerchRate, currentFoodRate: disneyFoodRate,
                upgradeMerchRate: PassDiscountRates.disneyMerchRate(next), upgradeFoodRate: PassDiscountRates.disneyFoodRate(next))
            return (next.rawValue, comparison)
        case .universal:
            guard let next = PassUpgradeAdvisor.nextTier(uTier) else { return nil }
            let upgradeCost = PassDiscountRates.referencePrice(next, epic: uEpic,
                                                               volcanoBay: uVB) ?? currentCost
            let comparison = PassUpgradeAdvisor.compare(
                currentCost: currentCost, upgradeCost: upgradeCost, merchSpend: thisYear.merchSpend, foodSpend: thisYear.foodSpend,
                currentMerchRate: universalMerchRate, currentFoodRate: universalFoodRate,
                upgradeMerchRate: PassDiscountRates.universalMerchRate(next), upgradeFoodRate: PassDiscountRates.universalFoodRate(next))
            return (next.displayName, comparison)
        case .seaworld:
            guard let next = PassUpgradeAdvisor.nextTier(sTier) else { return nil }
            let upgradeCost = PassDiscountRates.referencePrice(next) ?? currentCost
            let comparison = PassUpgradeAdvisor.compare(
                currentCost: currentCost, upgradeCost: upgradeCost, merchSpend: thisYear.merchSpend, foodSpend: thisYear.foodSpend,
                currentMerchRate: merchRate(.seaworld), currentFoodRate: foodRate(.seaworld),
                upgradeMerchRate: PassDiscountRates.seaworldMerchRate(next), upgradeFoodRate: PassDiscountRates.seaworldFoodRate(next))
            return (next.rawValue, comparison)
        }
    }

    // MARK: - Savings calculations

    /// `since` nil = lifetime; otherwise only visits/purchases on or after that date (this pass year).
    private func numbers(resort: ParkGroup, since: Date?, merchRate: Double, foodRate: Double) -> PassScopeNumbers {
        func inScope(_ entryResort: String, _ date: Date) -> Bool {
            guard entryResort == resort.rawValue else { return false }
            guard let since else { return true }
            return date >= since
        }
        let savings = holderSavings.filter { inScope($0.resort, $0.date) }
        let purchases = holderPurchases.filter { inScope($0.resort, $0.date) }
        let visitSavings = savings.map { value($0).gate }.reduce(0, +)
        let parkingSavings = savings.map { value($0).parking }.reduce(0, +)
        let parkingCount = savings.filter { value($0).parking > 0 }.count
        // Only purchases marked AP eligible count toward discount savings.
        let merchSpend = purchases.filter { $0.category == "Merchandise" && $0.isAPEligible }.map(\.amount).reduce(0, +)
        let foodSpend = purchases.filter { $0.category == "Food" && $0.isAPEligible }.map(\.amount).reduce(0, +)
        // Amounts entered are post-discount (what the user actually paid):
        // to recover the original discount amount, savings = paid × rate / (1 − rate).
        let merch = merchRate > 0 ? merchSpend * merchRate / (1 - merchRate) : 0
        let food = foodRate > 0 ? foodSpend * foodRate / (1 - foodRate) : 0
        let discountSavings = merch + food
        return PassScopeNumbers(visitSavings: visitSavings, parkingSavings: parkingSavings, parkingCount: parkingCount,
                                merchSpend: merchSpend, foodSpend: foodSpend, discountSavings: discountSavings,
                                totalSavings: visitSavings + parkingSavings + discountSavings,
                                visitCount: savings.filter { PassHolders.gateCounts($0, for: holderKey) }.count)
    }

    // MARK: - Body

    var body: some View {
        Form {
            if holders.count > 1 {
                Section {
                    Picker("Whose Pass", selection: $holderKey) {
                        ForEach(holders, id: \.key) { Text($0.name).tag($0.key) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Visits count for everyone whose pass was used; parking and discounts count for whoever's pass covered them.")
                }
            }

            if let guest = selectedGuest {
                guestPassSection(guest)
            }

            // Pass cost entry
            if dTier != .none {
                Section {
                    passCostRow(
                        label: dTier.rawValue,
                        cost: dCost,
                        placeholder: disneyPassPricePlaceholder,
                        onChange: { dCost = $0 }
                    )
                    Button("I Renewed") { showRenewDisney = true }
                } header: {
                    Text("Disney Pass Cost")
                } footer: {
                    if let start = periodStart(.disney) {
                        Text("This pass year started \(start.formatted(date: .abbreviated, time: .omitted)).")
                    }
                }
            }

            if uTier != .none {
                Section {
                    passCostRow(
                        label: uTier.displayName + (uEpic ? " + Epic" : ""),
                        cost: uCost,
                        placeholder: universalPassPricePlaceholder,
                        onChange: { uCost = $0 }
                    )
                    Button("I Renewed") { showRenewUniversal = true }
                    Button("I Upgraded") { showUpgradeUniversal = true }
                } header: {
                    Text("Universal Pass Cost")
                } footer: {
                    if let start = periodStart(.universal) {
                        Text("This pass year started \(start.formatted(date: .abbreviated, time: .omitted)).")
                    }
                }
            }

            if sTier != .none { seaworldCostSection }

            // Each resort: this pass year, then lifetime
            Group {
                if dTier != .none { summarySections(.disney, label: "Disney") }
                if uTier != .none { summarySections(.universal, label: "Universal") }
                if sTier != .none { summarySections(.seaworld, label: "SeaWorld") }
            }

            // Visit log
            Section {
                Button {
                    showAddVisit = true
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                        Text("Log a Visit").fontWeight(.semibold)
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(.vertical, 6)
                }
                .listRowBackground(Color.green)

                if allSavings.isEmpty {
                    Text("Log your first visit to track gate ticket and parking savings.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(allSavings) { saving in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(saving.note.isEmpty ? saving.resort : saving.note)
                                    .font(.subheadline)
                                Text(saving.date, style: .date)
                                    .font(.caption).foregroundStyle(.secondary)
                                if holders.count > 1 {
                                    Text(NameList.format(saving.holders.map(name(for:))))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                if saving.parkingValue > 0 {
                                    Text("Ticket \(saving.gateValue, format: .currency(code: "USD"))\(saving.holders.count > 1 ? " × \(saving.holders.count)" : "") + \(saving.parkingType.lowercased()) parking \(saving.parkingValue, format: .currency(code: "USD"))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(saving.totalValue, format: .currency(code: "USD"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { modelContext.delete(allSavings[i]) }
                        modelContext.saveOrReport("Your visit savings")
                    }
                }
            } header: {
                HStack {
                    Text("Visit Savings")
                    Spacer()
                    Button { showAddVisit = true } label: {
                        Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Log a visit")
                }
            } footer: {
                Text("Log the gate ticket price and parking you would have paid for each visit. Discounts on food and merchandise are calculated automatically from your Spending log.")
                    .font(.caption)
            }

            if dTier == .none && uTier == .none && sTier == .none && selectedGuest == nil {
                Section {
                    Text("Set up your annual passes in Annual Passes to start tracking savings.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    TextField("Add a pass holder (e.g. \(appState.raterTwoLabel))", text: $newHolderName)
                    Button("Add") { addHolder() }
                        .disabled(newHolderName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Pass Holders")
            } footer: {
                Text("Track someone else's pass here too — their own price, expiry, renewals and savings.")
            }
        }
        .navigationTitle("Pass Savings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddVisit) {
            AddVisitSavingSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showRenewDisney) {
            RenewPassSheet(resortLabel: "Disney", tierOptions: DisneyPassTier.allCases.map(\.rawValue),
                          currentTierRaw: dTier.rawValue, oldCost: dCost,
                          oldExpiry: dExpiry) { newCost, newExpiry, newTierRaw, _ in
                try renew(.disney, newCost: newCost, newExpiry: newExpiry, newTierRaw: newTierRaw)
            }
        }
        .saveFailureAlert($saveFailure)
        .sheet(isPresented: $showRenewUniversal) {
            RenewPassSheet(resortLabel: "Universal", tierOptions: universalTierOptions,
                          tierLabel: UniversalPassTier.displayName(forRaw:),
                          currentTierRaw: uTier.rawValue, oldCost: uCost,
                          oldExpiry: uExpiry,
                          epicChoice: uEpic) { newCost, newExpiry, newTierRaw, epic in
                try renew(.universal, newCost: newCost, newExpiry: newExpiry, newTierRaw: newTierRaw)
                if let epic { uEpic = epic }
            }
        }
        .sheet(isPresented: $showUpgradeUniversal) {
            RenewPassSheet(resortLabel: "Universal", tierOptions: universalTierOptions,
                          tierLabel: UniversalPassTier.displayName(forRaw:),
                          currentTierRaw: uTier.rawValue, oldCost: uCost,
                          oldExpiry: uExpiry,
                          epicChoice: true, isUpgrade: true) { newCost, newExpiry, newTierRaw, epic in
                try renew(.universal, newCost: newCost, newExpiry: newExpiry, newTierRaw: newTierRaw)
                if let epic { uEpic = epic }
            }
        }
        .sheet(isPresented: $showRenewSeaWorld) {
            RenewPassSheet(resortLabel: "SeaWorld", tierOptions: SeaWorldPassTier.allCases.map(\.rawValue),
                          currentTierRaw: sTier.rawValue, oldCost: sCost,
                          oldExpiry: sExpiry) { newCost, newExpiry, newTierRaw, _ in
                try renew(.seaworld, newCost: newCost, newExpiry: newExpiry, newTierRaw: newTierRaw)
            }
        }
        .sheet(isPresented: $showUpgradeSeaWorld) {
            RenewPassSheet(resortLabel: "SeaWorld", tierOptions: SeaWorldPassTier.allCases.map(\.rawValue),
                          currentTierRaw: sTier.rawValue, oldCost: sCost,
                          oldExpiry: sExpiry, isUpgrade: true, upgradeRestartsYear: false) { newCost, newExpiry, newTierRaw, _ in
                try renew(.seaworld, newCost: newCost, newExpiry: newExpiry, newTierRaw: newTierRaw)
            }
        }
    }

    private var seaworldCostSection: some View {
        Section {
            passCostRow(
                label: sTier.rawValue + " (SeaWorld)",
                cost: sCost,
                placeholder: Self.pricePlaceholder(PassDiscountRates.referencePrice(sTier)),
                onChange: { sCost = $0 }
            )
            Button("I Renewed") { showRenewSeaWorld = true }
            Button("I Upgraded") { showUpgradeSeaWorld = true }
        } header: {
            Text("SeaWorld Pass Cost")
        } footer: {
            if let start = periodStart(.seaworld) {
                Text("This pass year started \(start.formatted(date: .abbreviated, time: .omitted)).")
            } else if sCost == 0 {
                Text("SeaWorld runs sales often, so enter what you actually paid. The example is for a SeaWorld-only pass.")
            }
        }
    }

    /// One resort's savings: this pass year, the upgrade question, then lifetime once there's
    /// renewal history.
    @ViewBuilder
    private func summarySections(_ resort: ParkGroup, label: String) -> some View {
        let passCost = cost(resort)
        let merch = merchRate(resort)
        let food = foodRate(resort)
        let thisYear = numbers(resort: resort, since: periodStart(resort), merchRate: merch, foodRate: food)
        Section {
            savingsSummaryCard(resort: resort.rawValue, passCost: passCost, net: thisYear.totalSavings - passCost,
                               merchRate: merch, foodRate: food, numbers: thisYear)
        } header: {
            Text("\(label) Savings — This Pass Year")
        }
        .onAppear { checkPennyPincher(passCost: passCost, net: thisYear.totalSavings - passCost) }

        upgradeSection(resort, currentTierRaw: tierRaw(resort), currentCost: passCost)

        if periodStart(resort) != nil {
            let lifetime = numbers(resort: resort, since: nil, merchRate: merch, foodRate: food)
            let paid = lifetimeCost(resort, currentCost: passCost)
            Section {
                savingsSummaryCard(resort: resort.rawValue, passCost: paid, net: lifetime.totalSavings - paid,
                                   merchRate: merch, foodRate: food, numbers: lifetime)
            } header: {
                Text("\(label) Savings — Lifetime")
            } footer: {
                Text("Every \(label) pass you've paid for, vs. every visit you've ever logged.")
            }
            .onAppear { checkPennyPincher(passCost: paid, net: lifetime.totalSavings - paid) }
            passHistorySection(resort, label: label, currentTierRaw: tierRaw(resort), currentCost: passCost)
        }
    }

    /// Marks the Penny Pincher badge earned the moment a scope's net savings cover its cost —
    /// once marked it's never unmarked (see `PennyPincher`'s doc comment).
    private func checkPennyPincher(passCost: Double, net: Double) {
        guard passCost > 0, net >= 0 else { return }
        PennyPincher.markBrokeEven()
    }

    /// Snapshots the ending period into a `PassPeriod`, then moves `AppState`'s fields on to the
    /// new one and reschedules the 30-day renewal reminder. Throws, with nothing changed, if the
    /// ending period can't be saved: moving on without it would lose that pass year.
    private func renew(_ resort: ParkGroup, newCost: Double, newExpiry: Date, newTierRaw: String) throws {
        let oldCost = cost(resort)
        let oldTierRaw = tierRaw(resort)
        let earliestVisit = holderSavings.filter { $0.resort == resort.rawValue }.map(\.date).min()
        let start = periodStart(resort) ?? earliestVisit ?? .now
        try modelContext.insertAndSave(PassPeriod(resort: resort.rawValue, tier: oldTierRaw, cost: oldCost,
                                                  startDate: start, endDate: .now, holder: holderKey))

        switch resort {
        case .disney:
            dCost = newCost
            dExpiry = newExpiry
            if let tier = DisneyPassTier(rawValue: newTierRaw) { dTier = tier }
        case .universal:
            uCost = newCost
            uExpiry = newExpiry
            if let tier = UniversalPassTier(rawValue: newTierRaw) { uTier = tier }
        case .seaworld:
            sCost = newCost
            sExpiry = newExpiry
            if let tier = SeaWorldPassTier(rawValue: newTierRaw) { sTier = tier }
        }
        if let reminderDate = Calendar.current.date(byAdding: .day, value: -30, to: newExpiry) {
            var passName = resort == .universal ? UniversalPassTier.displayName(forRaw: newTierRaw) : newTierRaw
            if selectedGuest != nil { passName = "\(holderName)'s \(passName)" }
            NotificationService.shared.schedulePassRenewalReminder(resort: resort.rawValue, passName: passName, date: reminderDate)
        }
    }

    // MARK: - Pass holders

    private func name(for key: String) -> String {
        holders.first { $0.key == key }?.name ?? (key.hasPrefix("guest:") ? String(key.dropFirst(6)) : appState.raterOneLabel)
    }

    private func addHolder() {
        let name = newHolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            if let g = guests.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                if !g.hasAnyPass { markPass(g) }
                try RecordSaving.save(modelContext)
                holderKey = PassHolders.guestKey(g.name)
            } else {
                let guest = Guest(name: name)
                markPass(guest)
                try modelContext.insertAndSave(guest)
                holderKey = PassHolders.guestKey(name)
            }
            newHolderName = ""
        } catch {
            saveFailure = SaveFailure(name, error) { addHolder() }
        }
    }

    /// A new holder starts with a pass at the resort you're using; their tiers are picked next.
    private func markPass(_ guest: Guest) {
        if appState.selectedResort == .seaworld { guest.hasSeaWorldPass = true } else { guest.hasUniversalPass = true }
    }

    /// A guest's tiers, add-ons and expiry dates (yours live in Annual Passes)
    private func guestPassSection(_ guest: Guest) -> some View {
        Section {
            Picker("Disney Pass", selection: Binding(get: { dTier }, set: { dTier = $0 })) {
                ForEach(DisneyPassTier.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if dTier != .none {
                DatePicker("Disney Expiry", selection: Binding(get: { dExpiry ?? .now }, set: { dExpiry = $0 }),
                           displayedComponents: .date)
            }
            Picker("Universal Pass", selection: Binding(get: { uTier }, set: { uTier = $0 })) {
                ForEach(UniversalPassTier.pickerOptions(current: uTier), id: \.self) { Text($0.displayName).tag($0) }
            }
            if uTier != .none {
                Toggle("Includes Epic Universe", isOn: Binding(get: { uEpic }, set: { uEpic = $0 }))
                Toggle("Includes Volcano Bay", isOn: Binding(get: { uVB }, set: { uVB = $0 }))
                DatePicker("Universal Expiry", selection: Binding(get: { uExpiry ?? .now }, set: { uExpiry = $0 }),
                           displayedComponents: .date)
            }
            Picker("SeaWorld Pass", selection: Binding(get: { sTier }, set: { sTier = $0 })) {
                ForEach(SeaWorldPassTier.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if sTier != .none {
                DatePicker("SeaWorld Expiry", selection: Binding(get: { sExpiry ?? .now }, set: { sExpiry = $0 }),
                           displayedComponents: .date)
            }
        } header: {
            Text("\(guest.name)'s Passes")
        }
    }

    // MARK: - Subviews

    /// "Pass cost trend" and "Your best pass year" — shown only once there's renewal history to
    /// compare (same gate as the Lifetime section above, which this sits right after).
    @ViewBuilder
    private func passHistorySection(_ resort: ParkGroup, label: String, currentTierRaw: String, currentCost: Double) -> some View {
        if let trend = costTrend(resort, currentCost: currentCost) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Label("Pass cost trend", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(trend.firstCost, format: .currency(code: "USD")) → \(trend.currentCost, format: .currency(code: "USD"))")
                        .font(.caption.weight(.semibold))
                }
                if let pct = trend.percentChange {
                    Text("Over \(trend.renewalCount) renewal\(trend.renewalCount == 1 ? "" : "s") — \(pct >= 0 ? "+" : "")\(Int(pct.rounded()))%")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
        if let best = bestPassYear(resort, currentTierRaw: currentTierRaw, currentCost: currentCost) {
            HStack {
                Label("Best \(label) pass year", systemImage: "trophy.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(best.netSavings, format: .currency(code: "USD")).font(.caption.weight(.semibold)).foregroundStyle(.green)
                    Text(best.startDate, format: .dateTime.month(.abbreviated).year()).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        if let trend = costPerVisitTrend(resort, currentTierRaw: currentTierRaw, currentCost: currentCost) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Cost per visit, year over year", systemImage: "chart.xyaxis.line")
                    .font(.caption).foregroundStyle(.secondary)
                Text(PassPeriodStats.costPerVisitTrendText(trend))
                    .font(.caption.weight(.semibold))
            }
            .padding(.vertical, 2)
        }
    }

    /// Whether the next tier up would be worth it, purely on discount-rate math from this pass
    /// year's spend so far. Always shown (not gated on renewal history) when a next tier exists.
    @ViewBuilder
    private func upgradeSection(_ resort: ParkGroup, currentTierRaw: String, currentCost: Double) -> some View {
        if let result = upgradeComparison(resort, currentTierRaw: currentTierRaw, currentCost: currentCost) {
            let nextTierName = result.nextTierName
            let comparison = result.comparison
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Upgrading to \(nextTierName) would cost \(comparison.costDifference, format: .currency(code: "USD")) more\(comparison.extraDiscountSavings > 0 ? ", offset by \(comparison.extraDiscountSavings, format: .currency(code: "USD")) in extra discounts so far" : "")")
                        .font(.subheadline)
                    Text(comparison.netDifference <= 0
                        ? "Already worth it on discounts alone this pass year."
                        : "Net \(abs(comparison.netDifference), format: .currency(code: "USD")) more out of pocket so far — the other reason to upgrade is blockout-date access, which this doesn't account for.")
                        .font(.caption)
                        .foregroundStyle(comparison.netDifference <= 0 ? .green : .secondary)
                }
                .padding(.vertical, 2)
            } header: {
                Text("Should I Upgrade?")
            }
        }
    }

    private func passCostRow(label: String, cost: Double, placeholder: String, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).foregroundStyle(.primary)
            Spacer()
            CurrencyField(value: cost, placeholder: placeholder, onChange: onChange)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(cost > 0 ? .primary : .secondary)
                .id("\(holderKey)-\(label)")   // fresh text when switching whose pass is shown
        }
    }

    @ViewBuilder
    private func savingsSummaryCard(
        resort: String,
        passCost: Double,
        net: Double,
        merchRate: Double,
        foodRate: Double,
        numbers: PassScopeNumbers
    ) -> some View {
        let visitSavings = numbers.visitSavings
        let parkingSavings = numbers.parkingSavings
        let parkingCount = numbers.parkingCount
        let discountSavings = numbers.discountSavings
        let totalSavings = numbers.totalSavings
        let visitCount = numbers.visitCount
        let merchSpend = numbers.merchSpend
        let foodSpend = numbers.foodSpend
        // Big net number
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(net >= 0 ? "+" : "")
                .font(.title2.weight(.bold))
                .foregroundStyle(net >= 0 ? .green : .red)
            Text(abs(net), format: .currency(code: "USD"))
                .font(.title2.weight(.bold))
                .foregroundStyle(net >= 0 ? .green : .red)
            Spacer()
            Text(net >= 0 ? "pass paid off" : "not yet paid off")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        // Progress bar if cost is set
        if passCost > 0 {
            let progress = min(totalSavings / passCost, 1.0)
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(.systemFill))
                            .frame(height: 8)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(net >= 0 ? Color.green : Color.orange)
                            .frame(width: geo.size.width * progress, height: 8)
                    }
                }
                .frame(height: 8)
                Text("\(Int(progress * 100))% of \(passCost, format: .currency(code: "USD")) pass cost recovered")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }

        if let perVisit = PassSavingsCalculator.costPerVisit(passCost: passCost, visits: visitCount) {
            HStack {
                Label("Cost per visit", systemImage: "divide.circle.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(perVisit, format: .currency(code: "USD"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }

        if let visitsLeft = PassSavingsCalculator.visitsToBreakEven(passCost: passCost, totalSavings: totalSavings, visits: visitCount) {
            HStack {
                Label("To break even", systemImage: "flag.checkered")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("~\(visitsLeft) more visit\(visitsLeft == 1 ? "" : "s")")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }

        Divider()

        // Ticket savings row
        HStack {
            Label("Gate tickets (\(visitCount) visit\(visitCount == 1 ? "" : "s"))", systemImage: "ticket.fill")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Text(visitSavings, format: .currency(code: "USD"))
                .font(.subheadline.weight(.medium)).foregroundStyle(.green)
        }

        // Parking savings row
        if parkingSavings > 0 {
            HStack {
                Label("Parking (\(parkingCount) visit\(parkingCount == 1 ? "" : "s"))", systemImage: "car.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(parkingSavings, format: .currency(code: "USD"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.green)
            }
        }

        // Discount rows (only if there's something to show)
        if merchRate > 0 && merchSpend > 0 {
            HStack {
                Label("Merch discount (\(Int(merchRate * 100))%)", systemImage: "bag.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(merchSpend * merchRate, format: .currency(code: "USD"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.green)
            }
        }
        if foodRate > 0 && foodSpend > 0 {
            HStack {
                Label("Dining discount (\(Int(foodRate * 100))%)", systemImage: "fork.knife")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(foodSpend * foodRate, format: .currency(code: "USD"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.green)
            }
        }
        if discountSavings == 0 && (merchRate > 0 || foodRate > 0) {
            Text("Log food & merch in Spending to see discount savings here.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: - Placeholder pricing

    private static func pricePlaceholder(_ price: Double?) -> String {
        guard let price else { return "" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return "e.g. $\(formatter.string(from: price as NSNumber) ?? "\(Int(price))")"
    }

    private var disneyPassPricePlaceholder: String {
        Self.pricePlaceholder(PassDiscountRates.referencePrice(dTier))
    }

    private var universalPassPricePlaceholder: String {
        Self.pricePlaceholder(PassDiscountRates.referencePrice(uTier, epic: uEpic,
                                                               volcanoBay: uVB))
    }

    private var universalTierOptions: [String] {
        UniversalPassTier.pickerOptions(current: uTier).map(\.rawValue)
    }
}

// MARK: - Inline currency text field

private struct CurrencyField: View {
    let value: Double
    let placeholder: String
    let onChange: (Double) -> Void

    @State private var text: String

    init(value: Double, placeholder: String, onChange: @escaping (Double) -> Void) {
        self.value = value
        self.placeholder = placeholder
        self.onChange = onChange
        _text = State(initialValue: value > 0 ? String(format: "%.0f", value) : "")
    }

    var body: some View {
        HStack(spacing: 2) {
            Text("$").foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .keyboardType(.numberPad)
                .onChange(of: text) { _, new in
                    if let v = Double(new) { onChange(v) }
                    else if new.isEmpty { onChange(0) }
                }
        }
    }
}

// MARK: - Add Visit Saving Sheet

struct AddVisitSavingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Query(sort: \Guest.name) private var guests: [Guest]
    /// Whose passes got the ticket value (defaults to everyone with a pass at this resort)
    @State private var selectedHolders: Set<String> = []
    /// Whose pass covered parking — one car, so one person (defaults to you)
    @State private var parkingHolder = PassHolders.me

    /// You, then guests with a pass at the chosen resort
    private var eligibleHolders: [(key: String, name: String)] {
        let guestHolders = guests.filter { g in
            !g.name.trimmingCharacters(in: .whitespaces).isEmpty && g.hasPassTier(at: selectedResort)
        }
        return [(PassHolders.me, appState.raterOneLabel)] + guestHolders.map { (PassHolders.guestKey($0.name), $0.name) }
    }

    enum ParkingChoice: String, CaseIterable {
        case none = "None"
        case standard = "Standard"
        case valet = "Valet"
        case preferred = "Preferred"
        case vip = "VIP"

        /// Universal and Disney have valet; SeaWorld has three self-park levels
        static func options(for resort: ParkGroup) -> [ParkingChoice] {
            resort == .seaworld ? [.none, .standard, .preferred, .vip] : [.none, .standard, .valet]
        }
        /// Usual price before tax — an editable prefill
        func typicalPrice(at resort: ParkGroup) -> Double {
            switch (resort, self) {
            case (.disney, .standard):     return 30
            case (.disney, .valet):        return 75
            case (.universal, .standard):  return 35
            case (.universal, .valet):     return 85
            case (.seaworld, .standard):   return 37
            case (.seaworld, .preferred):  return 47
            case (.seaworld, .vip):        return 62
            default:                       return 0
            }
        }
    }

    @State private var date = Date()
    @State private var saveFailure: SaveFailure?
    @State private var gateValueText = ""
    @State private var note = ""
    @State private var selectedResort: ParkGroup = .disney
    @State private var disneyPark: DisneyPark = .magicKingdom
    @State private var universalPark: UniversalPark = .epicUniverse
    @State private var seaworldPark: SeaWorldPark = .seaworld
    @State private var parking: ParkingChoice = .none
    @State private var parkingValueText = ""

    // Opened with details already filled in, or to change a saved visit (`PocketDrafts.swift`)
    private let draft: PocketVisitDraft?
    private let editing: VisitSaving?
    /// The price was saved with the visit, or has to be typed. Cleared by picking another date, park or resort.
    @State private var keepsPrice = false
    @State private var showDuplicate = false

    init() { draft = nil; editing = nil }

    /// Prefilled for review: nothing is saved until Save
    init(draft: PocketVisitDraft) {
        self.draft = draft
        editing = nil
        _selectedResort = State(initialValue: draft.resort)
        _date = State(initialValue: draft.date ?? .now)
        pickPark(draft.park)
        if let type = draft.parkingType.flatMap(ParkingChoice.init(rawValue:)), ParkingChoice.options(for: draft.resort).contains(type) {
            _parking = State(initialValue: type)
            _parkingValueText = State(initialValue: String(format: "%.0f", type.typicalPrice(at: draft.resort)))
        }
    }

    init(editing saving: VisitSaving) {
        draft = nil
        editing = saving
        _selectedResort = State(initialValue: ParkGroup(rawValue: saving.resort) ?? .disney)
        _date = State(initialValue: saving.date)
        pickPark(saving.note)
        if saving.note != parkName { _note = State(initialValue: saving.note) }
        _keepsPrice = State(initialValue: true)
        _gateValueText = State(initialValue: saving.gateValue > 0 ? PocketMath.typed(saving.gateValue) : "")
        _parking = State(initialValue: ParkingChoice(rawValue: saving.parkingType) ?? (saving.parkingValue > 0 ? .standard : .none))
        _parkingValueText = State(initialValue: saving.parkingValue > 0 ? PocketMath.typed(saving.parkingValue) : "")
        _selectedHolders = State(initialValue: Set(saving.holders))
        _parkingHolder = State(initialValue: PassHolders.key(saving.parkingHolder))
    }

    /// Selects the park in the form's own list. Anything else (a water park, a typed note) stays as
    /// the note, with the price left to type.
    private mutating func pickPark(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        switch PocketGatePark.match(name, resort: _selectedResort.wrappedValue) {
        case .disney(let park):    _disneyPark = State(initialValue: park)
        case .universal(let park): _universalPark = State(initialValue: park)
        case .seaworld(let park):  _seaworldPark = State(initialValue: park)
        case nil:
            _note = State(initialValue: name)
            _keepsPrice = State(initialValue: true)
        }
    }

    /// Today's real gate prices for the chosen date (Parky via the alerts server)
    @State private var parkyPrices: TicketPrices?

    private var parkyPrice: Double? {
        guard let p = parkyPrices else { return nil }
        switch selectedResort {
        case .disney: return p.price(for: disneyPark)
        case .universal: return p.price(for: universalPark)
        case .seaworld: return nil   // Parky doesn't cover SeaWorld
        }
    }

    private func loadParkyPrices() async {
        guard selectedResort == .disney || selectedResort == .universal else { parkyPrices = nil; return }
        let prices = await ParkyClient.shared.tickets(resort: selectedResort == .disney ? "wdw" : "uor",
                                                      date: EpicDay.key(date))
        parkyPrices = prices
        if parkyPrice != nil { applyPrice() }
    }

    private var parkingValue: Double { parking == .none ? 0 : (PocketMath.value(parkingValueText) ?? 0) }

    private var lookupPrice: Double? {
        switch selectedResort {
        case .disney:
            return TicketPriceService.disneyPrice(for: date, park: disneyPark)
        case .seaworld:
            return TicketPriceService.seaworldGatePrice(park: seaworldPark)
        case .universal:
            if let p = TicketPriceService.universalPrice(for: date, park: universalPark) {
                return p  // exact from table
            }
            // Volcano Bay has no data after Oct 25 2026 — return nil so user enters manually
            if universalPark == .volcanoBay { return nil }
            return TicketPriceService.universalEstimate(for: date)
        }
    }

    private var priceFooter: String {
        if keepsPrice { return editing == nil ? "No price on file for this park. Enter one person's ticket." : "The ticket value saved with this visit." }
        if parkyPrice != nil { return "Disney's / Universal's current gate price for this date. Edit if needed." }
        switch selectedResort {
        case .seaworld:
            return "SeaWorld's front-gate price. Online tickets are usually much cheaper (often $50–$70), so enter what you'd really have paid."
        case .disney:
            if lookupPrice != nil {
                return "Official gate price. Edit if needed."
            } else {
                return "No price on file for this date. Enter manually or verify on the official site."
            }
        case .universal:
            if TicketPriceService.universalPrice(for: date, park: universalPark) != nil {
                return "Official gate price. Edit if needed."
            } else if universalPark == .volcanoBay {
                return "No Volcano Bay price on file for this date. Enter manually."
            } else {
                return "Estimated — price table only covers through end of 2026. Verify on the official site."
            }
        }
    }

    private var gateValue: Double { PocketMath.value(gateValueText) ?? 0 }
    /// Something was typed that isn't an amount: saving would quietly count it as zero
    private var hasUnclearAmount: Bool {
        (!gateValueText.isEmpty && PocketMath.value(gateValueText) == nil)
            || (parking != .none && !parkingValueText.isEmpty && PocketMath.value(parkingValueText) == nil)
    }

    private var officialURL: URL {
        switch selectedResort {
        case .disney:    return TicketPriceService.disneyTicketURL
        case .universal: return TicketPriceService.universalTicketURL
        case .seaworld:  return TicketPriceService.seaworldTicketURL
        }
    }

    private var parkName: String {
        switch selectedResort {
        case .disney:    return disneyPark.rawValue
        case .universal: return universalPark.rawValue
        case .seaworld:  return seaworldPark.rawValue
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Resort", selection: $selectedResort) {
                        ForEach(ParkGroup.allCases) { group in
                            Text(group.shortName).tag(group)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: selectedResort) { _, _ in
                        keepsPrice = false
                        applyPrice()
                        if !ParkingChoice.options(for: selectedResort).contains(parking) { parking = .none }
                        applyParkingPrice()
                        selectedHolders = Set(eligibleHolders.map(\.key))
                    }
                } header: {
                    Text("Resort")
                } footer: {
                    if let hint = draft?.hint { Text(hint) }
                }

                if eligibleHolders.count > 1 {
                    Section("Whose Passes") {
                        ForEach(eligibleHolders, id: \.key) { h in
                            Toggle(h.name, isOn: Binding(
                                get: { selectedHolders.contains(h.key) },
                                set: { if $0 { selectedHolders.insert(h.key) } else { selectedHolders.remove(h.key) } }
                            ))
                        }
                    }
                }

                Section("Visit Date") {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .environment(\.timeZone, PocketMath.calendar.timeZone)
                        .onChange(of: date) { _, _ in keepsPrice = false; applyPrice() }
                }

                if selectedResort == .disney {
                    Section("Park") {
                        Picker("Park", selection: $disneyPark) {
                            ForEach(DisneyPark.allCases) { park in
                                Text(park.rawValue).tag(park)
                            }
                        }
                        .onChange(of: disneyPark) { _, _ in keepsPrice = false; applyPrice() }
                    }
                } else if selectedResort == .seaworld {
                    Section("Park") {
                        Picker("Park", selection: $seaworldPark) {
                            ForEach(SeaWorldPark.allCases) { park in
                                Text(park.rawValue).tag(park)
                            }
                        }
                        .onChange(of: seaworldPark) { _, _ in keepsPrice = false; applyPrice() }
                    }
                } else {
                    Section("Park") {
                        Picker("Park", selection: $universalPark) {
                            ForEach(UniversalPark.allCases) { park in
                                Text(park.rawValue).tag(park)
                            }
                        }
                        .onChange(of: universalPark) { _, _ in keepsPrice = false; applyPrice() }
                    }
                }

                Section {
                    HStack {
                        Text("$")
                        TextField("0", text: $gateValueText)
                            .keyboardType(.decimalPad)
                    }
                    Link(destination: officialURL) {
                        HStack {
                            Image(systemName: "safari")
                            Text("Verify on official site")
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                        .font(.caption)
                        .foregroundStyle(.blue)
                    }
                } header: {
                    Text("Gate Ticket Value")
                } footer: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(priceFooter).font(.caption)
                        if parkyPrice != nil && !keepsPrice {
                            Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption2)
                        }
                    }
                }
                .task(id: "\(selectedResort.rawValue)-\(EpicDay.key(date))") { await loadParkyPrices() }

                Section {
                    Picker("Parking", selection: $parking) {
                        ForEach(ParkingChoice.options(for: selectedResort), id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: parking) { _, _ in applyParkingPrice() }
                    if parking != .none {
                        HStack {
                            Text("$")
                            TextField("0", text: $parkingValueText)
                                .keyboardType(.decimalPad)
                        }
                        if eligibleHolders.count > 1 {
                            Picker("Whose Pass Parked", selection: $parkingHolder) {
                                ForEach(eligibleHolders, id: \.key) { Text($0.name).tag($0.key) }
                            }
                        }
                    }
                } header: {
                    Text("Parking Covered by Pass")
                } footer: {
                    Text(parking == .none
                        ? "If your pass covered parking this visit, pick the type you'd have paid for."
                        : "Typical rate prefilled — edit to match the posted price that day.")
                        .font(.caption)
                }

                Section("Note (optional)") {
                    TextField("e.g. Magic Kingdom day", text: $note)
                }
            }
            .navigationTitle(editing == nil ? "Log Visit Savings" : "Edit Visit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled((gateValue <= 0 && parkingValue <= 0) || selectedHolders.isEmpty || hasUnclearAmount)
                }
            }
            .saveFailureAlert($saveFailure)
            .alert("Already saved?", isPresented: $showDuplicate) {
                Button("Save Anyway") { save(allowDuplicate: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This day already has a visit for the same pass, and its ticket would count twice. For a second park, edit that visit and pick a two-park ticket.")
            }
            .onAppear {
                guard editing == nil else { return }
                if draft == nil { selectedResort = appState.selectedResort }
                applyPrice()
                let everyone = Set(eligibleHolders.map(\.key))
                let asked = Set(draft?.holders ?? []).intersection(everyone)
                selectedHolders = asked.isEmpty ? everyone : asked
            }
        }
    }

    private func save(allowDuplicate: Bool = false) {
        // Someone who has left the party keeps the credit they were given
        let past = (editing?.holders ?? []).filter { key in selectedHolders.contains(key) && !eligibleHolders.contains { $0.key == key } }
        let holders = eligibleHolders.map(\.key).filter { selectedHolders.contains($0) } + past
        let place = note.isEmpty ? parkName : note
        let parkingType = parking == .none ? "" : parking.rawValue
        if !allowDuplicate, PocketSaving.duplicateVisit(resort: selectedResort.rawValue, date: date, holders: holders,
                                                        excluding: editing, in: modelContext) {
            showDuplicate = true
            return
        }
        do {
            if let editing {
                let old = (editing.date, editing.resort, editing.gateValue, editing.note)
                let oldCredit = (editing.parkingValue, editing.parkingType, editing.holderKeys, editing.parkingHolder)
                try PocketSaving.update(editing, in: modelContext, message: "Visit updated") {
                    (editing.date, editing.resort, editing.gateValue, editing.note) = (date, selectedResort.rawValue, gateValue, place)
                    (editing.parkingValue, editing.parkingType) = (parkingValue, parkingType)
                    (editing.holderKeys, editing.parkingHolder) = (PassHolders.encode(holders), PassHolders.store(parkingHolder))
                } restore: {
                    (editing.date, editing.resort, editing.gateValue, editing.note) = old
                    (editing.parkingValue, editing.parkingType, editing.holderKeys, editing.parkingHolder) = oldCredit
                }
            } else {
                let saving = VisitSaving(
                    date: date,
                    resort: selectedResort.rawValue,
                    gateValue: gateValue,
                    note: place,
                    parkingValue: parkingValue,
                    parkingType: parkingType,
                    holderKeys: holders,
                    parkingHolder: parkingHolder
                )
                try PocketSaving.insert([saving], in: modelContext,
                                        message: "Visit saved, worth about \(pocketMoney(saving.totalValue, whole: true))")
            }
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your visit", error) { save(allowDuplicate: true) }
        }
    }

    private func applyPrice() {
        if keepsPrice { return }
        if let p = parkyPrice ?? lookupPrice {
            gateValueText = String(format: "%.0f", p)
        } else {
            gateValueText = ""
        }
    }

    private func applyParkingPrice() {
        parkingValueText = parking == .none ? "" : String(format: "%.0f", parking.typicalPrice(at: selectedResort))
    }
}
