import Foundation

// MARK: - AP Offer Model

struct APOffer: Identifiable {
    let id: String
    let resort: String          // ParkGroup raw value
    let tier: String            // minimum tier required
    let title: String
    let detail: String
    let validMonths: [Int]      // 1–12, empty = year-round
}

// MARK: - All Offers

let allAPOffers: [APOffer] = [
    // Disney (the dining and merchandise rates: see PlaceDiscounts)
    APOffer(id: "disney_photopass",   resort: "Walt Disney World",   tier: "Incredi-Pass",    title: "PhotoPass Memory Maker included",  detail: "Download unlimited photos and videos.",                                              validMonths: []),
    APOffer(id: "disney_parking",     resort: "Walt Disney World",   tier: "Sorcerer Pass",   title: "Free standard parking",            detail: "Show your AP at the toll plaza.",                                                    validMonths: []),
    APOffer(id: "disney_dining_15",   resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "10% dining discount", detail: "At most table-service restaurants and some counters, the same for every pass. Show your pass before ordering. No alcohol.", validMonths: []),
    APOffer(id: "disney_merch_15",    resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "Up to 20% off merchandise", detail: "20% at Disney's own shops, the same for every pass. Other companies' shops give less or nothing.", validMonths: []),
    APOffer(id: "disney_early_entry", resort: "Walt Disney World",   tier: "Pirate Pass",     title: "Early Theme Park Entry",           detail: "Enter any park 30 min before official open.",                                        validMonths: []),
    APOffer(id: "disney_springs_10",  resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "10% Disney Springs dining", detail: "At many restaurants and counters. A few only at lunch or on weekdays.", validMonths: []),
    // Universal
    // Tier strings are the persisted rawValues (Preferred = Gold, Premier = Platinum since Dec 2026).
    APOffer(id: "universal_parking",  resort: "Universal Orlando",   tier: "Preferred Pass",  title: "Free self-parking",                detail: "Show your pass at the parking garage. Gold also gets 50% off Prime and valet.",     validMonths: []),
    APOffer(id: "universal_express4", resort: "Universal Orlando",   tier: "Premier Pass",    title: "Universal Express after 4 p.m.",   detail: "Platinum: Express access after 4 p.m. at the parks on your pass, except Volcano Bay.", validMonths: []),
    APOffer(id: "universal_prime",    resort: "Universal Orlando",   tier: "Premier Pass",    title: "Free Prime parking or valet",      detail: "Platinum Pass Members, subject to availability. Not valid at resort hotels.",       validMonths: []),
    APOffer(id: "universal_epa",      resort: "Universal Orlando",   tier: "Preferred Pass",  title: "Early Park Admission",             detail: "Enter select parks 1 hour before official open (Gold and Platinum).",                                    validMonths: []),
    APOffer(id: "universal_dining_15",resort: "Universal Orlando",   tier: "Seasonal Pass", title: "Dining discount", detail: "Parks and CityWalk: Platinum 15%, Gold 10%. CityWalk: Bronze 10%. Listed hotel restaurants: 10% for every pass.", validMonths: []),
    APOffer(id: "universal_merch_10", resort: "Universal Orlando",   tier: "Seasonal Pass", title: "Merchandise discount", detail: "At Universal-owned shops: Platinum 15%, Gold 10%. Bronze gets 10% at CityWalk only, Silver none.", validMonths: []),
    APOffer(id: "universal_ap_days",  resort: "Universal Orlando",   tier: "Power Pass",      title: "AP Appreciation Weekends",         detail: "Special discount weekends throughout the year.",                                     validMonths: [9, 10, 11]),
    APOffer(id: "universal_hhn",      resort: "Universal Orlando",   tier: "Premier Pass",    title: "Halloween Horror Nights discount", detail: "Discounted HHN event tickets.",                                                      validMonths: [9, 10]),
    // SeaWorld (seaworld.com/orlando/annual-pass/benefits, Dec 2026)
    APOffer(id: "seaworld_merch",     resort: "SeaWorld Orlando",    tier: "Bronze Pass",     title: "Merchandise discount",             detail: "Bronze 5%, Silver 10%, Gold 20%, Platinum 30%. Exclusions apply.",                  validMonths: []),
    APOffer(id: "seaworld_dining",    resort: "SeaWorld Orlando",    tier: "Silver Pass",     title: "Dining discount",                  detail: "Silver 5%, Gold 10%, Platinum 15%. Show your pass before ordering.",                validMonths: []),
    APOffer(id: "seaworld_parking",   resort: "SeaWorld Orlando",    tier: "Silver Pass",     title: "Free general parking",             detail: "Show your pass at the toll plaza.",                                                  validMonths: []),
    APOffer(id: "seaworld_guests",    resort: "SeaWorld Orlando",    tier: "Silver Pass",     title: "Guest tickets",                    detail: "Free tickets for friends — how many depends on your tier. See your pass account.",    validMonths: []),
    APOffer(id: "seaworld_preferred", resort: "SeaWorld Orlando",    tier: "Gold Pass",       title: "Free preferred parking",           detail: "Gold and Platinum, when it's available.",                                            validMonths: []),
    APOffer(id: "seaworld_quickqueue",resort: "SeaWorld Orlando",    tier: "Gold Pass",       title: "Free Quick Queue ride",            detail: "One single-ride Quick Queue each quarter.",                                          validMonths: []),
    APOffer(id: "seaworld_vip",       resort: "SeaWorld Orlando",    tier: "Platinum Pass",   title: "VIP parking once a year",          detail: "One complimentary VIP parking upgrade per pass year.",                               validMonths: []),
    APOffer(id: "seaworld_rewards",   resort: "SeaWorld Orlando",    tier: "Platinum Pass",   title: "Monthly rewards",                  detail: "A new reward each month — check your pass account.",                                  validMonths: []),
]

// MARK: - Tier Ordering Helpers

private let disneyTierOrder: [String] = [
    "None", "Pixie Dust Pass", "Pirate Pass", "Sorcerer Pass", "Incredi-Pass"
]

private let universalTierOrder: [String] = [
    "None", "Seasonal Pass", "Select Pass", "Power Pass", "Preferred Pass", "Premier Pass"
]

extension APOffer {
    /// True if the user's current tier meets or exceeds the minimum tier for this offer.
    func isUnlocked(disneyTier: DisneyPassTier, universalTier: UniversalPassTier,
                    seaworldTier: SeaWorldPassTier = .none) -> Bool {
        let order: [String], held: String
        switch ParkGroup(rawValue: resort) {
        case .disney:    (order, held) = (disneyTierOrder, disneyTier.rawValue)
        case .universal: (order, held) = (universalTierOrder, universalTier.rawValue)
        case .seaworld:  (order, held) = (SeaWorldPassTier.allCases.map(\.rawValue), seaworldTier.rawValue)
        case nil:        return false
        }
        guard let needed = order.firstIndex(of: tier) else { return false }
        return (order.firstIndex(of: held) ?? 0) >= needed
    }

    /// True if the offer is valid this month (or year-round).
    var isValidThisMonth: Bool {
        validMonths.isEmpty || validMonths.contains(Calendar.current.component(.month, from: .now))
    }
}
