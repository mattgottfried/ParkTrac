import SwiftUI
import SwiftData

/// Parking your pass covered, cut the price of, or didn't help with. Saved as one purchase: what
/// you paid, and the difference from the regular price as an estimated benefit.
struct ParkingLogView: View {
    var prefill = LogPrefill()
    var editing: PurchaseLog?
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared

    @State private var draft: PurchaseDraft?
    @State private var kind: ParkingChoice = .standard
    @State private var regular: Decimal = 0
    @State private var paid: Decimal = 0
    @State private var showMore = false
    @State private var errorText: String?

    private var resort: ParkGroup { ParkGroup(rawValue: draft?.resort ?? "") ?? appState.selectedResort }
    private var saved: Decimal { max(regular - paid, 0) }

    var body: some View {
        Form {
            if draft != nil {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(ParkingChoice.options(for: resort).filter { $0 != .none }) { Text($0.rawValue).tag($0) }
                    }
                    .onChange(of: kind) { _, kind in suggestPrices(kind) }
                    AmountField(title: "Regular price", amount: $regular)
                    AmountField(title: "You paid", amount: $paid)
                    FigureRow(title: "Saved", value: Money.text(saved), valueColor: saved > 0 ? Theme.gain : .primary, isStrong: true)
                } footer: {
                    Text("Starts from the usual price and what your pass includes. Change either to match the booth.")
                }
                if isAlreadyCounted {
                    Section { InlineNotice(text: "Parking is already counted for this day. Log it again only for a second car.", kind: .warning) }
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    DisclosureGroup("Date and more", isExpanded: $showMore) {
                        LogDetailsSection(resort: resort, park: binding(\.park, ""), holder: binding(\.holder, PassHolders.me),
                                          date: binding(\.date, .now), memo: binding(\.memo, ""))
                    }
                }
                if let errorText { Section { InlineNotice(text: errorText, kind: .error) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            }
        }
        .canvasBackground()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActionBar(title: title, enabled: regular > 0 || paid > 0, action: save).accessibilityIdentifier("saveParking")
        }
        .navigationTitle(editing == nil ? "Parking" : "Edit Parking")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft == nil { start() } }
    }

    private var title: String {
        if editing != nil { return "Save Changes" }
        return saved > 0 ? "Log Parking \(Money.signed(saved))" : "Log Parking"
    }

    private var isAlreadyCounted: Bool {
        editing == nil && VisitDraft.hasParking(on: draft?.date ?? .now, resort: resort, book: store.book)
    }

    private func binding<T>(_ path: WritableKeyPath<PurchaseDraft, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { draft?[keyPath: path] ?? fallback }, set: { draft?[keyPath: path] = $0 })
    }

    private func start() {
        if let editing {
            draft = PurchaseDraft(editing: editing, legacyRate: 0)
            kind = ParkingChoice(rawValue: editing.note) ?? .standard
            useSavedPrices(editing)
            return
        }
        let group = prefill.resort.flatMap(ParkGroup.init(rawValue:)) ?? appState.selectedResort
        var new = PurchaseDraft(resort: group.rawValue, category: SpendCategory.parking)
        new.park = prefill.park ?? VisitDraft.parkToday(resort: group, book: store.book, viewModel: viewModel)
        new.holder = prefill.holder ?? store.people(at: group).first?.key ?? PassHolders.me
        new.tierRaw = store.currentTier(at: group, holder: new.holder)
        draft = new
        let included = ParkingChoice.included(resort: group, tierRaw: new.tierRaw)
        kind = included == .none ? .standard : included
        suggestPrices(kind)
    }

    /// Included → you paid nothing. Better than what's included → you paid the difference.
    private func suggestPrices(_ kind: ParkingChoice) {
        // The type it was saved with goes with the prices it was saved with
        if let editing, kind.rawValue == editing.note { return useSavedPrices(editing) }
        let price = kind.typicalPrice(at: resort)
        let included = ParkingChoice.included(resort: resort, tierRaw: draft?.tierRaw ?? "").typicalPrice(at: resort)
        regular = price
        paid = max(price - included, 0)
    }

    private func useSavedPrices(_ model: PurchaseLog) {
        paid = abs(Money.from(model.amount))
        regular = paid + abs(Money.from(model.discountAmount ?? 0))
    }

    private func save() {
        guard var draft else { return }
        errorText = nil
        draft.location = kind.rawValue
        draft.method = .exact
        draft.isComparison = true
        draft.amount = paid
        draft.exactDiscount = saved
        draft.tax = 0
        draft.tip = 0
        draft.ineligible = 0
        draft.amountIsTotal = false
        let context = context
        do {
            if let editing {
                let before = PurchaseSnapshot(editing)
                try ActivityLogger.updatePurchase(editing, with: draft, in: context)
                LogCenter.shared.didSave("Parking updated", detail: kind.rawValue) {
                    before.restore(editing)
                    try RecordSaving.save(context)
                }
            } else {
                let model = try ActivityLogger.savePurchase(draft, in: context)
                LogCenter.shared.didSave(saved > 0 ? "Parking logged · saved \(Money.text(saved))" : "Parking logged", detail: kind.rawValue) {
                    try ActivityLogger.remove([model], in: context)
                }
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// A benefit with no purchase behind it: a free item, an event, a discount logged on its own.
struct SavingLogView: View {
    var prefill = LogPrefill()
    var editing: PurchaseLog?
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared
    @State private var draft = SavingDraft(resort: "")
    @State private var showMore = false
    @State private var errorText: String?

    private let categories = [SpendCategory.perk, SpendCategory.food, SpendCategory.merchandise, SpendCategory.tickets,
                              SpendCategory.hotel, SpendCategory.experience, SpendCategory.specialEvent, SpendCategory.other]

    var body: some View {
        Form {
            if !draft.resort.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        AmountField(title: "Amount saved", amount: $draft.value, isHeadline: true, autofocus: editing == nil)
                            .accessibilityIdentifier("amountField")
                        Text("Amount saved").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                Section {
                    TextField("What was it? Free popcorn, magnet…", text: $draft.title)
                    Picker("Counts as", selection: $draft.category) { ForEach(categories, id: \.self) { Text($0).tag($0) } }
                    Toggle(isOn: $draft.isConfirmed) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shown on a receipt")
                            Text("Off: counted as an estimate").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    DisclosureGroup("Date and more", isExpanded: $showMore) {
                        LogDetailsSection(resort: ParkGroup(rawValue: draft.resort) ?? .disney, park: $draft.park, holder: $draft.holder,
                                          date: $draft.date, memo: $draft.memo)
                    }
                }
                if let errorText { Section { InlineNotice(text: errorText, kind: .error) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
            }
        }
        .canvasBackground()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActionBar(title: draft.value <= 0 ? "Enter an amount" : editing != nil ? "Save Changes" : "Log \(Money.signed(draft.value))",
                            enabled: draft.value > 0, action: save)
                .accessibilityIdentifier("saveSaving")
        }
        .navigationTitle(editing == nil ? "Other Savings" : "Edit Savings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: start)
    }

    private func start() {
        guard draft.resort.isEmpty else { return }
        if let editing {
            draft = SavingDraft(editing: editing)
            showMore = true
            return
        }
        let resort = prefill.resort.flatMap(ParkGroup.init(rawValue:)) ?? appState.selectedResort
        var new = SavingDraft(resort: resort.rawValue)
        new.title = prefill.location ?? ""
        new.category = prefill.category ?? SpendCategory.perk
        new.value = prefill.amount ?? 0
        new.park = prefill.park ?? VisitDraft.parkToday(resort: resort, book: store.book, viewModel: viewModel)
        new.holder = prefill.holder ?? store.people(at: resort).first?.key ?? PassHolders.me
        new.memo = prefill.memo ?? ""
        new.date = prefill.date ?? .now
        draft = new
    }

    private func save() {
        errorText = nil
        let context = context
        let name = draft.title.isEmpty ? draft.category : draft.title
        do {
            if let editing {
                let before = PurchaseSnapshot(editing)
                try ActivityLogger.updateSaving(editing, with: draft, in: context)
                LogCenter.shared.didSave("Savings updated", detail: name) {
                    before.restore(editing)
                    try RecordSaving.save(context)
                }
            } else {
                let model = try ActivityLogger.saveSaving(draft, in: context)
                LogCenter.shared.didSave("\(Money.text(draft.value)) saved", detail: name, again: .saving) {
                    try ActivityLogger.remove([model], in: context)
                }
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
