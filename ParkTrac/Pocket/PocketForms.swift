import SwiftData
import SwiftUI

// Everything in the passholder tools that depends on the app's logging forms and savings screens:
// which form opens, how it saves, what shows afterwards, and where passes are managed. Swapped for
// `docs/passholder-integration/PocketForms.swift` when the central Quick Log joins; no other file
// in this folder knows the difference.

// MARK: - Form

/// The form for a draft, filled in and ready to check.
struct PocketDraftSheet: View {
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
        case .again(let log):
            if let again = PocketPurchaseDraft.repeating(PocketPurchase(log, ref: 0)) { AddPurchaseView(draft: again) }
        case .editPurchase(let log):   AddPurchaseView(editing: log)
        case .editVisit(let saving):   AddVisitSavingSheet(editing: saving)
        case .reservation(let resort): AddReservationSheet(resort: resort.rawValue)
        }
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

// MARK: - Around the forms

/// Words that depend on what the forms can save
enum PocketFormText {
    static let hotelCategory = "Other"
    static let customRate = "Saved as spending only: Pass Savings works discounts out from your pass's standard rate."
    static let extras = "These get no discount. They're saved as a separate purchase, so your savings stay right."
    static let layouts = "Chooses what Passholder Tools opens with. Every tool stays available in all of them."
}

extension PocketPreferences {
    /// Picking a layout by hand
    func choose(_ preset: PocketPreset) { layout.preset = preset }
}

/// Opens the screen where a pass is renewed, upgraded and compared. nil = every pass.
struct PocketManageLink<Content: View>: View {
    var card: PocketPassCard? = nil
    @ViewBuilder let label: Content

    var body: some View { NavigationLink { PassSavingsView() } label: { label } }
}

/// On `ContentView`: the "Saved · Undo" message over the tabs.
struct PocketAppExtras: ViewModifier {
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                // Above the delete toast and the tab bar
                PocketToast()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.bottom, UndoDeleteCenter.shared.message == nil ? 60 : 116)
            }
            .sensoryFeedback(.success, trigger: PocketToastCenter.shared.saves)
    }
}

/// On the first screen inside the tools sheet, for screens from elsewhere in the app that it opens.
struct PocketSheetExtras: ViewModifier {
    func body(content: Content) -> some View { content }
}

// MARK: - Saving

/// Saves for the purchase and visit forms, with an undo that puts back exactly what was there.
@MainActor
enum PocketSaving {
    /// Adds records and saves. If that fails they're taken back out, so trying again can't add
    /// them twice, and the form stays open with what was typed.
    static func insert(_ records: [any PersistentModel], in context: ModelContext, message: String) throws {
        try context.insertAndSave(records)
        PocketToastCenter.shared.show(message) {
            // No context = already deleted since
            for record in records where record.modelContext != nil { context.delete(record) }
            context.saveOrReport("Undoing that")
        }
    }

    /// Changes one record and saves. `restore` puts the old values back: after a failed save, and
    /// for Undo.
    static func update(_ record: any PersistentModel, in context: ModelContext, message: String, change: () -> Void,
                       restore: @escaping @MainActor () -> Void) throws {
        change()
        do {
            try RecordSaving.save(context)
        } catch {
            restore()
            throw error
        }
        PocketToastCenter.shared.show(message) {
            guard record.modelContext != nil else { return }
            restore()
            context.saveOrReport("Undoing that")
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
