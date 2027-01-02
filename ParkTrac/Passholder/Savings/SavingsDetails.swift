import SwiftUI

/// Picks whose numbers a details screen shows. Only offered when it was opened for everyone.
private struct PeopleChips: View {
    @Binding var holder: String?
    private let store = SavingsStore.shared

    var body: some View {
        ChipRow {
            ChoiceChip(title: "Household", symbol: "person.2.fill", isSelected: holder == nil) { holder = nil }
            ForEach(store.people) { person in
                ChoiceChip(title: person.name, symbol: "person.fill", isSelected: holder == person.key) { holder = person.key }
            }
        }
    }
}

private extension SavingsQuery {
    func only(_ holder: String?) -> SavingsQuery {
        guard let holder else { return self }
        var query = self
        query.holders = [holder]
        return query
    }

    /// One closed pass year belongs to one person, so there's nobody else to pick
    var canPickPeople: Bool {
        if case .pastYears(let id) = scope, id != nil { return false }
        return holders == nil && SavingsStore.shared.people.count > 1
    }
}

private struct DetailsInputs: Equatable {
    let book: SavingsBook
    let query: SavingsQuery
}

/// What came back, from what, set against what was paid.
struct SavingsBreakdownView: View {
    let query: SavingsQuery
    let title: String
    private let store = SavingsStore.shared
    @State private var holder: String?
    @State private var summary = SavingsSummary()

    var body: some View {
        let shown = query.only(holder)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if query.canPickPeople { PeopleChips(holder: $holder) }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                breakdown(shown)
                insights
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 12)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Where It Came From")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: DetailsInputs(book: store.book, query: shown), initial: true) { _, new in
            summary = new.book.summary(new.query)
        }
    }

    private func breakdown(_ query: SavingsQuery) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Gotten Back") {
                NavigationLink("How It Works", value: AppRoute.howItWorks)
            }
            if query.includeAdmission { part(.admission, summary.estimatedAdmission, "Tickets you didn't have to buy", query) }
            part(.parking, summary.estimatedParking, "Parking your pass covered", query)
            part(.confirmed, summary.confirmedDiscounts, "On your receipts", query, isConfirmed: true)
            if summary.estimatedDiscounts != 0 { part(.estimatedDiscounts, summary.estimatedDiscounts, "From your pass's usual rate", query) }
            Divider()
            NavigationLink(value: AppRoute.valueLines(query, .total)) {
                HStack {
                    FigureRow(title: "Gotten Back", value: Money.text(summary.totalValue), detail: "See every entry", isStrong: true)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("allValueLines")
            if let cost = summary.passCost, let net = summary.netValue {
                if summary.valueWithoutPass != 0 {
                    FigureRow(title: "Without a Pass", value: Money.text(-summary.valueWithoutPass), detail: "No pass here to set it against")
                }
                FigureRow(title: summary.passes.count == 1 ? "You Paid" : "You Paid for \(summary.passes.count) Passes", value: Money.text(-cost))
                FigureRow(title: net >= 0 ? "Ahead" : "Still to Go", value: Money.text(net >= 0 ? net : -net),
                          valueColor: net >= 0 ? Theme.gain : .primary, isStrong: true)
            } else if !summary.passes.isEmpty {
                Text("Add what each pass cost to see if it's paid off.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Pass prices aren't taken off here, because a pass covers a whole year.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .cardStyle()
    }

    private func part(_ part: ValuePart, _ amount: Decimal, _ detail: String, _ query: SavingsQuery, isConfirmed: Bool = false) -> some View {
        NavigationLink(value: AppRoute.valueLines(query, part)) {
            HStack {
                SideBySide {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(part.title).font(.subheadline)
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                        CertaintyLabel(isConfirmed: isConfirmed)
                    }
                } trailing: {
                    Text(Money.text(amount)).figureFont(17, weight: .semibold).monospacedDigit().oneLineFigure()
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var insights: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("At a Glance")
            FigureRow(title: "Visits", value: "\(summary.visits)", detail: "Two parks in a day is one visit")
            if let value = summary.costPerVisit { FigureRow(title: "Cost per Visit", value: Money.text(value), detail: "Pass price ÷ visits") }
            if let date = summary.breakEvenDate {
                FigureRow(title: "Paid Off", value: date.formatted(date: .abbreviated, time: .omitted))
            } else if let visits = summary.visitsToBreakEven {
                FigureRow(title: "To Break Even", value: "\(visits) visit\(visits == 1 ? "" : "s")", detail: "At your average so far")
            }
            if let projected = summary.projectedAnnual, let cost = summary.passCost {
                let end = projected - cost
                FigureRow(title: "On Pace to Finish", value: "\(Money.headline(abs(end))) \(end >= 0 ? "ahead" : "short")",
                          detail: "After a full year, if you keep this up")
            }
            if let days = summary.nextExpiry.flatMap({ Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: $0).day }) {
                FigureRow(title: "Until Renewal", value: days == 0 ? "Today" : "\(days) day\(days == 1 ? "" : "s")")
            }
            FigureRow(title: "Spent", value: Money.text(summary.spent), detail: "Everything you've logged buying, after discounts")
        }
        .cardStyle()
    }
}

/// The same numbers drawn: over time, by month, by category and by pass year.
struct SavingsChartsView: View {
    let query: SavingsQuery
    let title: String
    private let store = SavingsStore.shared
    @State private var holder: String?
    @State private var figures = SavingsFigures()

    var body: some View {
        let shown = query.only(holder)
        let summary = figures.summary
        let categories = SavingsCategory.allCases.compactMap { c -> AmountBars.Row? in
            guard let amount = summary.byCategory[c], amount != 0 else { return nil }
            return AmountBars.Row(name: c.rawValue, amount: amount, route: .valueLines(shown, .category(c)))
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if query.canPickPeople { PeopleChips(holder: $holder) }
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if figures.cumulative.count < 2, figures.months.count < 2, categories.count < 2, figures.years.count < 2 {
                    EmptyStateCard(title: "Nothing to chart yet", detail: "Charts show once there are a few visits or purchases to compare.",
                                   symbol: "chart.bar.fill")
                }
                if figures.cumulative.count >= 2 { CumulativeChart(points: figures.cumulative, passCost: summary.valueWithoutPass == 0 ? summary.passCost : nil) }
                if figures.years.count >= 2 {
                    PassYearBars(years: figures.years, showsHolder: Set(figures.years.map(\.pass.holder)).count > 1)
                }
                if figures.months.count >= 2 {
                    MonthlyChart(months: figures.months, measure: .value)
                    MonthlyChart(months: figures.months, measure: .visits)
                }
                if categories.count >= 2 { AmountBars(title: "By Category", rows: categories) }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 12)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: DetailsInputs(book: store.book, query: shown), initial: true) { _, new in
            figures = SavingsFigures(book: new.book, query: new.query)
        }
    }
}
