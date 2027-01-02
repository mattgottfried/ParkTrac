import SwiftData
import SwiftUI

// Every way the passholder tools log or change something goes through `PocketDraft` and
// `.pocketDraftSheet(item:)`. Which form opens, how it saves and what it says afterwards are all in
// `PocketForms.swift`.

// MARK: - What to open

enum PocketDraft: Identifiable {
    case purchase(PocketPurchaseDraft)
    case visit(PocketVisitDraft)
    /// The same purchase, dated now
    case again(PurchaseLog)
    case editPurchase(PurchaseLog)
    case editVisit(VisitSaving)
    case reservation(resort: ParkGroup)

    var id: String {
        switch self {
        case .purchase(let draft):    return "purchase|\(draft.category)|\(draft.place)"
        case .visit(let draft):       return "visit|\(draft.resort.rawValue)"
        case .again(let log):         return "again|\(log.persistentModelID)"
        case .editPurchase(let log):  return "edit|\(log.persistentModelID)"
        case .editVisit(let saving):  return "edit|\(saving.persistentModelID)"
        case .reservation(let resort): return "reservation|\(resort.rawValue)"
        }
    }
}

// MARK: From the app's own records

extension PocketPurchaseDraft {
    static func at(_ restaurant: BucketRestaurant, resort: ParkGroup) -> PocketPurchaseDraft {
        PocketPurchaseDraft(resort: resort, category: "Food", place: restaurant.name,
                            eligible: PocketCatalog.isEligible(location: restaurant.name, park: restaurant.park, category: "Food",
                                                               resort: resort.rawValue) ?? false)
    }

    /// Dated when you ate, or now for one still to come
    static func at(_ reservation: DiningReservation, resort: ParkGroup) -> PocketPurchaseDraft {
        PocketPurchaseDraft(resort: resort, category: "Food", place: reservation.restaurantName,
                            eligible: PocketCatalog.isEligible(location: reservation.restaurantName, park: "", category: "Food",
                                                               resort: resort.rawValue) ?? false,
                            date: reservation.date <= .now ? reservation.date : nil,
                            hint: "From your \(reservation.isMobileOrder ? "mobile order" : "reservation") on \(PocketRecords.dayText(PocketMath.day(reservation.date))).")
    }

    static func at(_ hotel: HotelStay, resort: ParkGroup) -> PocketPurchaseDraft {
        PocketPurchaseDraft(resort: resort, category: PocketFormText.hotelCategory, place: hotel.hotelName)
    }

    /// nil = an offer you don't spend money on (a perk, parking)
    static func redeemed(_ offer: APOffer) -> PocketPurchaseDraft? {
        guard let resort = ParkGroup(rawValue: offer.resort) else { return nil }
        let isFood = offer.title.localizedCaseInsensitiveContains("dining")
        guard isFood || offer.title.localizedCaseInsensitiveContains("merchandise") else { return nil }
        return PocketPurchaseDraft(resort: resort, category: isFood ? "Food" : "Merchandise", eligible: true,
                                   hint: "From \(offer.title). Enter what you paid after the discount.")
    }
}

extension PocketVisitDraft {
    /// Today's visit from where the car is. nil when the lot isn't a park's own, or the spot is
    /// from another day.
    static func parked(_ spot: ParkingSpot, now: Date = .now) -> PocketVisitDraft? {
        guard let resort = ParkGroup(rawValue: spot.resortRaw), PocketMath.day(spot.savedAt) == PocketMath.day(now),
              let park = PocketRecords.park(in: spot.lot ?? ""), PocketGatePark.match(park, resort: resort) != nil else { return nil }
        let menu = "\(spot.section ?? "") \(spot.row ?? "")"
        let type = resort == .seaworld ? ["VIP", "Preferred"].first { menu.localizedCaseInsensitiveContains($0) } ?? "Standard" : "Standard"
        return PocketVisitDraft(resort: resort, park: park, date: spot.savedAt, parkingType: type,
                                hint: "You parked at \(park). Check the parking type.")
    }
}

private struct PocketDraftPresenter: ViewModifier {
    @Binding var draft: PocketDraft?
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    func body(content: Content) -> some View {
        content.sheet(item: $draft) { PocketDraftSheet(draft: $0, appState: appState, viewModel: viewModel) }
    }
}

extension View {
    /// Opens the matching log form, prefilled for review. Needs `AppState` and `WaitTimesViewModel`.
    func pocketDraftSheet(item: Binding<PocketDraft?>) -> some View { modifier(PocketDraftPresenter(draft: item)) }
}

/// A log button for screens outside the tools. Brings its own sheet, so adding one is one line.
struct PocketLogButton: View {
    let title: String
    let draft: PocketDraft
    /// Caption-sized, for the small print of a row
    let compact: Bool
    private var symbol: String { if case .visit = draft { return "ticket.fill" } else { return "cart.badge.plus" } }
    @State private var open: PocketDraft?

    init(_ title: String, draft: PocketDraft, compact: Bool = false) {
        self.title = title
        self.draft = draft
        self.compact = compact
    }

    var body: some View {
        Group {
            if compact {
                Button { open = draft } label: {
                    Label(title, systemImage: symbol)
                        .font(.caption.weight(.semibold))
                        // A finger-sized target without making the row taller
                        .padding(.vertical, 12).contentShape(Rectangle()).padding(.vertical, -12)
                }
                .buttonStyle(.borderless)
            } else {
                Button { open = draft } label: { Label(title, systemImage: symbol) }
            }
        }
        .pocketDraftSheet(item: $open)
    }
}

/// Tap to edit a purchase; long-press to log it again
private struct PocketPurchaseActions: ViewModifier {
    let log: PurchaseLog
    @State private var draft: PocketDraft?

    func body(content: Content) -> some View {
        Button { draft = .editPurchase(log) } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityHint("Opens it to edit")
            .contextMenu {
                Button("Edit", systemImage: "pencil") { draft = .editPurchase(log) }
                Button("Log Again", systemImage: "arrow.clockwise") { draft = .again(log) }
            }
            .pocketDraftSheet(item: $draft)
    }
}

extension View {
    func pocketPurchaseActions(_ log: PurchaseLog) -> some View { modifier(PocketPurchaseActions(log: log)) }
}

// MARK: - Tools

/// A screen in Passholder Tools. Raw values are link paths (`thrilltrack://tools/calendar`).
enum PocketTool: String, CaseIterable, Identifiable {
    case search, calendar, calculator, wallet, benefits, nearby, records, setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search:     return "Search"
        case .calendar:   return "Activity Calendar"
        case .calculator: return "Discount Calculator"
        case .wallet:     return "Pass Wallet"
        case .benefits:   return "Benefits"
        case .nearby:     return "Discounts Near Me"
        case .records:    return "Records & Trends"
        case .setup:      return "Display & Setup"
        }
    }

    var detail: String {
        switch self {
        case .search:     return "Rides, food, shops, purchases, settings"
        case .calendar:   return "Every visit, purchase and ride by day"
        case .calculator: return "What you'd save, before tax"
        case .wallet:     return "Tiers, expiry and cost recovery"
        case .benefits:   return "Discounts, parking, events, blockouts"
        case .nearby:     return "Places around you with a pass discount"
        case .records:    return "Personal bests and charts"
        case .setup:      return "Layouts, contrast, hidden amounts"
        }
    }

    var symbol: String {
        switch self {
        case .search:     return "magnifyingglass"
        case .calendar:   return "calendar"
        case .calculator: return "percent"
        case .wallet:     return "creditcard.fill"
        case .benefits:   return "tag.fill"
        case .nearby:     return "mappin.and.ellipse"
        case .records:    return "chart.bar.fill"
        case .setup:      return "slider.horizontal.3"
        }
    }

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .search:     PocketSearchView()
        case .calendar:   PocketCalendarView()
        case .calculator: PocketCalculatorView()
        case .wallet:     PocketWalletView()
        case .benefits:   PocketBenefitsView()
        case .nearby:     PocketNearbyView()
        case .records:    PocketRecordsView()
        case .setup:      PocketSetupView()
        }
    }
}

/// Opens Passholder Tools over whatever's showing (the day bar, links, Siri), so the tab underneath
/// keeps its place.
@MainActor
@Observable
final class PocketRouter {
    static let shared = PocketRouter()

    struct Route: Identifiable, Equatable {
        let id = UUID()
        var tool: PocketTool? = nil
        /// A pin tapped on the Wait Times map
        var pin: PocketPin? = nil
    }

    var route: Route?
    /// What to do once the tools have closed: two sheets can't change places at once
    @ObservationIgnored private var next: (@MainActor () -> Void)?

    func open(_ tool: PocketTool?) { route = Route(tool: tool) }
    func open(_ pin: PocketPin) { route = Route(pin: pin) }

    /// Whether this link's screen would open underneath the tools sheet
    func covers(_ link: DeepLink) -> Bool {
        if case .tools = link { return false }
        return route != nil
    }

    /// Leaves for another part of the app. Inside a tab rather than the sheet, it goes right away.
    func leave(for link: DeepLink) { leave { DeepLinkRouter.shared.open(link) } }

    func leave(then action: @escaping @MainActor () -> Void) {
        guard route != nil else { action(); return }
        next = action
        route = nil
    }

    func didClose() {
        let action = next
        next = nil
        action?()
    }
}

/// On `ContentView`: the tools sheet.
private struct PocketHost: ViewModifier {
    let appState: AppState
    let viewModel: WaitTimesViewModel
    private var router: PocketRouter { .shared }

    func body(content: Content) -> some View {
        content
            .modifier(PocketAppExtras())
            .sheet(item: Binding(get: { router.route }, set: { router.route = $0 }), onDismiss: { router.didClose() }) { route in
                PocketToolsSheet(route: route)
                    .environment(appState)
                    .environment(viewModel)
            }
    }
}

extension View {
    func pocketHost(appState: AppState, viewModel: WaitTimesViewModel) -> some View {
        modifier(PocketHost(appState: appState, viewModel: viewModel))
    }
}
