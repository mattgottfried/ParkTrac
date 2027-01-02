import SwiftUI
import SwiftData

/// What's been spent at the picked resort: this trip against its budget, then every purchase by day.
struct SpendingView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Query(sort: \PurchaseLog.date, order: .reverse) private var allPurchases: [PurchaseLog]

    @State private var showBudgetSheet = false
    @State private var tripService = TripService.shared

    static let snackPresets = ["Popcorn", "Churro", "Soda", "Ice Cream", "Pretzel", "Turkey Leg"]

    var body: some View {
        // Pushed on another tab's NavigationStack, so there's none here
        let resort = appState.selectedResort
        let purchases = allPurchases.filter { $0.resort == resort.rawValue && !$0.isSavingOnly && !UndoDeleteCenter.shared.isHidden($0) }
        let figures = SpendingFigures(purchases: purchases, trip: SavingsStore.shared.currentTrip(resort: resort))
        List {
            Section {
                SpendingHero(figures: figures, budget: appState.tripBudget(for: resort), pacing: pacing(spent: figures.tripTotal),
                             currency: resort.currencyCode) { showBudgetSheet = true }
                    .onPage()
                Button("Add a Purchase") { LogCenter.shared.open(.dining, prefill: LogPrefill(resort: resort.rawValue)) }
                    .buttonStyle(.wideGold)
                    .padding(.top, 14)
                    .onPage()
                snacks(resort).padding(.top, 10).onPage()
            }
            if purchases.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        CardTitle("No purchases yet")
                        Text("Add what you buy at \(resort.tabName), and it's totaled here for the trip and the year.")
                            .type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(Theme.card)
                }
            }
            if !figures.categories.isEmpty { categories(figures, currency: resort.currencyCode) }
            purchaseSection("Purchases", days: figures.tripDays, currency: resort.currencyCode)
            purchaseSection(figures.trip == nil ? "Purchases" : "Before this trip", days: figures.olderDays, currency: resort.currencyCode)
        }
        .cardList()
        .pageTitle("Spending")
        .sheet(isPresented: $showBudgetSheet) { TripBudgetSheet(resort: appState.selectedResort) }
    }

    /// Only when the Trip Planner has dates that cover the selected resort and haven't ended.
    private func pacing(spent: Double) -> BudgetPacing? {
        guard let trip = tripService.trip, trip.resorts.contains(appState.selectedResort) else { return nil }
        return BudgetPacer.pace(budget: appState.tripBudget(for: appState.selectedResort), spent: spent, today: .now, tripEnd: trip.endDate)
    }

    private func snacks(_ resort: ParkGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PageSection("Quick snack")
            ChipRow {
                ForEach(Self.snackPresets, id: \.self) { snack in
                    ChoiceChip(title: snack, isSelected: false) {
                        LogCenter.shared.open(.dining, prefill: LogPrefill(resort: resort.rawValue, location: snack))
                    }
                }
            }
            SmallPrint("Tap one and type the price.").padding(.leading, 6).padding(.bottom, 12)   // clear of the row's round corner
        }
    }

    private func categories(_ figures: SpendingFigures, currency: String) -> some View {
        Section {
            HStack(alignment: .firstTextBaseline) {
                CardTitle("Where it went")
                Text("This trip").type(15).foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
            ForEach(figures.categories) { row in
                CardRow(symbol: Self.symbol(row.name), title: row.name) {
                    Text(row.total.spendText(currency)).type(17, .semibold, .rounded).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .listRowSeparator(row.id == figures.categories.last?.id ? .hidden : .visible, edges: .bottom)
            }
        }
        .listRowBackground(Theme.card)
    }

    /// Line-skipping passes share the category list's "other" symbol, so they get their own here
    private static func symbol(_ category: String) -> String {
        let isLinePass = ParkGroup.allCases.contains { $0.returnPassNames.section == category }
        return isLinePass ? "bolt.fill" : LogAction(category: category).symbol
    }

    @ViewBuilder
    private func purchaseSection(_ title: String, days: [SpendingDay], currency: String) -> some View {
        if !days.isEmpty {
            Section {
                ForEach(days) { day in
                    HStack {
                        Text(day.title)
                        Spacer()
                        Text(day.total.spendText(currency)).monospacedDigit()
                    }
                    .type(13.5, .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .accessibilityElement(children: .combine)
                    .listRowSeparator(.hidden, edges: .bottom)
                    ForEach(day.purchases) { purchase in
                        NavigationLink(value: AppRoute.entry(RecordKeys.shared.key(purchase))) {
                            CardRow(title: purchase.note.isEmpty ? purchase.category : purchase.note,
                                    detail: purchase.note.isEmpty ? nil : purchase.category) {
                                Text(purchase.amount.spendText(currency)).type(17, .semibold, .rounded).monospacedDigit()
                            }
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                UndoDeleteCenter.shared.delete([purchase], message: "Purchase deleted", in: context)
                            }
                        }
                    }
                }
            } header: {
                PageSection(title).foregroundStyle(.primary).textCase(nil)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            }
            .listRowBackground(Theme.card)
        }
    }
}

// MARK: - Figures

private struct SpendingDay: Identifiable {
    let id: Date
    let title: String
    let total: Double
    let purchases: [PurchaseLog]
}

private struct SpendingCategory: Identifiable {
    let name: String
    let total: Double
    var id: String { name }
}

/// Everything the page shows, worked out in one pass over the resort's purchases.
private struct SpendingFigures {
    let trip: TripWindow?
    private(set) var tripTotal = 0.0
    private(set) var todayTotal = 0.0
    private(set) var yearTotal = 0.0
    /// This trip only, biggest first
    private(set) var categories: [SpendingCategory] = []
    private(set) var tripDays: [SpendingDay] = []
    private(set) var olderDays: [SpendingDay] = []

    /// `purchases`: newest first
    init(purchases: [PurchaseLog], trip: TripWindow?, now: Date = .now) {
        self.trip = trip
        let calendar = Calendar.current
        let year = calendar.component(.year, from: now)
        var byCategory: [String: Double] = [:]
        var current: [PurchaseLog] = []
        var older: [PurchaseLog] = []
        for purchase in purchases {
            let date = purchase.date
            if calendar.isDate(date, inSameDayAs: now) { todayTotal += purchase.amount }
            if calendar.component(.year, from: date) == year { yearTotal += purchase.amount }
            guard let trip, date >= trip.start else { older.append(purchase); continue }
            current.append(purchase)
            if date < trip.end {
                tripTotal += purchase.amount
                byCategory[purchase.category, default: 0] += purchase.amount
            }
        }
        categories = byCategory.filter { $0.value != 0 }
            .map { SpendingCategory(name: $0.key, total: $0.value) }
            .sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
        tripDays = Self.days(current, namesWeekday: true, now: now)
        olderDays = Self.days(older, namesWeekday: false, now: now)
    }

    private static func days(_ purchases: [PurchaseLog], namesWeekday: Bool, now: Date) -> [SpendingDay] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: purchases) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            let items = groups[day] ?? []
            let total = items.reduce(0.0) { $0 + $1.amount }
            return SpendingDay(id: day, title: title(day, namesWeekday: namesWeekday, now: now), total: total, purchases: items)
        }
    }

    /// "Today", "Friday, January 1", or "October 3, 2026" for something from another trip
    private static func title(_ day: Date, namesWeekday: Bool, now: Date) -> String {
        if Calendar.current.isDate(day, inSameDayAs: now) { return "Today" }
        return namesWeekday ? day.formatted(.dateTime.weekday(.wide).month(.wide).day()) : day.formatted(.dateTime.month(.wide).day().year())
    }
}

private extension Double {
    /// "$24.08"; `whole`: "$600" when there are no cents
    func spendText(_ currency: String, whole: Bool = false) -> String {
        let digits = whole && self == rounded() ? 0 : 2
        return formatted(.currency(code: currency).precision(.fractionLength(digits)))
    }
}

private extension TripWindow {
    /// "Dec 31 to Jan 5". `end` is the morning after the last day.
    var daysText: String {
        let last = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? start
        let first = start.formatted(.dateTime.month(.abbreviated).day())
        guard last > start else { return first }
        return "\(first) to \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

// MARK: - The trip card

private struct SpendingHero: View {
    let figures: SpendingFigures
    let budget: Double
    let pacing: BudgetPacing?
    let currency: String
    let editBudget: () -> Void

    private var heading: String { figures.trip.map { "This trip, \($0.daysText)" } ?? "This trip" }

    private var left: String {
        let rest = budget - figures.tripTotal
        if rest < 0 { return "\((-rest).spendText(currency)) over" }
        let amount = "\(rest.spendText(currency)) left"
        guard let pacing else { return amount }
        return "\(amount), \(pacing.perDay.spendText(currency)) a day for \(pacing.remainingDays) more day\(pacing.remainingDays == 1 ? "" : "s")"
    }

    private var barColor: Color {
        let used = figures.tripTotal / max(budget, 0.01)
        return used >= 1 ? Theme.loss : used >= 0.8 ? .orange : Theme.gold
    }

    var body: some View {
        HeroPanel {
            HStack(alignment: .firstTextBaseline) {
                Text(heading).type(15, .semibold).foregroundStyle(Theme.gold)
                Spacer(minLength: 8)
                if budget > 0 {
                    Button("Edit Budget", action: editBudget)
                        .type(15, .semibold)
                        .buttonStyle(TextButtonStyle(grow: 12))
                        .padding(-12)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(figures.tripTotal.spendText(currency)).type(42, .bold, .rounded).monospacedDigit()
                if budget > 0 { Text("of \(budget.spendText(currency, whole: true))").type(19).opacity(0.85) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
            if budget > 0 {
                ThinBar(fraction: figures.tripTotal / budget, fill: barColor, track: .white.opacity(0.2))
                Text(left).type(16, .semibold)
                    .foregroundStyle(figures.tripTotal > budget ? Theme.loss : .white)
                    .fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
            } else {
                Text("Set a budget to see what's left as you spend.").type(16).opacity(0.9)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: editBudget) {
                    Text("Set a Trip Budget").type(16, .semibold).foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white.opacity(0.1), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 4)
            }
            HStack {
                HeroStat(figures.todayTotal.spendText(currency), "Today")
                HeroStat(figures.yearTotal.spendText(currency), "This year, since Jan 1")
            }
        }
    }
}

// MARK: - Budget

struct TripBudgetSheet: View {
    let resort: ParkGroup
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Query private var purchases: [PurchaseLog]
    @State private var amount = ""
    @FocusState private var isTyping: Bool

    init(resort: ParkGroup) {
        self.resort = resort
        let name = resort.rawValue
        _purchases = Query(filter: #Predicate<PurchaseLog> { $0.resort == name })
    }

    private var typed: Double? { Money.parse(amount).map(Money.double).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        let trip = SavingsStore.shared.currentTrip(resort: resort)
        let spent = spent(in: trip)
        SheetPage(title: "Trip Budget", subtitle: trip.map { "\(resort.tabName), \($0.daysText)" } ?? resort.tabName, spacing: 18) {
            HStack(spacing: 4) {
                Text(currencySymbol).type(30, .bold, .rounded).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("0", text: $amount)
                    .type(38, .bold, .rounded)
                    .keyboardType(.decimalPad)
                    .focused($isTyping)
                    .accessibilityLabel("Trip budget")
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 68)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline))
            Text(meaning(spent: spent)).type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } footer: {
            Button("Save Budget") { save(typed ?? 0) }
                .buttonStyle(.wideGold)
                .disabled(typed == nil)
            if appState.tripBudget(for: resort) > 0 {
                Button { save(0) } label: {
                    Text("Remove Budget").type(16, .semibold).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            amount = Money.fieldText(Money.from(appState.tripBudget(for: resort)))
            isTyping = true
        }
    }

    private var currencySymbol: String {
        Locale.current.currency?.identifier == resort.currencyCode ? Locale.current.currencySymbol ?? "$" : "$"
    }

    private func spent(in trip: TripWindow?) -> Double {
        guard let trip else { return 0 }
        return purchases.filter { $0.date >= trip.start && $0.date < trip.end && !$0.isSavingOnly && !UndoDeleteCenter.shared.isHidden($0) }
            .reduce(0.0) { $0 + $1.amount }
    }

    private func meaning(spent: Double) -> String {
        let start = "You've spent \(spent.spendText(resort.currencyCode))"
        guard let typed else { return "\(start) this trip." }
        let rest = typed - spent
        return rest < 0 ? "\(start), so that's \((-rest).spendText(resort.currencyCode)) over."
            : "\(start), so that leaves \(rest.spendText(resort.currencyCode))."
    }

    private func save(_ budget: Double) {
        appState.setTripBudget(budget, for: resort)
        dismiss()
    }
}

/// The purchase form on its own, for screens that present it directly. New code: `LogCenter.open(_:prefill:)`.
struct AddPurchaseView: View {
    let resort: String
    /// Prefills category + note (e.g. a snack quick-add) — the amount is always left blank
    /// so the real price is typed in, never guessed.
    var prefillNote: String? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PurchaseLogView(action: .dining, prefill: LogPrefill(resort: resort, location: prefillNote), onDone: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
