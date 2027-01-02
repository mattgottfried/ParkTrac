import SwiftUI

/// What a total is made of: every entry in it, each opening the record it came from.
struct ValueLinesView: View {
    let query: SavingsQuery
    let part: ValuePart
    private let store = SavingsStore.shared

    @State private var lines: [ValueLine] = []
    @State private var total: Decimal = 0

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Money.text(total)).figureFont(34, relativeTo: .largeTitle).monospacedDigit().oneLineFigure()
                    Text("\(lines.count) \(lines.count == 1 ? "entry" : "entries")").font(.subheadline).foregroundStyle(.secondary)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary).padding(.top, 2) }
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(Dictionary(grouping: lines, by: { store.book.calendar.startOfDay(for: $0.date) }).sorted { $0.key > $1.key }, id: \.key) { day in
                Section(day.key.formatted(.dateTime.weekday(.abbreviated).month().day().year())) {
                    ForEach(day.value) { line in
                        NavigationLink(value: AppRoute.entry(line.sourceId)) { row(line) }
                    }
                }
            }
        }
        .overlay {
            if lines.isEmpty {
                ContentUnavailableView("Nothing Here Yet", systemImage: "tray", description: Text("Entries show here as you log them."))
            }
        }
        .canvasBackground()
        .navigationTitle(part.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.book, initial: true) { _, book in
            lines = book.valueLines(query, now: .now).filter(part.includes).reversed()
            total = lines.sum(\.amount)
        }
    }

    private func row(_ line: ValueLine) -> some View {
        let action = line.source == .visit ? (line.category == .parking ? LogAction.parking : .visit) : symbol(line.category)
        var detail = [line.category.rawValue, ParkGroup(rawValue: line.resort)?.shortName ?? line.resort]
        if store.people.count > 1 { detail.append(store.name(for: line.holder)) }
        return LedgerRow(symbol: action.symbol, tint: action.tint, title: line.title, detail: detail.joined(separator: " · "),
                         amount: Money.text(line.amount), amountDetail: line.certainty == .confirmed ? "Confirmed" : "Estimated",
                         amountDetailColor: line.certainty == .confirmed ? Theme.gain : .secondary)
    }

    private func symbol(_ category: SavingsCategory) -> LogAction {
        switch category {
        case .dining:                        return .dining
        case .merchandise:                   return .merchandise
        case .parking:                       return .parking
        case .hotels:                        return .hotel
        case .entertainment, .specialEvents: return .experience
        case .admission, .other:             return .saving
        }
    }

    private var note: String? {
        switch part {
        case .confirmed:          return "Discounts you marked as matching your receipt."
        case .admission:          return "Each visit keeps the ticket value it was logged with."
        case .parking:            return "Parking your pass covered, one charge per car."
        case .estimatedDiscounts: return "Worked out from your pass's usual rate. Open one and check it against the receipt to confirm it."
        default:                  return nil
        }
    }
}

/// The definitions behind every figure, in plain words.
struct HowValuesWorkView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        List {
            Section {
                definition("Confirmed Discounts", "Money taken off something you bought, that you checked against the receipt.", "checkmark.seal.fill")
                definition("Estimated Benefits", "What admission and parking would have cost, and discounts suggested for the place you picked. Real value, but not money off a receipt.", "questionmark.circle")
                definition("Total Pass Value", "Confirmed discounts plus estimated benefits.", "sum")
                definition("Net Pass Value", "Total pass value minus what the passes cost.", "plus.forwardslash.minus")
                definition("Cost Recovered", "Total pass value as a share of what the passes cost.", "chart.bar.fill")
            }
            Section("What Isn't Counted Twice") {
                Text("A second park at the same resort on the same day adds no second ticket unless you say it should.")
                Text("One car's parking counts once, however many people were in it.")
                Text("A purchase belongs to the person whose pass was used, and counts once for the household.")
            }
            Section("Rules") {
                Text("Suggested discounts come from Disney's and Universal's own lists of places, read \(PlaceDiscounts.checked). SeaWorld publishes rates but no list. Your receipt has the last word.")
                Text("Tax, tips and items that don't qualify never earn a discount.")
                Text("Every entry keeps the price, rate and pass it was logged with. Changing your pass or how you value tickets only affects what you log next.")
                Text("Without a pass price there's no net value or break-even, rather than a wrong one.")
                Text("Projections wait for \(SavingsBook.minimumProjectionVisits) visits over \(SavingsBook.minimumProjectionDays) days.")
            }
            Section {
                let resort = appState.selectedResort
                NavigationLink(value: AppRoute.admissionValue(resort)) { Label(resort.rawValue, systemImage: resort.systemImage) }
            } header: {
                Text("How Your Tickets Are Valued")
            }
        }
        .canvasBackground()
        .navigationTitle("How It Works")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func definition(_ title: String, _ text: String, _ symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// How a day's admission is valued at one resort.
struct AdmissionValueView: View {
    let resort: ParkGroup
    private var prefs: PassholderPrefs { .shared }

    private func binding<T>(_ path: WritableKeyPath<AdmissionPreference, T>) -> Binding<T> {
        Binding(get: { prefs.admissionPreference(for: resort)[keyPath: path] }, set: { value in
            var preference = prefs.admissionPreference(for: resort)
            preference[keyPath: path] = value
            prefs.setAdmissionPreference(preference, for: resort)
        })
    }
    private func amount(_ path: WritableKeyPath<AdmissionPreference, Double>) -> Binding<Decimal> {
        let number = binding(path)
        return Binding(get: { Money.from(number.wrappedValue) }, set: { number.wrappedValue = Money.double($0) })
    }

    var body: some View {
        let preference = prefs.admissionPreference(for: resort)
        Form {
            Section {
                Picker("Value a visit at", selection: binding(\.method)) {
                    choice("Single-Day Ticket", "That day's published price", .published)
                    choice("Multi-Day Ticket", "A longer ticket's price per day", .multiDay)
                    choice("My Own Amount", "What a visit is worth to you", .custom)
                    choice("Don't Count Admission", "Only discounts and parking add up", .excluded)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("Used for new visits. Visits already logged keep their value, and you can change any visit's amount when you log it.")
            }
            if preference.method == .multiDay {
                Section {
                    AmountField(title: "Ticket Price", amount: amount(\.multiDayTotal))
                    Stepper("Days: \(preference.multiDayDays)", value: binding(\.multiDayDays), in: 2...14)
                } footer: {
                    if preference.multiDayTotal > 0 {
                        Text("\(Money.text(preference.value(published: nil).amount)) a day.")
                    } else {
                        Text("Enter the ticket you'd have bought instead. Until then, the single-day price is used.")
                    }
                }
            }
            if preference.method == .custom {
                Section {
                    AmountField(title: "Value per Visit", amount: amount(\.customValue))
                } footer: {
                    if preference.customValue <= 0 { Text("Until you enter an amount, the single-day price is used.") }
                }
            }
            Section {
                Link(destination: AdmissionPricing.officialURL(resort)) { Label("Check \(resort.shortName) Ticket Prices", systemImage: "safari") }
            }
        }
        .canvasBackground()
        .navigationTitle("\(resort.shortName) Admission")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, _ detail: String, _ method: AdmissionMethod) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .tag(method)
    }
}
