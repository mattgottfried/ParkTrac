import Foundation
import SwiftUI
import MapKit

/// A resort the app covers. Raw values are persisted in SwiftData (`PlanItem.resort`,
/// `RideLog.resort`, …) and iCloud KVS — never rename an existing one. Older records may still
/// say "Tokyo Disney Resort" / "Universal Studios Japan" (removed Dec 2026): they stay stored and
/// `ParkGroup(rawValue:)` is nil for them, so always handle nil rather than force-unwrapping.
enum ParkGroup: String, CaseIterable, Identifiable {
    case disney = "Walt Disney World"
    case universal = "Universal Orlando"
    /// SeaWorld Orlando, Aquatica and Discovery Cove
    case seaworld = "SeaWorld Orlando"

    var id: String { rawValue }

    enum Brand { case disney, universal, seaworld }

    var brand: Brand {
        switch self {
        case .disney:    return .disney
        case .universal: return .universal
        case .seaworld:  return .seaworld
        }
    }

    var isDisneyBrand: Bool { brand == .disney }

    /// Short name for tight spaces (resort cards, pickers)
    var shortName: String {
        switch self {
        case .disney:         return "Disney World"
        case .universal:      return "Universal Orlando"
        case .seaworld:       return "SeaWorld"
        }
    }

    var systemImage: String {
        switch self {
        case .disney:    return "crown.fill"
        case .universal: return "globe.americas.fill"
        case .seaworld:  return "fish.fill"
        }
    }

    /// Every resort is in Orlando
    var timeZone: TimeZone { Self.orlando }
    private static let orlando = TimeZone(identifier: "America/New_York")!

    var currencyCode: String { "USD" }

    /// themeparks.wiki destination UUID
    var destinationId: String {
        switch self {
        case .disney:    return "e957da41-3552-4cf6-b636-5babc5cbc4e5"
        case .universal: return "89db5d43-c434-4097-b71f-f6869f495a22"
        case .seaworld:  return "643e837e-b244-4663-8d3a-148c26ecba9c"
        }
    }

    /// themeparks.wiki destination slug (the alerts server keys its history by it)
    var apiSlug: String {
        switch self {
        case .disney:         return "waltdisneyworldresort"
        case .universal:      return "universalorlando"
        case .seaworld:       return "seaworldorlandoresort"
        }
    }

    /// What the paid / free return-time queues are called at this resort
    /// (themeparks.wiki PAID_RETURN_TIME / RETURN_TIME).
    var returnPassNames: (free: String, paid: String, section: String, short: String) {
        switch self {
        case .disney:
            return ("Multi Pass", "Single Pass", "Lightning Lane", "LL")
        case .universal:
            // Universal Orlando's product is Express Pass — "Lightning Lane"/"Multi Pass"/
            // "Single Pass" are Disney-only branding. Express has no free/paid split the way
            // Disney's Multi vs. Single Pass does, so both sides read the same here.
            return ("Express Pass", "Express Pass", "Express Pass", "EX")
        case .seaworld:
            // A paid front-of-line pass with no return times (see ReturnTimeAvailability)
            return ("Quick Queue", "Quick Queue", "Quick Queue", "QQ")
        }
    }

    var defaultCoordinate: CLLocationCoordinate2D {
        switch self {
        case .disney:    return CLLocationCoordinate2D(latitude: 28.3852, longitude: -81.5639)
        case .universal: return CLLocationCoordinate2D(latitude: 28.4756, longitude: -81.4672)
        // SeaWorld; Aquatica and Discovery Cove are within a kilometre
        case .seaworld:       return CLLocationCoordinate2D(latitude: 28.4110, longitude: -81.4610)
        }
    }

    var defaultRegion: MKCoordinateRegion {
        MKCoordinateRegion(center: defaultCoordinate, span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07))
    }

    /// Constants: every ride card and row asks for its theme each time it's drawn
    var theme: ParkTheme {
        switch self {
        case .disney:    return Self.disneyTheme
        case .universal: return Self.universalTheme
        case .seaworld:  return Self.seaworldTheme
        }
    }

    private static let disneyTheme = ParkTheme(
        primaryColor: Color(red: 0/255, green: 60/255, blue: 113/255),
        accentColor: Color(red: 253/255, green: 185/255, blue: 19/255),
        annotationTextColor: .white,
        cardBackground: Theme.card,
        cardShadowOpacity: 0.06,
        preferredColorScheme: .light,
        tabBarTint: Color(red: 0/255, green: 60/255, blue: 113/255)
    )

    private static let universalTheme = ParkTheme(
        primaryColor: Color(red: 20/255, green: 20/255, blue: 20/255),
        accentColor: Color(red: 252/255, green: 190/255, blue: 17/255),
        annotationTextColor: .white,
        cardBackground: Theme.card,
        cardShadowOpacity: 0.0,
        preferredColorScheme: .dark,
        tabBarTint: Color(red: 252/255, green: 190/255, blue: 17/255)
    )

    /// Ocean teal + coral
    private static let seaworldTheme = ParkTheme(
        primaryColor: Color(red: 0/255, green: 94/255, blue: 125/255),
        accentColor: Color(red: 255/255, green: 127/255, blue: 80/255),
        annotationTextColor: .white,
        cardBackground: Theme.card,
        cardShadowOpacity: 0.06,
        preferredColorScheme: .light,
        tabBarTint: Color(red: 0/255, green: 94/255, blue: 125/255)
    )
}

struct ParkTheme {
    let primaryColor: Color
    let accentColor: Color
    let annotationTextColor: Color
    let cardBackground: Color
    let cardShadowOpacity: Double
    let preferredColorScheme: ColorScheme
    let tabBarTint: Color
}
