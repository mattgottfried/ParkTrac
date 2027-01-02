import Foundation

// The benefits directory: what a pass gives you, and how sure the app is. Percentages come from
// `PassDiscountRates`, so the directory, the calculator and Pass Savings can't disagree.

struct PocketBenefit: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case dining, stores, parking, hotels, lounges, events, promotions

        var id: String { rawValue }

        var title: String {
            switch self {
            case .dining:     return "Dining"
            case .stores:     return "Stores"
            case .parking:    return "Parking"
            case .hotels:     return "Hotels"
            case .lounges:    return "Lounges"
            case .events:     return "Events"
            case .promotions: return "Perks & Offers"
            }
        }

        var symbol: String {
            switch self {
            case .dining:     return "fork.knife"
            case .stores:     return "bag.fill"
            case .parking:    return "car.fill"
            case .hotels:     return "bed.double.fill"
            case .lounges:    return "sofa.fill"
            case .events:     return "moon.stars.fill"
            case .promotions: return "gift.fill"
            }
        }
    }

    enum Check: Equatable {
        /// Read on the named page
        case confirmed(source: String, date: String)
        /// The park's own wording in search results; the page itself wasn't opened
        case excerpt(date: String)
        /// On the app's list with no source, or contradicted by one
        case unverified(String)
        /// Nothing on file. Shown so a gap isn't mistaken for "there isn't one".
        case nothingOnFile

        var label: String {
            switch self {
            case .confirmed(let source, let date): return "Checked \(date) on \(source)"
            case .excerpt(let date):               return "From the park's site in search results, \(date). Check the details there."
            case .unverified(let why):             return why
            case .nothingOnFile:                   return "Nothing on file"
            }
        }

        var short: String {
            switch self {
            case .confirmed:     return "Checked"
            case .excerpt:       return "Seen in search"
            case .unverified:    return "Not verified"
            case .nothingOnFile: return "Unknown"
            }
        }

        var symbol: String {
            switch self {
            case .confirmed:     return "checkmark.seal.fill"
            case .excerpt:       return "text.magnifyingglass"
            case .unverified:    return "exclamationmark.triangle.fill"
            case .nothingOnFile: return "questionmark.circle"
            }
        }
    }

    let id: String
    let resort: ParkGroup
    let kind: Kind
    let title: String
    let detail: String
    var exclusions: String? = nil
    /// Lowest tier that gets it, as saved (`DisneyPassTier.rawValue`, …)
    let minimumTier: String
    let check: Check
    /// Last day it's offered, "yyyy-MM-dd" in Orlando. nil = no end on file.
    var lastDay: String? = nil
    var link: URL? = nil

    func isCurrent(now: Date = .now) -> Bool { lastDay.map { EpicDay.key(now) <= $0 } ?? true }

    /// Whether a pass gets this. Uses the same tier order as Pass Offers.
    func isIncluded(in card: PocketPassCard) -> Bool {
        check != .nothingOnFile && card.unlocks(APOffer(id: id, resort: resort.rawValue, tier: minimumTier, title: title, detail: detail, validMonths: []))
    }

    /// The purchase category this discount applies to
    var purchaseCategory: String? {
        switch kind {
        case .dining: return "Food"
        case .stores: return "Merchandise"
        case .parking, .hotels, .lounges, .events, .promotions: return nil
        }
    }
}

enum PocketBenefits {
    static func officialPage(_ resort: ParkGroup) -> URL {
        switch resort {
        case .disney:    return URL(string: "https://disneyworld.disney.go.com/passholder-program/")!
        case .universal: return URL(string: "https://www.universalorlando.com/web/en/us/tickets-packages/annual-passes/uoap-types")!
        case .seaworld:  return URL(string: "https://seaworld.com/orlando/annual-pass/benefits/")!
        }
    }

    /// Read in full in a browser
    private static let disneyPage = PocketBenefit.Check.confirmed(source: "disneyworld.disney.go.com", date: "Jan 1, 2027")
    private static let universalPage = PocketBenefit.Check.confirmed(source: "universalorlando.com", date: "Jan 1, 2027")
    private static let searched = PocketBenefit.Check.excerpt(date: "Jan 1, 2027")
    private static let seaworldPage = PocketBenefit.Check.confirmed(source: "seaworld.com", date: "Dec 2026")

    static let all: [PocketBenefit] = disney + universal + seaworld

    static func current(now: Date = .now) -> [PocketBenefit] { all.filter { $0.isCurrent(now: now) } }

    /// "Platinum 15%, Gold 10%", best tier first, from the rates Pass Savings uses
    private static func rateText<Tier>(_ tiers: [Tier], name: (Tier) -> String, rate: (Tier) -> Double) -> String {
        tiers.filter { rate($0) > 0 }.sorted { rate($0) > rate($1) }
            .map { "\(name($0).replacingOccurrences(of: " Pass", with: "")) \(PocketMath.percent(rate($0)))%" }.joined(separator: ", ")
    }

    private static let disney: [PocketBenefit] = [
        PocketBenefit(id: "disney-dining", resort: .disney, kind: .dining,
                      title: "\(PocketMath.percent(PassDiscountRates.disneyFoodRate(.pixieDust)))% off select dining",
                      detail: "Food and nonalcoholic drinks at listed restaurants, every tier. Joffrey's gives 20%.",
                      exclusions: "Alcohol, tax, gratuity, special events and dining packages. Some places only at lunch.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/passholder-program/passholder-benefits-and-discounts/dining-discounts/")),
        PocketBenefit(id: "disney-stores", resort: .disney, kind: .stores,
                      title: "\(PocketMath.percent(PassDiscountRates.disneyMerchRate(.pixieDust)))% off select merchandise",
                      detail: "At shops Disney owns and runs, every tier.",
                      exclusions: "Many shops run by others give 10% or 15% instead, and some nothing.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/passholder-program/passholder-benefits-and-discounts/merchandise-discounts/")),
        PocketBenefit(id: "disney-springs", resort: .disney, kind: .dining, title: "Disney Springs dining",
                      detail: "10% at many restaurants and counters, every tier.",
                      exclusions: "Some only at lunch, on weekdays or on entrées.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/passholder-program/passholder-benefits-and-discounts/dining-discounts/")),
        PocketBenefit(id: "disney-parking", resort: .disney, kind: .parking, title: "Standard theme park parking included",
                      detail: "Show your pass and photo ID at the parking entrance. Preferred parking costs the difference.",
                      exclusions: "One standard vehicle a day, when there's space.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/guest-services/parking/")),
        PocketBenefit(id: "disney-hotels-spring-2027", resort: .disney, kind: .hotels, title: "Up to 35% off select rooms",
                      detail: "Select nights from January 3 to April 29, 2027. How much depends on the resort and dates.",
                      exclusions: "Can't be combined with other discounts.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: searched, lastDay: "2027-04-29",
                      link: URL(string: "https://disneyworld.disney.go.com/special-offers/passholder-spring-2027-room-offer/")),
        PocketBenefit(id: "disney-lounges", resort: .disney, kind: .lounges, title: "Passholder lounge",
                      detail: "None on file. Disney has opened short-run passholder spaces before, so check its perks page.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: .nothingOnFile,
                      link: URL(string: "https://disneyworld.disney.go.com/passholder-program/experiences-perks-offers/")),
        PocketBenefit(id: "disney-events", resort: .disney, kind: .events, title: "15% off select tours",
                      detail: "Keys to the Kingdom, Behind the Seeds, Caring for Giants, DiveQuest, Savor the Savanna, Starlight Safari, Up Close with Rhinos and Wild Africa Trek. For you and up to 3 guests.",
                      exclusions: "No discount is listed for party nights.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/en_CA/passholder-program/passholder-benefits-and-discounts/events-and-entertainment-discounts/")),
        PocketBenefit(id: "disney-shows", resort: .disney, kind: .events, title: "Shows and entertainment",
                      detail: "Up to 20% off Drawn to Life through December 19, 2027. 20% off walk-in bowling at Splitsville. 10% off Hoop-Dee-Doo's regular price. $2 off AMC Disney Springs 24, for you only.",
                      exclusions: "Blocked-out dates apply to Drawn to Life.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/en_CA/passholder-program/passholder-benefits-and-discounts/events-and-entertainment-discounts/")),
        PocketBenefit(id: "disney-recreation", resort: .disney, kind: .promotions, title: "15% off recreation",
                      detail: "Mini golf, bike and surrey rentals, fishing, golf greens fees, and pool cabanas at the hotel you're staying at.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: officialPage(.disney)),
        PocketBenefit(id: "disney-photopass", resort: .disney, kind: .promotions, title: "PhotoPass downloads, paid add-on",
                      detail: "$109 plus tax a year for unlimited downloads.",
                      exclusions: "An add-on for any pass. No pass includes it.",
                      minimumTier: DisneyPassTier.pixieDust.rawValue, check: disneyPage,
                      link: URL(string: "https://disneyworld.disney.go.com/passholder-program/")),
    ]

    private static let universalTiers: [UniversalPassTier] = [.premier, .preferred, .power, .seasonal]

    private static let universal: [PocketBenefit] = [
        PocketBenefit(id: "universal-dining", resort: .universal, kind: .dining, title: "Food discount",
                      detail: rateText(universalTiers, name: \.displayName, rate: PassDiscountRates.universalFoodRate)
                          + " in the parks and at CityWalk. 10% for every pass at listed hotel restaurants.",
                      exclusions: "Alcohol, tax and tip. At the hotels, not on holidays or for special events.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: universalPage,
                      link: officialPage(.universal)),
        PocketBenefit(id: "universal-stores", resort: .universal, kind: .stores, title: "Merchandise discount",
                      detail: rateText(universalTiers, name: \.displayName, rate: PassDiscountRates.universalMerchRate)
                          + " at Universal's own shops.",
                      minimumTier: UniversalPassTier.preferred.rawValue, check: universalPage, link: officialPage(.universal)),
        PocketBenefit(id: "universal-parking", resort: .universal, kind: .parking, title: "Parking at the garages",
                      detail: "Platinum: valet or Prime free, when there's space. Gold: self-parking free, 50% off valet, and you pay the difference for Prime. Silver: 50% off self-parking.",
                      exclusions: "Not at the hotels. Valet isn't covered on Mardi Gras concert nights, July 4, Halloween Horror Nights or New Year's Eve. Bronze has no parking discount.",
                      minimumTier: UniversalPassTier.power.rawValue, check: universalPage, link: officialPage(.universal)),
        PocketBenefit(id: "universal-hotels", resort: .universal, kind: .hotels, title: "Up to 30% off participating hotels",
                      detail: "Depends on the hotel, dates and rooms left.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: searched,
                      link: URL(string: "https://www.universalorlando.com/web/en/gb/tickets-packages/annual-passes/hotel-guide")),
        PocketBenefit(id: "universal-lounge", resort: .universal, kind: .lounges, title: "Pass Member Lounge",
                      detail: "In Toon Lagoon at Islands of Adventure, for every pass.",
                      exclusions: "Hours can change.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: universalPage, link: officialPage(.universal)),
        PocketBenefit(id: "universal-hhn", resort: .universal, kind: .events, title: "One Halloween Horror Nights admission",
                      detail: "Platinum, reserved online. A limited number each night, first come, first served.",
                      minimumTier: UniversalPassTier.premier.rawValue, check: universalPage, link: URL(string: "https://www.universalorlando.com/web/en/us/tickets-packages/annual-passes/hhn-offers")),
        PocketBenefit(id: "universal-events", resort: .universal, kind: .events, title: "Event ticket discounts",
                      detail: "Every pass, on select separately ticketed events. Which ones, and how much, changes.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: universalPage, link: URL(string: "https://www.universalorlando.com/web/en/gb/tickets-packages/annual-passes/event-perks")),
        PocketBenefit(id: "universal-early", resort: .universal, kind: .promotions, title: "Early Park Admission",
                      detail: "Platinum and Gold, up to an hour before opening, for select attractions. Gold on select dates.",
                      exclusions: "Epic Universe needs a reservation.",
                      minimumTier: UniversalPassTier.preferred.rawValue, check: universalPage, link: officialPage(.universal)),
        PocketBenefit(id: "universal-epic-tickets", resort: .universal, kind: .promotions, title: "15% off Epic Universe 1-Day add-on tickets",
                      detail: "For Pass Members without Epic Universe on their pass.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: searched, link: officialPage(.universal)),
        PocketBenefit(id: "universal-vip", resort: .universal, kind: .promotions, title: "10% off VIP Experiences",
                      detail: "Every pass.", exclusions: "Not at Volcano Bay.",
                      minimumTier: UniversalPassTier.seasonal.rawValue, check: universalPage, link: officialPage(.universal)),
        PocketBenefit(id: "universal-express", resort: .universal, kind: .promotions, title: "Universal Express after 4 p.m.",
                      detail: "Platinum: once per participating ride at Universal Studios Florida and Islands of Adventure, and Epic Universe if it's on your pass.",
                      minimumTier: UniversalPassTier.premier.rawValue, check: universalPage, link: officialPage(.universal)),
    ]

    private static let seaworldTiers: [SeaWorldPassTier] = [.platinum, .gold, .silver, .bronze]

    private static let seaworld: [PocketBenefit] = [
        PocketBenefit(id: "seaworld-dining", resort: .seaworld, kind: .dining, title: "Food discount",
                      detail: rateText(seaworldTiers, name: \.rawValue, rate: PassDiscountRates.seaworldFoodRate) + ". Show your pass before you order.",
                      exclusions: "All Season Dining and souvenir bottle plans.",
                      minimumTier: SeaWorldPassTier.silver.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-stores", resort: .seaworld, kind: .stores, title: "Merchandise discount",
                      detail: rateText(seaworldTiers, name: \.rawValue, rate: PassDiscountRates.seaworldMerchRate) + ".",
                      exclusions: "Some items are left out. Outside brands set their own prices.",
                      minimumTier: SeaWorldPassTier.bronze.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-parking", resort: .seaworld, kind: .parking, title: "Parking included",
                      detail: "Silver: general. Gold and Platinum: preferred, when there's space. Platinum: one VIP upgrade a year.",
                      minimumTier: SeaWorldPassTier.silver.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-hotels", resort: .seaworld, kind: .hotels, title: "Pass Member rates at partner hotels",
                      detail: "Log in to the Pass Member site for the rates, and show your pass at check-in.",
                      minimumTier: SeaWorldPassTier.bronze.rawValue, check: searched, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-lounge", resort: .seaworld, kind: .lounges, title: "Pass Member Lounge",
                      detail: "Near Waterway Grill, every tier, with a free fountain drink.",
                      exclusions: "Hours vary.",
                      minimumTier: SeaWorldPassTier.bronze.rawValue, check: searched, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-events", resort: .seaworld, kind: .events, title: "Event tickets",
                      detail: "No pass discount on file for Howl-O-Scream or concerts.",
                      minimumTier: SeaWorldPassTier.bronze.rawValue, check: .nothingOnFile, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-guests", resort: .seaworld, kind: .promotions, title: "Guest tickets",
                      detail: "Free tickets for friends. How many depends on your tier; see your pass account.",
                      minimumTier: SeaWorldPassTier.silver.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-quick-queue", resort: .seaworld, kind: .promotions, title: "Free Quick Queue ride",
                      detail: "Gold and Platinum: one single-ride Quick Queue each quarter.",
                      minimumTier: SeaWorldPassTier.gold.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
        PocketBenefit(id: "seaworld-rewards", resort: .seaworld, kind: .promotions, title: "Monthly rewards",
                      detail: "Platinum: a new one each month in your pass account.",
                      minimumTier: SeaWorldPassTier.platinum.rawValue, check: seaworldPage, link: officialPage(.seaworld)),
    ]
}

// MARK: - Blockouts

enum PocketBlockouts {
    struct Range: Identifiable, Equatable {
        let start: Date
        let end: Date
        var id: Date { start }

        var text: String {
            let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
            if start == end { return PocketRecords.formatted(start, style.weekday(.abbreviated)) }
            return "\(PocketRecords.formatted(start, style)) – \(PocketRecords.formatted(end, style))"
        }
    }

    /// The next blocked days, joined where they touch
    static func upcoming(from now: Date = .now, within days: Int = 120, limit: Int = 6, isBlocked: (Date) -> Bool) -> [Range] {
        let calendar = PocketMath.calendar
        let today = PocketMath.day(now)
        var out: [Range] = []
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            // Noon: the blockout tables go by the phone's own date, which at midnight in Orlando is
            // still yesterday further west
            guard isBlocked(day.addingTimeInterval(12 * 3600)) else { continue }
            if let last = out.last, calendar.date(byAdding: .day, value: 1, to: last.end) == day {
                out[out.count - 1] = Range(start: last.start, end: day)
            } else {
                if out.count == limit { break }
                out.append(Range(start: day, end: day))
            }
        }
        return out
    }

    static func source(_ resort: ParkGroup) -> String {
        switch resort {
        case .disney, .universal:
            return "From blockoutcalendars.com, read Jun 2, 2026. Dates added since aren't here, so check the park's calendar before you go."
        case .seaworld:
            return "From SeaWorld's calendar, read Dec 29, 2026. Runs through December 2027."
        }
    }

    static func calendarURL(_ resort: ParkGroup) -> URL {
        switch resort {
        case .disney:    return PocketBenefits.officialPage(.disney)
        case .universal: return URL(string: "https://www.universalorlando.com/web/en/us/tickets-packages/annual-passes/blockout-dates")!
        case .seaworld:  return BlockOutService.seaworldCalendarURL
        }
    }
}
