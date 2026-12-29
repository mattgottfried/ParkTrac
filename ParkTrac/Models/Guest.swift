import SwiftData
import Foundation

@Model
final class Guest {
    var name: String = ""
    var hasDisneyPass: Bool = false
    var hasUniversalPass: Bool = false
    var disneyPassTier: String = ""
    var universalPassTier: String = ""
    /// Universal pass includes Epic Universe (Dec 2026 passes) — drives Epic reservations/blockouts
    var hasEpicUniverse: Bool = false
    // Their own pass details for Pass Savings (the Settings pass lives in AppState)
    var disneyPassCost: Double = 0
    var disneyPassExpiry: Date? = nil
    var universalPassCost: Double = 0
    var universalPassExpiry: Date? = nil
    var universalPassVolcanoBay: Bool = false
    var hasSeaWorldPass: Bool = false
    var seaworldPassTier: String = ""
    var seaworldPassCost: Double = 0
    var seaworldPassExpiry: Date? = nil
    var isFrequent: Bool = true

    var hasAnyPass: Bool { hasDisneyPass || hasUniversalPass || hasSeaWorldPass }

    func hasPass(at resort: ParkGroup) -> Bool {
        switch resort {
        case .disney:    return hasDisneyPass
        case .universal: return hasUniversalPass
        case .seaworld:  return hasSeaWorldPass
        }
    }

    /// A pass whose tier is filled in — what a logged visit can be credited to
    func hasPassTier(at resort: ParkGroup) -> Bool {
        let tier: String
        switch resort {
        case .disney:    tier = disneyPassTier
        case .universal: tier = universalPassTier
        case .seaworld:  tier = seaworldPassTier
        }
        return hasPass(at: resort) && !tier.isEmpty && tier != "None"
    }

    init(
        name: String,
        hasDisneyPass: Bool = false,
        hasUniversalPass: Bool = false,
        hasSeaWorldPass: Bool = false,
        disneyPassTier: String = "",
        universalPassTier: String = "",
        isFrequent: Bool = true
    ) {
        self.name = name
        self.hasDisneyPass = hasDisneyPass
        self.hasUniversalPass = hasUniversalPass
        self.hasSeaWorldPass = hasSeaWorldPass
        self.disneyPassTier = disneyPassTier
        self.universalPassTier = universalPassTier
        self.isFrequent = isFrequent
    }
}
