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
    var isFrequent: Bool = true

    init(
        name: String,
        hasDisneyPass: Bool = false,
        hasUniversalPass: Bool = false,
        disneyPassTier: String = "",
        universalPassTier: String = "",
        isFrequent: Bool = true
    ) {
        self.name = name
        self.hasDisneyPass = hasDisneyPass
        self.hasUniversalPass = hasUniversalPass
        self.disneyPassTier = disneyPassTier
        self.universalPassTier = universalPassTier
        self.isFrequent = isFrequent
    }
}
