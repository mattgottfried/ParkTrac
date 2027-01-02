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
    // Disney (the dining and merchandise rates: see PlaceDiscounts). Parking and PhotoPass: Disney's
    // passholder page, Jan 1, 2027. Early Theme Park Entry isn't here: it's for hotel guests, not passes.
    APOffer(id: "disney_photopass",   resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "PhotoPass downloads for $109", detail: "A paid add-on for any pass: unlimited downloads for a year, $109 plus tax. No pass includes it.", validMonths: []),
    APOffer(id: "disney_parking",     resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "Free standard parking", detail: "At the theme parks, with every pass. Show it and a photo ID at the parking entrance. Preferred costs the difference.", validMonths: []),
    APOffer(id: "disney_dining_15",   resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "10% dining discount", detail: "At most table-service restaurants and some counters, the same for every pass. Show your pass before ordering. No alcohol.", validMonths: []),
    APOffer(id: "disney_merch_15",    resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "Up to 20% off merchandise", detail: "20% at Disney's own shops, the same for every pass. Other companies' shops give less or nothing.", validMonths: []),
    APOffer(id: "disney_springs_10",  resort: "Walt Disney World",   tier: "Pixie Dust Pass", title: "10% Disney Springs dining", detail: "At many restaurants and counters. A few only at lunch or on weekdays.", validMonths: []),
    // Universal
    // Tier strings are the persisted rawValues (Preferred = Gold, Premier = Platinum since Dec 2026).
    APOffer(id: "universal_parking",  resort: "Universal Orlando",   tier: "Preferred Pass", title: "Free self-parking", detail: "Show your pass at the parking garage. Gold pays the difference for Prime and gets 50% off valet, except on some event nights.", validMonths: []),
    APOffer(id: "universal_express4", resort: "Universal Orlando",   tier: "Premier Pass", title: "Universal Express after 4 p.m.", detail: "Platinum: once per participating ride at Universal Studios Florida and Islands of Adventure, and Epic Universe if it's on your pass.", validMonths: []),
    APOffer(id: "universal_prime",    resort: "Universal Orlando",   tier: "Premier Pass", title: "Free Prime parking or valet", detail: "Platinum, when there's space. Not at the hotels. Free valet isn't valid on Mardi Gras concert nights, July 4 or Halloween Horror Nights.", validMonths: []),
    APOffer(id: "universal_epa",      resort: "Universal Orlando",   tier: "Preferred Pass", title: "Early Park Admission", detail: "Gold and Platinum: up to an hour early for select attractions. Gold on select dates. Epic Universe needs a reservation.", validMonths: []),
    APOffer(id: "universal_dining_15",resort: "Universal Orlando",   tier: "Seasonal Pass", title: "Dining discount", detail: "Parks and CityWalk: Platinum 15%, Gold 10%. Listed hotel restaurants: 10% for every pass. No alcohol.", validMonths: []),
    APOffer(id: "universal_merch_10", resort: "Universal Orlando",   tier: "Preferred Pass", title: "Merchandise discount", detail: "At Universal-owned shops: Platinum 15%, Gold 10%. Silver and Bronze get none.", validMonths: []),
    APOffer(id: "universal_ap_days",  resort: "Universal Orlando",   tier: "Power Pass",      title: "AP Appreciation Weekends",         detail: "Special discount weekends throughout the year.",                                     validMonths: [9, 10, 11]),
    APOffer(id: "universal_hhn",      resort: "Universal Orlando",   tier: "Premier Pass",    title: "One Halloween Horror Nights ticket", detail: "Platinum: one free night, reserved ahead online. Limited, first come, first served.", validMonths: [9, 10]),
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
