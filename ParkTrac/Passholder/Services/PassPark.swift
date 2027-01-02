import Foundation
import CoreLocation

/// A park an annual pass can get you into, with a short name that's the same everywhere in the
/// passholder screens. Live park names come from themeparks.wiki and vary ("Disney's Hollywood
/// Studios"), so match them with `PassPark.named(_:resort:)`.
struct PassPark: Identifiable, Hashable {
    let name: String
    let resort: ParkGroup
    var id: String { name }

    static func parks(at resort: ParkGroup) -> [PassPark] {
        switch resort {
        case .disney:
            return ["Magic Kingdom", "EPCOT", "Hollywood Studios", "Animal Kingdom", "Blizzard Beach", "Typhoon Lagoon"]
                .map { PassPark(name: $0, resort: resort) }
        case .universal:
            return ["Universal Studios Florida", "Islands of Adventure", "Epic Universe", "Volcano Bay"]
                .map { PassPark(name: $0, resort: resort) }
        case .seaworld:
            return ["SeaWorld Orlando", "Aquatica Orlando", "Discovery Cove Orlando"]
                .map { PassPark(name: $0, resort: resort) }
        }
    }

    /// The park a live or typed name refers to, or nil.
    static func named(_ name: String, resort: ParkGroup) -> PassPark? {
        guard !name.isEmpty else { return nil }
        let parks = parks(at: resort)
        if let exact = parks.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return exact }
        let n = name.lowercased()
        let key: String?
        switch resort {
        case .disney:
            key = n.contains("magic kingdom") ? "Magic Kingdom"
                : n.contains("epcot") ? "EPCOT"
                : n.contains("hollywood studios") ? "Hollywood Studios"
                : n.contains("animal kingdom") && !n.contains("lodge") ? "Animal Kingdom"
                : n.contains("blizzard beach") ? "Blizzard Beach"
                : n.contains("typhoon lagoon") ? "Typhoon Lagoon" : nil
        case .universal:
            key = n.contains("epic universe") ? "Epic Universe"
                : n.contains("volcano bay") ? "Volcano Bay"
                : n.contains("islands of adventure") ? "Islands of Adventure"
                : n.contains("universal studios florida") ? "Universal Studios Florida" : nil
        case .seaworld:
            key = n.contains("aquatica") ? "Aquatica Orlando"
                : n.contains("discovery cove") ? "Discovery Cove Orlando"
                : n.contains("seaworld") ? "SeaWorld Orlando" : nil
        }
        return key.flatMap { k in parks.first { $0.name == k } }
    }

    /// The live park you're at, within walking distance of its center. Uses a fix the app
    /// already has; never asks for permission.
    static func nearest(to location: CLLocationCoordinate2D?, in parks: [ParkEntity], resort: ParkGroup) -> PassPark? {
        guard let location, CLLocationCoordinate2DIsValid(location) else { return nil }
        let here = CLLocation(latitude: location.latitude, longitude: location.longitude)
        return parks
            .compactMap { park -> (name: String, distance: CLLocationDistance)? in
                guard let c = park.coordinate, CLLocationCoordinate2DIsValid(c) else { return nil }
                return (park.name, here.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)))
            }
            .filter { $0.distance < 1_500 }
            .min { $0.distance < $1.distance }
            .flatMap { named($0.name, resort: resort) }
    }
}

// MARK: - Ticket prices

/// A single-day ticket price and how good it is.
struct AdmissionQuote: Equatable {
    enum Source: Equatable {
        /// Today's gate price, from Parky — its credit must be shown
        case live
        /// The app's own table of published prices
        case table
        /// SeaWorld's flat regular price, far above what tickets sell for online
        case gate
        /// The season's usual price, for dates past the table
        case estimate
        /// The price recorded when the visit was logged
        case saved
    }
    let amount: Decimal
    let source: Source

    /// Universal's seasonal estimates come from its prices too
    var creditsParky: Bool { source == .live || source == .estimate }

    var explanation: String {
        switch source {
        case .live:     return "Current gate price for this date"
        case .table:    return "Published single-day price for this date"
        case .gate:     return "Regular single-day price — online tickets usually cost much less"
        case .estimate: return "Usual price for the season — no published price for this date"
        case .saved:    return "Single-day price when this visit was logged"
        }
    }
}

enum AdmissionPricing {
    /// Works offline, straight away. nil when there's no price on file — never a guess.
    static func offline(park: PassPark, date: Date) -> AdmissionQuote? {
        switch park.resort {
        case .disney:
            guard let p = disneyPark(park), let price = TicketPriceService.disneyPrice(for: date, park: p), price > 0 else { return nil }
            return AdmissionQuote(amount: Money.from(price), source: .table)
        case .universal:
            guard let p = universalPark(park) else { return nil }
            if let price = TicketPriceService.universalPrice(for: date, park: p), price > 0 {
                return AdmissionQuote(amount: Money.from(price), source: .table)
            }
            // The seasonal estimate is for the two original parks only
            guard p == .studiosOrIOA else { return nil }
            return AdmissionQuote(amount: Money.from(TicketPriceService.universalEstimate(for: date)), source: .estimate)
        case .seaworld:
            guard let p = seaworldPark(park) else { return nil }
            return AdmissionQuote(amount: Money.from(TicketPriceService.seaworldGatePrice(park: p)), source: .gate)
        }
    }

    /// The real gate price for the date when there's a connection; nil otherwise.
    static func live(park: PassPark, date: Date) async -> AdmissionQuote? {
        let slug: String
        switch park.resort {
        case .disney:    slug = "wdw"
        case .universal: slug = "uor"
        case .seaworld:  return nil   // Parky doesn't cover it
        }
        guard let prices = await ParkyClient.shared.tickets(resort: slug, date: EpicDay.key(date)) else { return nil }
        let price = disneyPark(park).flatMap(prices.price(for:)) ?? universalPark(park).flatMap(prices.price(for:))
        guard let price, price > 0 else { return nil }
        return AdmissionQuote(amount: Money.from(price), source: .live)
    }

    static func officialURL(_ resort: ParkGroup) -> URL {
        switch resort {
        case .disney:    return TicketPriceService.disneyTicketURL
        case .universal: return TicketPriceService.universalTicketURL
        case .seaworld:  return TicketPriceService.seaworldTicketURL
        }
    }

    private static func disneyPark(_ park: PassPark) -> DisneyPark? {
        park.resort == .disney ? DisneyPark(rawValue: park.name) : nil
    }

    private static func universalPark(_ park: PassPark) -> UniversalPark? {
        guard park.resort == .universal else { return nil }
        switch park.name {
        case "Epic Universe": return .epicUniverse
        case "Volcano Bay":   return .volcanoBay
        default:              return .studiosOrIOA
        }
    }

    private static func seaworldPark(_ park: PassPark) -> SeaWorldPark? {
        park.resort == .seaworld ? SeaWorldPark(rawValue: park.name) : nil
    }
}

// MARK: - Parking

/// The kinds of parking a pass can cover. Raw values are stored in `VisitSaving.parkingType`.
enum ParkingChoice: String, CaseIterable, Identifiable {
    case none = "None"
    case standard = "Standard"
    case valet = "Valet"
    case preferred = "Preferred"
    case vip = "VIP"

    var id: String { rawValue }

    /// Disney's parks have no valet: its parking page lists it only at hotels (January 2027).
    /// - Parameter logged: an older entry's own type stays a choice, so opening it changes nothing
    static func options(for resort: ParkGroup, logged: ParkingChoice? = nil) -> [ParkingChoice] {
        let offered: [ParkingChoice] = switch resort {
        case .disney:    [.none, .standard, .preferred]
        case .universal: [.none, .standard, .preferred, .valet]
        case .seaworld:  [.none, .standard, .preferred, .vip]
        }
        return offered + [logged].compactMap { $0 }.filter { !offered.contains($0) }
    }

    /// The price on each resort's own parking page (read January 2, 2027), as a starting point to
    /// edit. Where it varies by day, the lowest, so savings aren't overstated. 0 = type it: Disney's
    /// preferred and Universal's Prime are both $50 to $60.
    func typicalPrice(at resort: ParkGroup) -> Decimal {
        switch (resort, self) {
        case (.disney, .standard):    return 35
        case (.universal, .standard): return 35
        case (.universal, .valet):    return 76   // to $81; $38 for up to 2 hours
        case (.seaworld, .standard):  return 37
        case (.seaworld, .preferred): return 47
        case (.seaworld, .vip):       return 62
        default:                      return 0
        }
    }

    /// What the pass is worth toward this kind of parking, at its usual price.
    func coveredPrice(at resort: ParkGroup, tierRaw: String) -> Decimal {
        let price = typicalPrice(at: resort)
        if price > 0 { return covered(price, at: resort, tierRaw: tierRaw) }
        // No figure on file: an upgrade is worth at least what's included. All of Prime is free with
        // Platinum, so that price has to be typed.
        let isFree = resort == .universal && UniversalPassTier(rawValue: tierRaw) == .premier
        return self == .none || self == .valet || isFree ? 0 : Self.included(resort: resort, tierRaw: tierRaw).typicalPrice(at: resort)
    }

    /// The part of a price the pass pays. Better parking than what's included: you pay the
    /// difference. At Universal's garages Platinum has valet and Prime free, Gold has half off
    /// valet and Silver half off self-parking (its pass questions page, January 2027).
    func covered(_ price: Decimal, at resort: ParkGroup, tierRaw: String) -> Decimal {
        guard self != .none else { return 0 }
        switch (resort, self, UniversalPassTier(rawValue: tierRaw) ?? .none) {
        case (.disney, .valet, _): return 0
        case (.universal, .valet, .premier), (.universal, .preferred, .premier): return price
        case (.universal, .valet, .preferred), (.universal, .standard, .power): return Money.round(price / 2)
        case (.universal, .valet, _): return 0
        default: return min(price, Self.included(resort: resort, tierRaw: tierRaw).typicalPrice(at: resort))
        }
    }

    /// What a pass tier covers every day — only a starting suggestion, always editable. Every
    /// Disney tier includes standard theme park parking; Universal's starts at Gold and
    /// SeaWorld's at Silver (Gold and Platinum get preferred).
    static func included(resort: ParkGroup, tierRaw: String) -> ParkingChoice {
        switch resort {
        case .disney:
            let tier = DisneyPassTier(rawValue: tierRaw) ?? .none
            return tier == .none ? .none : .standard
        case .universal:
            switch UniversalPassTier(rawValue: tierRaw) ?? .none {
            case .preferred, .premier: return .standard
            default:                   return .none
            }
        case .seaworld:
            switch SeaWorldPassTier(rawValue: tierRaw) ?? .none {
            case .silver:          return .standard
            case .gold, .platinum: return .preferred
            default:               return .none
            }
        }
    }
}
