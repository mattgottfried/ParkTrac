import SwiftData
import SwiftUI

// Everything in the passholder tools that depends on the app's logging forms and savings screens:
// which form opens, what shows afterwards, and where passes are managed. Saving, undo and the
// "Saved" message are Quick Log's own (`LogForm`, `LogCenter`, `SavedToast`).

// MARK: - Form

/// The Quick Log form for a draft, filled in and ready to check.
struct PocketDraftSheet: View {
    let draft: PocketDraft
    let appState: AppState
    let viewModel: WaitTimesViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if case .reservation(let resort) = draft {
                AddReservationSheet(resort: resort.rawValue)
            } else {
                NavigationStack {
                    form.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                }
                .interactiveDismissDisabled()
            }
        }
        .tint(PocketPalette.goldText)
        .environment(appState)
        .environment(viewModel)
    }

    private func done() { dismiss() }

    @ViewBuilder private var form: some View {
        switch draft {
        case .purchase(let draft):
            LogForm(action: LogAction(category: draft.category), prefill: draft.prefill, onDone: done)
        case .visit(let draft):
            LogForm(action: .visit, prefill: draft.prefill, onDone: done)
        case .again(let log):
            let again = EntryActions.repeating(log)
            LogForm(action: again.action, prefill: again.prefill, onDone: done)
        case .editPurchase(let log):
            if log.isSavingOnly {
                SavingLogView(editing: log, onDone: done)
            } else if log.category == SpendCategory.parking {
                ParkingLogView(editing: log, onDone: done)
            } else {
                PurchaseLogView(action: LogAction(category: log.category), editing: log, onDone: done)
            }
        case .editVisit(let saving):
            VisitLogView(editing: saving, onDone: done)
        case .reservation:
            EmptyView()
        }
    }
}

extension PocketPurchaseDraft {
    /// The calculator's tax, tip and full-price items go in their own fields, and its percentage is
    /// kept as typed: still an estimate until it's checked against the receipt.
    var prefill: LogPrefill {
        var prefill = LogPrefill(resort: resort.rawValue, location: place.isEmpty ? nil : place, category: category, amount: amount,
                                 holder: quote == nil && holder == PassHolders.me ? nil : holder, date: date)
        guard let quote else { return prefill }
        // From the price before the discount: working back from the price paid can land a cent away
        prefill.method = .before
        prefill.amount = quote.subtotal
        prefill.rate = quote.percent / 100
        prefill.tax = quote.tax
        prefill.tip = quote.tip
        prefill.ineligible = quote.excluded
        return prefill
    }
}

extension PocketVisitDraft {
    /// Who came and how they parked are suggested by the form itself
    var prefill: LogPrefill { LogPrefill(resort: resort.rawValue, park: park, date: date) }
}

/// Finds the park a name refers to, whatever spelling it came in.
enum PocketGatePark {
    static func match(_ name: String, resort: ParkGroup) -> PassPark? { PassPark.named(name, resort: resort) }
}

// MARK: - Around the forms

/// Words that depend on what the forms can save
enum PocketFormText {
    static let hotelCategory = SpendCategory.hotel
    static let customRate = "Saved with the purchase as an estimate. Confirm it in the form once you've checked the receipt."
    static let extras = "These get no discount. They're saved with the purchase, apart from the discounted items."
    static let layouts = "Chooses what Passholder Tools opens with, and the cards on My Trips. Custom leaves those as they are. Every tool stays available in all of them."
}

extension PocketPreferences {
    /// Picking a layout by hand arranges Home to match. Home can still be changed on its own.
    func choose(_ preset: PocketPreset) {
        layout.preset = preset
        if let home = preset.home { PassholderPrefs.shared.home = home }
    }
}

extension PocketPreset {
    /// nil for Custom: Home keeps its own order
    var home: HomeLayout? {
        let shown: [HomeSection]
        switch self {
        case .passholder: return HomeLayout()
        case .inThePark:  shown = [.park, .today, .quickLog, .savings, .recent]
        case .planning:   shown = [.upcoming, .savings, .milestones, .today]
        case .minimal:    shown = [.today, .quickLog]
        case .custom:     return nil
        }
        let rest = HomeSection.allCases.filter { !shown.contains($0) }
        return HomeLayout(order: shown + rest, hidden: Set(rest))
    }
}

/// Opens the screen where a pass is renewed, upgraded and compared. nil = every pass.
struct PocketManageLink<Content: View>: View {
    var card: PocketPassCard? = nil
    @ViewBuilder let label: Content

    var body: some View {
        Button {
            let route = card.map { AppRoute.pass($0.resort, holder: $0.holder) } ?? .passes
            PocketRouter.shared.leave { DeepLinkRouter.shared.show(route, in: .savings) }
        } label: { label }
    }
}

/// On `ContentView`: a screen opened from inside the tools goes on the tab underneath, so the tools
/// get out of its way.
struct PocketAppExtras: ViewModifier {
    private let router = DeepLinkRouter.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: [router.bucketPath, router.savingsPath, router.tripsPath]) { _, _ in PocketRouter.shared.route = nil }
            .onChange(of: router.tab) { _, _ in PocketRouter.shared.route = nil }
    }
}

/// On the first screen inside the tools sheet: links from the app's other screens, and Quick Log
/// (Log Another, Repeat) over the tools rather than underneath them.
struct PocketSheetExtras: ViewModifier {
    @Bindable private var log = LogCenter.shared
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    func body(content: Content) -> some View {
        content
            .appDestinations()
            .sheet(item: $log.request) { request in
                QuickLogSheet(request: request)
                    .tint(PocketPalette.goldText)
                    .environment(appState)
                    .environment(viewModel)
            }
    }
}

/// Quick Log's own message: the app's copy is underneath the tools sheet
struct PocketToast: View {
    var body: some View { SavedToast() }
}
