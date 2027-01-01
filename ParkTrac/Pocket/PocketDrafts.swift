import SwiftData
import SwiftUI

// Every way the passholder tools log or change something goes through `PocketDraft` and
// `.pocketDraftSheet(item:)`. To use a different logging screen (the central Quick Log), change
// `PocketDraftSheet.form` here and nothing else.

// MARK: - What to open

enum PocketDraft: Identifiable {
    case purchase(PocketPurchaseDraft)
    case visit(PocketVisitDraft)
    case editPurchase(PurchaseLog)
    case editVisit(VisitSaving)
    case reservation(resort: ParkGroup)

    var id: String {
        switch self {
        case .purchase(let draft):    return "purchase|\(draft.category)|\(draft.place)"
        case .visit(let draft):       return "visit|\(draft.resort.rawValue)"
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
        PocketPurchaseDraft(resort: resort, category: "Other", place: hotel.hotelName)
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

/// The ticket in the visit form that covers a park, whatever spelling the park's name came in.
enum PocketGatePark: Equatable {
    case disney(DisneyPark)
    case universal(UniversalPark)
    case seaworld(SeaWorldPark)

    /// nil = not one the form prices (a water park, a typed note)
    static func match(_ name: String, resort: ParkGroup) -> PocketGatePark? {
        switch resort {
        case .disney:
            if let exact = DisneyPark(rawValue: name) { return .disney(exact) }
            return PocketRecords.park(in: name).flatMap(DisneyPark.init(rawValue:)).map { .disney($0) }
        case .universal:
            if let exact = UniversalPark(rawValue: name) { return .universal(exact) }
            switch PocketRecords.park(in: name) {
            case "Epic Universe": return .universal(.epicUniverse)
            case "Volcano Bay":   return .universal(.volcanoBay)
            case "Universal Studios Florida", "Islands of Adventure": return .universal(.studiosOrIOA)
            default:              return nil
            }
        case .seaworld:
            if let exact = SeaWorldPark(rawValue: name) { return .seaworld(exact) }
            switch PocketRecords.park(in: name) {
            case "SeaWorld": return .seaworld(.seaworld)
            case "Aquatica": return .seaworld(.aquatica)
            default:         return nil
            }
        }
    }
}

private struct PocketDraftSheet: View {
    let draft: PocketDraft
    let appState: AppState
    let viewModel: WaitTimesViewModel

    var body: some View {
        form
            .environment(appState)
            .environment(viewModel)
    }

    @ViewBuilder private var form: some View {
        switch draft {
        case .purchase(let draft):     AddPurchaseView(draft: draft)
        case .visit(let draft):        AddVisitSavingSheet(draft: draft)
        case .editPurchase(let log):   AddPurchaseView(editing: log)
        case .editVisit(let saving):   AddVisitSavingSheet(editing: saving)
        case .reservation(let resort): AddReservationSheet(resort: resort.rawValue)
        }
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
                if let again = PocketPurchaseDraft.repeating(PocketPurchase(log, ref: 0)) {
                    Button("Log Again", systemImage: "arrow.clockwise") { draft = .purchase(again) }
                }
            }
            .pocketDraftSheet(item: $draft)
    }
}

extension View {
    func pocketPurchaseActions(_ log: PurchaseLog) -> some View { modifier(PocketPurchaseActions(log: log)) }
}

// MARK: - Saving

/// Saves for the purchase and visit forms, with an undo that puts back exactly what was there.
@MainActor
enum PocketSaving {
    /// Adds records and saves. If that fails they're taken back out, so trying again can't add
    /// them twice, and the form stays open with what was typed.
    static func insert(_ records: [any PersistentModel], in context: ModelContext, message: String) throws {
        for record in records { context.insert(record) }
        do {
            try context.save()
        } catch {
            for record in records { context.delete(record) }
            throw error
        }
        PocketToastCenter.shared.show(message) {
            // No context = already deleted since
            for record in records where record.modelContext != nil { context.delete(record) }
            try? context.save()
        }
    }

    /// Changes one record and saves. `restore` puts the old values back: after a failed save, and
    /// for Undo.
    static func update(_ record: any PersistentModel, in context: ModelContext, message: String, change: () -> Void,
                       restore: @escaping @MainActor () -> Void) throws {
        change()
        do {
            try context.save()
        } catch {
            restore()
            throw error
        }
        PocketToastCenter.shared.show(message) {
            guard record.modelContext != nil else { return }
            restore()
            try? context.save()
        }
    }

    /// Already saved within the last ten minutes, same place and price
    static func duplicatePurchase(resort: String, category: String, place: String, amount: Double, date: Date,
                                  in context: ModelContext) -> Bool {
        let from = date.addingTimeInterval(-600), to = date.addingTimeInterval(600)
        let nearby = try? context.fetch(FetchDescriptor<PurchaseLog>(predicate: #Predicate { $0.date > from && $0.date < to }))
        let rows = (nearby ?? []).filter { !UndoDeleteCenter.shared.isHidden($0) }.enumerated().map { PocketPurchase($1, ref: $0) }
        return PocketDuplicates.purchase(resort: resort, category: category, place: place, amount: amount, date: date, in: rows) != nil
    }

    /// The same day at the same resort is already saved for one of these people
    static func duplicateVisit(resort: String, date: Date, holders: [String], excluding editing: VisitSaving? = nil,
                               in context: ModelContext) -> Bool {
        let from = PocketMath.day(date), to = from.addingTimeInterval(25 * 3600)
        let sameDay = try? context.fetch(FetchDescriptor<VisitSaving>(predicate: #Predicate { $0.date >= from && $0.date < to }))
        let rows = (sameDay ?? [])
            .filter { !UndoDeleteCenter.shared.isHidden($0) && $0.persistentModelID != editing?.persistentModelID }
            .enumerated().map { PocketVisit($1, ref: $0) }
        return PocketDuplicates.visit(resort: resort, date: date, holders: holders, in: rows) != nil
    }
}

// MARK: - Saved toast

/// "Saved · Undo" after a purchase or visit, for about six seconds.
@MainActor
@Observable
final class PocketToastCenter {
    static let shared = PocketToastCenter()

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
    }

    private(set) var toast: Toast?
    /// Bumped with each save, for haptics
    private(set) var saves = 0
    @ObservationIgnored private var undoAction: (() -> Void)?
    @ObservationIgnored private var timeout: Task<Void, Never>?

    func show(_ message: String, undo: @escaping @MainActor () -> Void) {
        timeout?.cancel()
        undoAction = undo
        saves += 1
        toast = Toast(message: message)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 15 : 6))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
        // After the form has gone, or VoiceOver reads the closing sheet instead
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            AccessibilityNotification.Announcement("\(message). Undo is available.").post()
        }
    }

    func undo() {
        undoAction?()
        dismiss()
    }

    func dismiss() {
        timeout?.cancel()
        undoAction = nil
        toast = nil
    }
}

struct PocketToast: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let center = PocketToastCenter.shared
        ZStack {
            if let toast = center.toast {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.gain)
                    PocketText(toast.message).font(.subheadline).lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Undo") { center.undo() }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 32)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                .padding(.horizontal, 16)
                .frame(maxWidth: 520)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: center.toast)
    }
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

/// On `ContentView`: the tools sheet and the "Saved · Undo" toast.
private struct PocketHost: ViewModifier {
    let appState: AppState
    let viewModel: WaitTimesViewModel
    private var router: PocketRouter { .shared }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                // Above the delete toast and the tab bar
                PocketToast()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.bottom, UndoDeleteCenter.shared.message == nil ? 60 : 116)
            }
            .sensoryFeedback(.success, trigger: PocketToastCenter.shared.saves)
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
