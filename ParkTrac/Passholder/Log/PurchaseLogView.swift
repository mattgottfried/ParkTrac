import SwiftUI
import SwiftData

/// Logs a purchase, or edits one. The amount is first and the keypad is already up; everything
/// past the place and the discount is optional and tucked away.
struct PurchaseLogView: View {
    let action: LogAction
    var prefill = LogPrefill()
    var editing: PurchaseLog?
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @State private var draft: PurchaseDraft?

    var body: some View {
        Group {
            if let initial = draft {
                PurchaseForm(initial: initial, action: action, editing: editing, onDone: onDone)
            } else {
                Color.clear
            }
        }
        .navigationTitle(editing == nil ? action.title : "Edit Purchase")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft == nil { draft = makeDraft() } }
    }

    private func makeDraft() -> PurchaseDraft {
        let store = SavingsStore.shared
        if let editing {
            return PurchaseDraft(editing: editing, legacyRate: store.legacyRate(for: editing))
        }
        let resort = prefill.resort.flatMap(ParkGroup.init(rawValue:)) ?? appState.selectedResort
        var draft = PurchaseDraft(resort: resort.rawValue, category: prefill.category ?? action.category ?? SpendCategory.other)
        draft.park = VisitDraft.parkToday(resort: resort, book: store.book, viewModel: viewModel)
        draft.holder = store.people(at: resort).first?.key ?? PassHolders.me
        draft.fill(from: prefill)
        draft.suggestDiscount(store: store)
        return draft
    }
}

extension VisitDraft {
    /// Where a purchase today probably is: the park you're in or already logged. Empty when nothing says.
    static func parkToday(resort: ParkGroup, book: SavingsBook, viewModel: WaitTimesViewModel) -> String {
        let near = PassPark.nearest(to: LocationService.shared.userCoordinate, in: viewModel.parksByGroup[resort] ?? [], resort: resort)?.name
        let logged = book.visits.filter { $0.resort == resort.rawValue && Calendar.current.isDateInToday($0.date) }
            .max { $0.date < $1.date }?.park
        return ParkSuggestion.pick(near: near, lastLoggedToday: logged, focused: nil, reserved: nil, lastVisited: nil) ?? ""
    }
}

extension PurchaseDraft {
    /// Fills in the usual rate for this pass and place, unless you've picked one yourself.
    mutating func suggestDiscount(store: SavingsStore) {
        guard let group = ParkGroup(rawValue: resort) else { return }
        tierRaw = store.book.pass(resort: resort, holder: holder, on: date)?.tierRaw ?? ""
        if isSuggestedRate { rate = suggestion(group).rate }
    }

    func suggestion(_ resort: ParkGroup) -> DiscountSuggestion {
        DiscountRules.suggestion(resort: resort, tierRaw: tierRaw, category: category, location: location, park: park, date: date)
    }
}

private struct PurchaseForm: View {
    @State var draft: PurchaseDraft
    let action: LogAction
    let editing: PurchaseLog?
    let onDone: () -> Void

    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared

    @State private var showMore: Bool
    @State private var showsOtherRate = false
    @State private var showsPlaces = false
    /// Expenses start without the discount fields; most never have one
    @State private var showsDiscount: Bool
    @State private var isReading = false
    @State private var receiptNote: InlineNotice?
    @State private var errorText: String?

    init(initial: PurchaseDraft, action: LogAction, editing: PurchaseLog?, onDone: @escaping () -> Void) {
        _draft = State(initialValue: initial)
        _showMore = State(initialValue: editing != nil)
        _showsDiscount = State(initialValue: action != .expense || initial.hasDiscount)
        self.action = action
        self.editing = editing
        self.onDone = onDone
    }

    private var resort: ParkGroup { ParkGroup(rawValue: draft.resort) ?? .disney }

    private var categories: [String] {
        switch action {
        case .experience: return [SpendCategory.experience, SpendCategory.specialEvent]
        case .expense:    return [SpendCategory.other, SpendCategory.tickets, resort.returnPassNames.section]
        default:          return []
        }
    }

    var body: some View {
        let result = draft.breakdown
        Form {
            amountSection
            if showsDiscount { discountSection(result) }
            placeSection
            moreSection
            if let errorText { Section { InlineNotice(text: errorText, kind: .error) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .canvasBackground()
        .navigationDestination(isPresented: $showsPlaces) {
            PlacePicker(resort: resort, category: draft.category, park: draft.park) { place in choose(place) }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActionBar(title: buttonTitle(result), enabled: draft.problem == nil, action: save)
                .accessibilityIdentifier("savePurchase")
        }
        // Typing the receipt's own figure makes it one
        .onChange(of: draft.exactDiscount) { _, _ in draft.isEstimate = false }
        .onChange(of: draft.location) { _, _ in draft.suggestDiscount(store: store) }
        .onChange(of: draft.category) { _, _ in draft.suggestDiscount(store: store) }
        .onChange(of: draft.holder) { _, _ in draft.suggestDiscount(store: store) }
        .onChange(of: draft.date) { _, _ in draft.suggestDiscount(store: store) }
    }

    // MARK: Amount

    private var amountSection: some View {
        Section {
            VStack(spacing: 10) {
                AmountField(title: amountTitle, amount: $draft.amount, isHeadline: true, autofocus: editing == nil && draft.amount == 0)
                    .accessibilityIdentifier("amountField")
                Text(amountTitle).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                if showsDiscount {
                    Picker("Amount is", selection: $draft.method) {
                        Text("After Discount").tag(DiscountEntryMethod.after)
                        Text("Before").tag(DiscountEntryMethod.before)
                        Text("From Receipt").tag(DiscountEntryMethod.exact)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("entryMethod")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
    }

    private var amountTitle: String {
        if draft.isRefund { return draft.amountIsTotal ? "Total refunded" : "Amount refunded" }
        if draft.amountIsTotal, draft.method != .before { return "Total paid, with tax and tip" }
        guard showsDiscount else { return "Amount paid" }
        switch draft.method {
        case .after, .exact: return "Price after the discount"
        case .before:        return "Price before the discount"
        }
    }

    // MARK: Discount

    private func discountSection(_ result: DiscountBreakdown) -> some View {
        Section {
            if draft.method == .exact {
                AmountField(title: "Discount on the receipt", amount: $draft.exactDiscount)
            } else {
                rateChips
                if showsOtherRate {
                    Stepper("Discount: \(Money.percent(draft.rate))", value: Binding(
                        get: { Int(truncating: (draft.rate * 100) as NSDecimalNumber) },
                        set: { setRate(Decimal($0) / 100) }), in: 0...90)
                }
            }
            if draft.amount > 0 || result.discount > 0 {
                FigureRow(title: "Before", value: Money.text(result.original))
                FigureRow(title: "Saved", value: Money.text(result.discount), valueColor: result.discount > 0 ? Theme.gain : .primary)
                FigureRow(title: draft.isRefund ? "Refunded" : "Paid", value: Money.text(result.paid), detail: extras(result), isStrong: true)
            }
            if result.discount > 0, !draft.isFromReceipt {
                Toggle(isOn: $draft.isConfirmed) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Matches my receipt")
                        Text("Off: counted as an estimate").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text("Pass Discount")
                Spacer()
                if result.discount > 0 { CertaintyLabel(isConfirmed: draft.basis == .confirmed) }
            }
        } footer: {
            if draft.method != .exact { Text(discountNote) }
        }
    }

    private var discountNote: String {
        if draft.isSuggestedRate { return "Suggested: \(draft.suggestion(resort).reason)." }
        if !draft.hasDiscount { return "No discount counted." }
        return editing != nil && draft.basis == .suggested ? "Worked out when this was logged." : "You set this discount."
    }

    private var rateChips: some View {
        let suggested = draft.suggestion(resort).rate
        let rates = Set([0, Decimal(10) / 100, Decimal(15) / 100, Decimal(20) / 100, suggested, draft.rate]).sorted()
        return ChipRow {
            ForEach(rates, id: \.self) { rate in
                ChoiceChip(title: rate == 0 ? "None" : Money.percent(rate), isSelected: draft.rate == rate) { setRate(rate) }
            }
            ChoiceChip(title: "Other", isSelected: showsOtherRate) { withAnimation { showsOtherRate.toggle() } }
        }
    }

    private func setRate(_ rate: Decimal) {
        draft.rate = rate
        draft.isSuggestedRate = false
        draft.isConfirmed = false
    }

    private func extras(_ result: DiscountBreakdown) -> String? {
        let parts = [(result.tax, "tax"), (result.tip, "tip"), (result.ineligible, "other items")].filter { $0.0 > 0 }
        return parts.isEmpty ? nil : "With " + parts.map { "\(Money.text($0.0)) \($0.1)" }.joined(separator: ", ")
    }

    // MARK: Place

    private var placeSection: some View {
        Section {
            if !categories.isEmpty {
                Picker("Type", selection: $draft.category) { ForEach(categories, id: \.self) { Text($0).tag($0) } }
            }
            if PlaceCatalog.hasPlaces(draft.category) {
                // Not a NavigationLink: with the keypad up, coming back brings it up again over the Save button
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    showsPlaces = true
                } label: {
                    LabeledContent("Place") {
                        HStack(spacing: 8) {
                            Text(draft.location.isEmpty ? "Optional" : draft.location)
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("choosePlace")
                let quick = quickPlaces
                if !quick.isEmpty {
                    ChipRow {
                        ForEach(quick) { place in
                            ChoiceChip(title: place.name, symbol: prefs.isFavorite(place) ? "star.fill" : "clock", isSelected: draft.location == place.name) { choose(place) }
                        }
                    }
                }
            } else {
                TextField("What was it? (optional)", text: $draft.location)
            }
        }
    }

    /// Favorites, then where you've bought lately
    private var quickPlaces: [PlaceKey] {
        let favorites = prefs.favorites(resort: draft.resort, category: draft.category)
        let recent = store.book.recentPurchases(resort: draft.resort, category: draft.category)
            .filter { $0.title != $0.category }
            .map { PlaceKey(resort: $0.resort, category: $0.category, park: $0.park, name: $0.title) }
        var seen = Set<String>()
        return Array((favorites + recent).filter { seen.insert($0.name).inserted }.prefix(8))
    }

    private func choose(_ place: PlaceKey) {
        draft.location = place.name
        if draft.category != SpendCategory.hotel, !place.park.isEmpty { draft.park = place.park }
    }

    // MARK: More

    private var moreSection: some View {
        Section {
            DisclosureGroup("Tax, tip, date and more", isExpanded: $showMore) {
                if !showsDiscount { Button("Add a Discount") { withAnimation { showsDiscount = true } } }
                AmountField(title: "Tax", amount: $draft.tax)
                AmountField(title: "Tip", amount: $draft.tip)
                AmountField(title: "Items without a discount", amount: $draft.ineligible)
                if draft.method != .before { Toggle("Amount above includes these", isOn: $draft.amountIsTotal) }
                LogDetailsSection(resort: resort, park: $draft.park, holder: $draft.holder, date: $draft.date, memo: $draft.memo)
                Toggle("This is a refund", isOn: $draft.isRefund)
                ReceiptField(data: $draft.receipt) { image in Task { await read(image) } }
                if isReading { HStack { ThinkingOrb(size: 20); Text("Reading the receipt…").foregroundStyle(.secondary) } }
                if let receiptNote { receiptNote }
            }
            .accessibilityIdentifier("moreDetails")
        }
    }

    /// Fills in only what you haven't typed
    @MainActor
    private func read(_ image: UIImage) async {
        receiptNote = nil
        isReading = true
        let figures = await ReceiptScanner.read(image)
        isReading = false
        guard !figures.isEmpty else {
            receiptNote = InlineNotice(text: "No amounts could be read. The photo is attached; type the amounts yourself.")
            return
        }
        if draft.tax == 0, let tax = figures.tax { draft.tax = tax }
        if draft.tip == 0, let tip = figures.tip { draft.tip = tip }
        if draft.amount == 0, let total = figures.total {
            draft.amount = total
            draft.amountIsTotal = true
            if draft.method == .before { draft.method = .after }
        }
        if draft.exactDiscount == 0, let discount = figures.discount {
            showsDiscount = true
            draft.method = .exact
            draft.exactDiscount = discount
            draft.isEstimate = false
        }
        receiptNote = InlineNotice(text: "Filled in from the photo. Check the amounts before saving.", kind: .warning)
    }

    // MARK: Save

    private func buttonTitle(_ result: DiscountBreakdown) -> String {
        if let problem = draft.problem { return problem }
        if editing != nil { return "Save Changes" }
        return draft.isRefund ? "Save Refund of \(Money.text(result.paid))" : "Save \(Money.text(result.paid))"
    }

    private func save() {
        errorText = nil
        let context = context
        let result = draft.breakdown
        do {
            if let editing {
                let before = PurchaseSnapshot(editing)
                try ActivityLogger.updatePurchase(editing, with: draft, in: context)
                LogCenter.shared.didSave("Purchase updated", detail: detail) {
                    before.restore(editing)
                    try RecordSaving.save(context)
                }
            } else {
                let model = try ActivityLogger.savePurchase(draft, in: context)
                let amount = Money.text(result.paid)
                let title = draft.isRefund ? "\(amount) refund logged"
                    : result.discount > 0 ? "\(amount) logged · saved \(Money.text(result.discount))" : "\(amount) logged"
                LogCenter.shared.didSave(title, detail: detail, again: action) { try ActivityLogger.remove([model], in: context) }
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private var detail: String {
        [draft.location.isEmpty ? draft.category : draft.location, draft.park].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension PlaceCatalog {
    /// Categories with a list of places to pick from
    static func hasPlaces(_ category: String) -> Bool {
        [SpendCategory.food, SpendCategory.merchandise, SpendCategory.hotel].contains(category)
    }
}
