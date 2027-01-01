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
/// `PassDetailView`'s own tier and by `PassUpgradeAdvisor`'s "what if I upgraded" comparison.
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

// MARK: - Screens

/// Pass savings live in the Savings tab now (`PassWalletView`, `PassDetailView`). Kept so links
/// from older screens still work.
struct PassSavingsView: View {
    var body: some View { PassWalletView() }
}

/// The visit form on its own, for screens that present it directly. New code: `LogCenter.open(.visit)`.
struct AddVisitSavingSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VisitLogView(onDone: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
