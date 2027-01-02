import SwiftUI
import SwiftData

/// What the button on the parking form does, from what's filled in (pure).
struct ParkingLogPlan: Equatable {
    enum Skip: Equatable {
        /// Counted with today's visit, or logged already
        case counted
        /// Nobody pays here
        case free(String)
    }

    let savesSpot: Bool
    let logs: Bool
    /// - Parameter logsAnyway: you've said to log it even so (a second car, or valet where self-parking is free)
    init(hasSpot: Bool, isToday: Bool, isEditing: Bool, skip: Skip?, logsAnyway: Bool) {
        // Where the car is only matters today
        savesSpot = hasSpot && isToday && !isEditing
        logs = isEditing || skip == nil || logsAnyway
    }

    static func skip(isCounted: Bool, lot: String) -> Skip? {
        // A free lot first: a second car there saves nothing either
        ParkingLots.isFree(lot) ? .free(lot) : isCounted ? .counted : nil
    }

    func title(saved: Decimal) -> String {
        let log = saved > 0 ? "Log Parking \(Money.signed(saved))" : "Log Parking"
        if savesSpot { return logs ? "Save Spot and \(log)" : "Save Spot" }
        return log
    }
}

/// Where you parked, and the parking your pass covered, cut the price of, or didn't help with. The
/// money is saved as one purchase: what you paid, and the difference from the regular price as an
/// estimated benefit.
struct ParkingLogView: View {
    var prefill = LogPrefill()
    var editing: PurchaseLog?
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared

    @State private var draft: PurchaseDraft?
    @State private var spot: SpotEditor?
    @State private var kind: ParkingChoice = .standard
    @State private var regular: Decimal = 0
    @State private var paid: Decimal = 0
    /// You typed what you paid, so it no longer follows the regular price
    @State private var didSetPaid = false
    @State private var showPrice = false
    @State private var logsAnyway = false
    @State private var showMore = false
    @State private var errorText: String?

    private var resort: ParkGroup { ParkGroup(rawValue: draft?.resort ?? "") ?? appState.selectedResort }
    private var saved: Decimal { max(regular - paid, 0) }
    private var isToday: Bool { Calendar.current.isDateInToday(draft?.date ?? .now) }

    private var skip: ParkingLogPlan.Skip? {
        guard editing == nil else { return nil }
        let isCounted = VisitDraft.hasParking(on: draft?.date ?? .now, resort: resort, book: store.book)
        // The lot is today's, so it says nothing about another day
        return ParkingLogPlan.skip(isCounted: isCounted, lot: savableSpot?.hasPick == true ? savableSpot?.lotName ?? "" : "")
    }

    private var isFreeLot: Bool { if case .free = skip { return true } else { return false } }

    /// Only today's spot matters, and with valet there is none
    private var savableSpot: SpotEditor? { isToday && kind != .valet ? spot : nil }

    private var plan: ParkingLogPlan {
        ParkingLogPlan(hasSpot: savableSpot?.isWorthSaving() == true, isToday: isToday, isEditing: editing != nil, skip: skip, logsAnyway: logsAnyway)
    }

    var body: some View {
        let skip = skip, plan = plan
        Form {
            if draft != nil {
                if let savableSpot { SpotFields(editor: savableSpot, savedNote: savedNote) }
                if let skip { skipSection(skip) }
                if plan.logs { priceSection }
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
            // Nothing to log and no new spot: there's nothing to press
            if plan.logs || plan.savesSpot {
                BottomActionBar(title: editing != nil ? "Save Changes" : plan.title(saved: saved), enabled: !plan.logs || regular > 0 || paid > 0, action: save)
                    .accessibilityIdentifier("saveParking")
            }
        }
        .navigationTitle(editing == nil ? "Parking" : "Edit Parking")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft == nil { start() } }
        // SeaWorld's sections are its parking types, and the garages and Epic have a Valet one
        .onChange(of: spot?.sectionName) { _, section in
            let named: ParkingChoice? = section == "General" ? .standard : section.flatMap(ParkingChoice.init(rawValue:))
            if let type = named, ParkingChoice.options(for: resort).contains(type) { withAnimation { kind = type } }
        }
        .onChange(of: isFreeLot) { _, _ in suggestPrices(kind) }
        .onChange(of: draft?.holder) { old, _ in if old != nil { usePass() } }
        .onChange(of: draft?.date) { old, _ in if old != nil { usePass() } }
        // Doesn't ask for location here: tapping the lot works without it
        .task(id: spot == nil) { if let spot, ParkingService.shared.spot(for: spot.resort) == nil { await spot.locate(mayAsk: false) } }
    }

    private var savedNote: String? {
        ParkingService.shared.spot(for: resort).map { "Your spot was saved at \($0.savedAt.formatted(date: .omitted, time: .shortened)). Change it here if you've moved." }
    }

    // MARK: Price

    private var priceSection: some View {
        Section {
            Picker("Parking type", selection: $kind) {
                ForEach(ParkingChoice.options(for: resort, logged: editing.flatMap { ParkingChoice(rawValue: $0.note) }).filter { $0 != .none }) {
                    Text($0.rawValue).tag($0)
                }
            }
            .onChange(of: kind) { old, kind in
                if old == .valet, spot?.sectionName == old.rawValue { spot?.pick(section: "") }
                suggestPrices(kind)
            }
            .accessibilityIdentifier("parkingType")
            DisclosureGroup(isExpanded: $showPrice) {
                AmountField(title: "Regular price", amount: Binding(get: { regular }, set: { price in
                    regular = price
                    if !didSetPaid { paid = suggestedPaid(price) }
                }))
                AmountField(title: "You paid", amount: Binding(get: { paid }, set: { didSetPaid = true; paid = $0 }))
            } label: {
                priceRow.padding(.trailing, 4)
            }
            .accessibilityIdentifier("parkingPrice")
        } footer: {
            if let priceNote { Text(priceNote) }
        }
    }

    @ViewBuilder
    private var priceRow: some View {
        if saved > 0 {
            FigureRow(title: "Usually \(Money.text(regular)), you paid \(Money.text(paid))", value: "\(Money.text(saved)) saved", valueColor: Theme.gain)
        } else if regular > 0 || paid > 0 {
            FigureRow(title: "You paid", value: Money.text(paid))
        } else {
            FigureRow(title: "Type what the booth charges", value: "")
        }
    }

    private var priceNote: String? {
        if kind == .valet, editing == nil {
            let noSpot = "Valet has your car, so there's no spot to save."
            return saved > 0 ? "\(noSpot) Your pass doesn't cover valet on Mardi Gras concert nights, July 4, Halloween Horror Nights or New Year's Eve." : noSpot
        }
        return showPrice ? "Starts from the usual price and what your pass includes. Change either to match the booth." : nil
    }

    private func skipSection(_ skip: ParkingLogPlan.Skip) -> some View {
        Section {
            Toggle(isOn: $logsAnyway.animation()) {
                VStack(alignment: .leading, spacing: 2) {
                    switch skip {
                    case .counted:
                        Text("Log a second car")
                        Text("Parking is already counted for this day").font(.caption).foregroundStyle(.secondary)
                    case .free(let lot):
                        Text("Log parking anyway")
                        Text("It's free at \(lot), so there's nothing your pass saved").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("logParkingAnyway")
        }
    }

    private func binding<T>(_ path: WritableKeyPath<PurchaseDraft, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { draft?[keyPath: path] ?? fallback }, set: { draft?[keyPath: path] = $0 })
    }

    private func start() {
        if let editing {
            draft = PurchaseDraft(editing: editing, legacyRate: 0)
            kind = ParkingChoice(rawValue: editing.note) ?? .standard
            showPrice = true
            useSavedPrices(editing)
            return
        }
        let group = prefill.resort.flatMap(ParkGroup.init(rawValue:)) ?? appState.selectedResort
        var new = PurchaseDraft(resort: group.rawValue, category: SpendCategory.parking)
        new.park = prefill.park ?? VisitDraft.parkToday(resort: group, store: store, viewModel: viewModel)
        new.holder = prefill.holder ?? store.people(at: group).first?.key ?? PassHolders.me
        new.tierRaw = store.currentTier(at: group, holder: new.holder)
        draft = new
        let included = ParkingChoice.included(resort: group, tierRaw: new.tierRaw)
        kind = included == .none ? .standard : included
        suggestPrices(kind)
        spot = SpotEditor(resort: group)
    }

    /// The usual price, and what's left of it after your pass. A price with no figure on file opens
    /// for you to type.
    private func suggestPrices(_ kind: ParkingChoice) {
        // The type it was saved with goes with the prices it was saved with
        if let editing, kind.rawValue == editing.note { return useSavedPrices(editing) }
        didSetPaid = false
        regular = isFreeLot ? 0 : kind.typicalPrice(at: resort)
        paid = suggestedPaid(regular)
        if regular == 0 { showPrice = true }
    }

    /// Someone else's pass, or the one held on another day, can cover more or less
    private func usePass() {
        guard let draft else { return }
        let tier = store.book.pass(resort: draft.resort, holder: draft.holder, on: draft.date)?.tierRaw ?? ""
        guard tier != draft.tierRaw else { return }
        self.draft?.tierRaw = tier
        if editing == nil { suggestPrices(kind) }
    }

    private func suggestedPaid(_ price: Decimal) -> Decimal {
        // Paying where parking is free is for an event, and passes say nothing about those
        if isFreeLot { return price }
        return price - kind.covered(price, at: resort, tierRaw: draft?.tierRaw ?? "")
    }

    private func useSavedPrices(_ model: PurchaseLog) {
        paid = abs(Money.from(model.amount))
        regular = paid + abs(Money.from(model.discountAmount ?? 0))
        didSetPaid = true
    }

    // MARK: Saving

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
        let context = context, plan = plan
        do {
            if let editing {
                let before = PurchaseSnapshot(editing)
                try ActivityLogger.updatePurchase(editing, with: draft, in: context)
                LogCenter.shared.didSave("Parking updated", detail: kind.rawValue) {
                    before.restore(editing)
                    try RecordSaving.save(context)
                }
            } else {
                // The money first: it can fail, and then nothing has changed yet
                let model = plan.logs ? try ActivityLogger.savePurchase(draft, in: context) : nil
                let undoSpot = plan.savesSpot ? saveSpot() : nil
                let place = ParkingService.shared.spot(for: resort)?.title ?? kind.rawValue
                let title = model == nil ? "Spot saved" : saved > 0 ? "Parking logged · saved \(Money.text(saved))" : "Parking logged"
                LogCenter.shared.didSave(title, detail: plan.savesSpot ? place : kind.rawValue) {
                    if let model { try ActivityLogger.remove([model], in: context) }
                    undoSpot?()
                }
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// - Returns: takes it back
    private func saveSpot() -> (() -> Void)? {
        guard let spot = savableSpot else { return nil }
        let resort = resort, schedule = viewModel.todaySchedule(forResort: resort), before = spot.save()
        ParkingReminder.update(resort: resort, schedule: schedule)
        return {
            ParkingService.shared.undoSave(resort: resort, before: before)
            ParkingReminder.refresh(resort: resort, schedule: schedule)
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
        new.park = prefill.park ?? VisitDraft.parkToday(resort: resort, store: store, viewModel: viewModel)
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
