import SwiftUI

/// What a pass discount works out to, before tax. Tax, tip and full-price items are typed apart so
/// they never change the discount, and Log Purchase opens the normal form for a last look.
struct PocketCalculatorView: View {
    /// Opened from a place: starts there
    var place: PocketPlace? = nil
    var resort: ParkGroup? = nil
    @Environment(AppState.self) private var appState

    var body: some View {
        PocketReader { book in
            PocketCalculatorForm(passes: book.passes, start: place, startResort: resort ?? appState.selectedResort)
        }
        .navigationTitle("Discount Calculator")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
    }
}

private struct PocketCalculatorForm: View {
    let passes: [PocketPassCard]
    @State private var resort: ParkGroup
    @State private var place: PocketPlace?
    @State private var holder = PassHolders.me
    @State private var category: String
    @State private var subtotal = ""
    /// nil follows the pass; a number stays put when the resort or category changes
    @State private var preset: Int?
    @State private var usesCustom = false
    @State private var custom = ""
    @State private var excluded = ""
    @State private var tax = ""
    @State private var tip = ""
    @State private var draft: PocketDraft?
    @FocusState private var focus: Field?

    private enum Field { case subtotal, custom, excluded, tax, tip }
    private static let presets = [10, 15, 20]

    init(passes: [PocketPassCard], start: PocketPlace?, startResort: ParkGroup) {
        self.passes = passes
        _resort = State(initialValue: startResort)
        _place = State(initialValue: start)
        _category = State(initialValue: start?.category ?? "Merchandise")
    }

    private var cards: [PocketPassCard] { passes.filter { $0.resort == resort } }
    private var card: PocketPassCard? { cards.first { $0.holder == holder } ?? cards.first }
    private var rates: PocketRates { card?.tier.rates ?? .none }
    /// What this pass gets at the place the calculator was opened from
    private var offer: PocketOffer? {
        guard let place, let card else { return nil }
        return PocketCatalog.offer(at: place, resort: resort, tier: card.tier)
    }
    private var standard: Int { offer?.percent ?? PocketMath.percent(rates.rate(category)) }

    /// nil = nothing to work with yet
    private var percent: Decimal? {
        if usesCustom { return PocketMath.amount(custom) }
        return Decimal(preset ?? standard)
    }

    private func optional(_ text: String) -> Decimal? { text.isEmpty ? 0 : PocketMath.amount(text) }

    private var quote: PocketQuote? {
        guard let subtotal = PocketMath.amount(subtotal), let percent, percent > 0,
              let excluded = optional(excluded), let tax = optional(tax), let tip = optional(tip) else { return nil }
        return PocketMath.quote(subtotal: subtotal, percent: percent, excluded: excluded, tax: tax, tip: tip)
    }

    /// Why there's no answer, once something has been typed
    private var problem: String? {
        if !subtotal.isEmpty, PocketMath.amount(subtotal) == nil { return "The eligible subtotal isn't an amount. Try 79.99." }
        for (name, text) in [("Full-price items", excluded), ("Tax", tax), ("Tip", tip)] where optional(text) == nil {
            return "\(name) isn't an amount. Leave it empty if there isn't any."
        }
        if usesCustom, !custom.isEmpty {
            guard let value = PocketMath.amount(custom), value > 0, value <= 100 else { return "A discount is between 0 and 100 percent." }
        }
        if !usesCustom, preset == nil, standard == 0 { return noRate }
        return nil
    }

    private var noRate: String {
        guard let card else { return "No pass is set up for \(resort.shortName). Pick a percent from the sign or your receipt." }
        if let offer { return "\(offer.note.isEmpty ? "No discount expected here" : offer.note). Pick a percent only if the sign or your receipt shows one." }
        return "No standard \(category == "Food" ? "food" : "merchandise") discount is on file for \(card.tier.name). Pick a percent only if the sign or your receipt shows one."
    }

    var body: some View {
        let quote = quote
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                purchasePicker
                VStack(alignment: .leading, spacing: 12) {
                    amountField("Eligible subtotal", text: $subtotal, field: .subtotal, big: true)
                    percents
                }
                .pocketCard()
                result(quote)
                PocketFoldingSection(title: "Tax, Tip & Full-Price Items", key: "calculatorExtras") {
                    VStack(spacing: 12) {
                        amountField("Full-price items", text: $excluded, field: .excluded)
                        amountField("Tax", text: $tax, field: .tax)
                        amountField("Tip", text: $tip, field: .tip)
                        Text(PocketFormText.extras)
                            .font(.footnote).pocketQuiet().frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .pocketCard()
                }
                NavigationLink { TipCalculatorView() } label: {
                    Label("Tip Calculator", systemImage: "divide.circle").frame(minHeight: 44)
                }
            }
            .padding(Theme.Space.gutter)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if let quote { BottomActionBar(title: "Log Purchase") { log(quote) } }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .pocketDraftSheet(item: $draft)
        .onAppear { if subtotal.isEmpty { focus = .subtotal } }
    }

    // MARK: Pieces

    @ViewBuilder private var purchasePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let place {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.headline)
                        Text(place.eligible ? "Pass discount expected here" : "Not listed as giving the pass discount")
                            .font(.caption).pocketQuiet()
                    }
                    Spacer()
                    Button("Clear", systemImage: "xmark.circle.fill") { self.place = nil }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                }
            }
            Picker("Resort", selection: $resort) {
                ForEach(ParkGroup.allCases) { Text($0.shortName).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(place != nil)
            Picker("Buying", selection: $category) {
                Text("Merchandise").tag("Merchandise")
                Text("Food").tag("Food")
            }
            .pickerStyle(.segmented)
            .disabled(place != nil)
            if cards.count > 1 {
                Picker("Whose pass", selection: $holder) {
                    ForEach(cards) { Text("\($0.holderName), \($0.tier.name)").tag($0.holder) }
                }
            }
        }
        .pocketCard()
        .onChange(of: resort) { _, _ in
            if !cards.contains(where: { $0.holder == holder }) { holder = cards.first?.holder ?? PassHolders.me }
        }
    }

    private var percents: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(standard > 0 ? offer.map(\.note).flatMap { $0.isEmpty ? nil : $0 } ?? "\(card?.tier.name ?? "Your pass") gets \(standard)% here, before tax" : noRate)
                .font(.footnote)
                .pocketQuiet()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { percentButtons }
                VStack(alignment: .leading, spacing: 8) { percentButtons }
            }
            if usesCustom {
                HStack {
                    TextField("Percent", text: $custom)
                        .keyboardType(.decimalPad)
                        .focused($focus, equals: .custom)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                    Text("%")
                }
                .padding(12)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                Text(PocketFormText.customRate)
                    .font(.footnote).pocketQuiet()
            }
        }
    }

    @ViewBuilder private var percentButtons: some View {
        // The pass's own rate when it isn't one of the presets (5%, 30%)
        ForEach(Set(Self.presets + (standard > 0 ? [standard] : [])).sorted(), id: \.self) { value in
            let isOn = !usesCustom && (preset ?? standard) == value
            percentButton("\(value)%", isOn: isOn, isStandard: value == standard) {
                usesCustom = false
                preset = value
            }
        }
        percentButton("Custom", isOn: usesCustom, isStandard: false) {
            usesCustom = true
            focus = .custom
        }
    }

    private func percentButton(_ title: String, isOn: Bool, isStandard: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                if isStandard { Image(systemName: "checkmark.seal.fill").font(.caption) }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isOn ? AnyShapeStyle(Theme.navy) : AnyShapeStyle(Theme.raised), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isStandard ? "\(title), your pass's rate" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func amountField(_ title: String, text: Binding<String>, field: Field, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                Text("$").pocketQuiet()
                TextField(PocketMath.typed(0 as Decimal), text: text)
                    .keyboardType(.decimalPad)
                    .focused($focus, equals: field)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("calculator-\(title)")
            }
            .font(.system(big ? .largeTitle : .title3, design: .rounded).weight(.bold))
            .monospacedDigit()
            .padding(12)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
        }
    }

    @ViewBuilder private func result(_ quote: PocketQuote?) -> some View {
        if let quote {
            VStack(alignment: .leading, spacing: 10) {
                Text("You save").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                // Typed just now on this screen, so it isn't hidden with Hide Amounts
                Text(PocketMath.money(quote.saved))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(Theme.gold)
                    .contentTransition(.numericText())
                line("You pay before tax", quote.paid, strong: true)
                if quote.extras > 0 {
                    if quote.excluded > 0 { line("Full-price items", quote.excluded) }
                    if quote.tax > 0 { line("Tax", quote.tax) }
                    if quote.tip > 0 { line("Tip", quote.tip) }
                    line("Total", quote.total, strong: true)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Theme.navy, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .animation(.snappy, value: quote)
            .accessibilityElement(children: .combine)
        } else if let problem {
            Label(problem, systemImage: "info.circle").font(.subheadline).pocketQuiet()
        }
    }

    private func line(_ label: String, _ amount: Decimal, strong: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(PocketMath.money(amount)).monospacedDigit()
        }
        .font(strong ? .headline : .subheadline)
    }

    private func log(_ quote: PocketQuote) {
        focus = nil
        draft = .purchase(.quote(quote, resort: resort, category: category, rates: rates, holder: card?.holder ?? PassHolders.me,
                                 place: place?.name ?? "", placeEligible: place?.eligible ?? true))
    }
}
