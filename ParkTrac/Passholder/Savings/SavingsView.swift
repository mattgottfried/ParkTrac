import SwiftUI

/// The Savings tab: what your passes have been worth, and every record behind it.
struct SavingsView: View {
    @Environment(AppState.self) private var appState
    private let store = SavingsStore.shared

    @State private var selection = SavingsSelection()
    @State private var figures = SavingsFigures()
    @State private var showsDates = false
    @State private var didStart = false

    private struct Inputs: Equatable {
        let book: SavingsBook
        let query: SavingsQuery
    }

    var body: some View {
        @Bindable var router = DeepLinkRouter.shared
        NavigationStack(path: $router.savingsPath) {
            let query = selection.query(trip: selection.period == .trip ? store.currentTrip(resort: selection.resort) : nil)
            ScrollView {
                VStack(spacing: 16) {
                    SavingsFilters(selection: $selection, showsDates: $showsDates)
                    content(query)
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.section)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Savings")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: AppRoute.passes) { Label("Passes", systemImage: "wallet.pass.fill") }
                        .accessibilityIdentifier("openPasses")
                }
                ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
            }
            .appDestinations()
            .onChange(of: Inputs(book: store.book, query: query), initial: true) { _, new in
                figures = SavingsFigures(book: new.book, query: new.query)
            }
        }
        .sheet(isPresented: $showsDates) { CustomDatesSheet(selection: $selection) }
        .onAppear {
            guard !didStart else { return }
            didStart = true
            // One resort's passes: start there. Several: start with everything.
            let resorts = Set(store.book.currentPasses().map(\.resort))
            if resorts.count == 1 { selection.resort = resorts.first.flatMap(ParkGroup.init(rawValue:)) }
        }
    }

    @ViewBuilder
    private func content(_ query: SavingsQuery) -> some View {
        let summary = figures.summary
        if !store.isLoaded {
            ThinkingOrb(size: 44).padding(.top, 60)
        } else if store.book.passes.isEmpty && store.book.visits.isEmpty && store.book.purchases.isEmpty {
            SavingsEmptyState()
        } else {
            NavigationLink(value: AppRoute.valueLines(query, .total)) {
                SavingsHero(eyebrow: eyebrow, summary: summary)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every entry in this total")
            .accessibilityIdentifier("savingsHero")

            MissingPriceCard(passes: summary.passesMissingPrice)
            if store.book.passes.isEmpty { addPassCard }

            breakdown(summary, query)
            insights(summary)

            if figures.cumulative.count >= 2 { CumulativeChart(points: figures.cumulative, passCost: summary.valueWithoutPass == 0 ? summary.passCost : nil) }
            if figures.months.count >= 2 {
                MonthlyChart(months: figures.months, measure: .value)
                MonthlyChart(months: figures.months, measure: .visits)
            }
            let categories = SavingsCategory.allCases.compactMap { c -> AmountBars.Row? in
                guard let amount = summary.byCategory[c], amount != 0 else { return nil }
                return AmountBars.Row(name: c.rawValue, amount: amount, route: .valueLines(query, .category(c)))
            }
            if categories.count >= 2 { AmountBars(title: "By Category", rows: categories) }
            if summary.byResort.count >= 2 {
                AmountBars(title: "By Resort", rows: ParkGroup.allCases.compactMap { r -> AmountBars.Row? in
                    summary.byResort[r.rawValue].map { AmountBars.Row(name: r.shortName, amount: $0, route: .valueLines(query, .resort(r.rawValue))) }
                })
            }
            if figures.years.count >= 2 {
                PassYearBars(years: figures.years, showsHolder: Set(figures.years.map(\.pass.holder)).count > 1)
            }
            links(query)
        }
    }

    private var eyebrow: String {
        let who = selection.holder.map(store.name) ?? (store.people.count > 1 ? "Household" : nil)
        var period = selection.period.rawValue
        if selection.period == .custom {
            period = "\(selection.customStart.formatted(date: .abbreviated, time: .omitted)) – \(selection.customEnd.formatted(date: .abbreviated, time: .omitted))"
        }
        return [who, selection.resort?.shortName ?? "All Resorts", period].compactMap { $0 }.joined(separator: " · ")
    }

    private var addPassCard: some View {
        EmptyStateCard(title: "Add your annual pass", detail: "Pick your pass and what it cost to see when it pays for itself.",
                       symbol: "wallet.pass.fill", action: (label: "Add Pass", run: { DeepLinkRouter.shared.savingsPath.append(.passes) }))
    }

    // MARK: Breakdown

    private func breakdown(_ summary: SavingsSummary, _ query: SavingsQuery) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "What It's Made Of") {
                NavigationLink("How It Works", value: AppRoute.howItWorks)
            }
            part(.confirmed, summary.confirmedDiscounts, "On your receipts", query, isConfirmed: true)
            if selection.includeAdmission { part(.admission, summary.estimatedAdmission, "Tickets you didn't have to buy", query) }
            part(.parking, summary.estimatedParking, "Parking your pass covered", query)
            if summary.estimatedDiscounts != 0 { part(.estimatedDiscounts, summary.estimatedDiscounts, "From your pass's usual rate", query) }
            Divider()
            FigureRow(title: "Total Pass Value", value: Money.text(summary.totalValue), isStrong: true)
            if let cost = summary.passCost, let net = summary.netValue {
                if summary.valueWithoutPass != 0 {
                    FigureRow(title: "Without a Pass", value: Money.text(-summary.valueWithoutPass), detail: "No pass here to set it against")
                }
                FigureRow(title: summary.passes.count == 1 ? "Pass Cost" : "Cost of \(summary.passes.count) Passes", value: Money.text(-cost))
                FigureRow(title: "Net Pass Value", value: Money.signed(net), detail: net >= 0 ? "Your pass has paid for itself" : "Not paid back yet",
                          valueColor: net >= 0 ? Theme.gain : .primary, isStrong: true)
            } else if summary.passes.isEmpty, selection.period != .passYear, selection.period != .lifetime {
                Text("Pass prices aren't taken off for \(selection.period == .pastYears ? "past years with no pass" : "part of a year").")
                    .font(.caption).foregroundStyle(.secondary)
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

    // MARK: Insights

    @ViewBuilder
    private func insights(_ summary: SavingsSummary) -> some View {
        let days = summary.nextExpiry.flatMap { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: $0).day }
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("At a Glance")
            FigureRow(title: "Visits", value: "\(summary.visits)", detail: "Two parks in a day is one visit")
            if let value = summary.averagePerVisit { FigureRow(title: "Average Value per Visit", value: Money.text(value)) }
            if let value = summary.costPerVisit { FigureRow(title: "Cost per Visit", value: Money.text(value), detail: "Pass price ÷ visits") }
            if let date = summary.breakEvenDate {
                FigureRow(title: "Paid for Itself", value: date.formatted(date: .abbreviated, time: .omitted))
            } else if let visits = summary.visitsToBreakEven {
                FigureRow(title: "To Break Even", value: "\(visits) visit\(visits == 1 ? "" : "s")", detail: "At your average so far")
            }
            if let projected = summary.projectedAnnual {
                FigureRow(title: "On Pace For", value: Money.headline(projected), detail: "Over a full year, if you keep this up")
            } else if selection.period == .passYear, !summary.passes.isEmpty {
                Text("A yearly projection shows after \(SavingsBook.minimumProjectionVisits) visits over \(SavingsBook.minimumProjectionDays) days.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let days { FigureRow(title: "Until Renewal", value: days == 0 ? "Today" : "\(days) day\(days == 1 ? "" : "s")") }
            FigureRow(title: "Spent", value: Money.text(summary.spent), detail: "Everything you've logged buying, after discounts")
        }
        .cardStyle()
    }

    // MARK: Links

    private func links(_ query: SavingsQuery) -> some View {
        VStack(spacing: 0) {
            link("All Activity", "Every visit, purchase and ride", "clock.arrow.circlepath", .activity(ActivityFilter(
                resorts: query.resorts ?? [], holders: query.holders ?? [])))
            Divider().padding(.leading, 52)
            link("Spending & Budget", "Today, this trip and this year", "creditcard.fill", .spending)
            Divider().padding(.leading, 52)
            link("Pass Offers", "Discounts and perks for your tier", "tag.fill", .offers)
            Divider().padding(.leading, 52)
            link("Milestones", "First visit, break-even and more", "trophy.fill", .milestones)
            Divider().padding(.leading, 52)
            link("Passholder Tools", "Calculator, calendar, search and records", "square.grid.2x2.fill", .tools(nil))
        }
        .cardStyle(padding: 6)
    }

    private func link(_ title: String, _ detail: String, _ symbol: String, _ route: AppRoute) -> some View {
        NavigationLink(value: route) { LinkRow(title: title, detail: detail, symbol: symbol) }.buttonStyle(.plain)
    }
}

/// A tappable row leading to another screen.
struct LinkRow: View {
    let title: String
    let detail: String
    let symbol: String
    var tint: Color = Theme.accent

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct SavingsEmptyState: View {
    var body: some View {
        VStack(spacing: 16) {
            SavingsHero(eyebrow: "Your pass savings", summary: SavingsSummary(), plainCaption: "Add a pass or log a visit to get started")
            EmptyStateCard(title: "Add your annual pass", detail: "Its price is what everything is measured against.",
                           symbol: "wallet.pass.fill", action: (label: "Add Pass", run: { DeepLinkRouter.shared.savingsPath.append(.passes) }))
            EmptyStateCard(title: "Log a visit", detail: "The ticket and parking you didn't pay for are filled in for you.",
                           symbol: LogAction.visit.symbol, action: (label: "Log a Visit", run: { LogCenter.shared.open(.visit) }))
        }
    }
}

// MARK: - Filters

private struct SavingsFilters: View {
    @Binding var selection: SavingsSelection
    @Binding var showsDates: Bool
    private let store = SavingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipRow {
                periodMenu
                ChoiceChip(title: "All Resorts", isSelected: selection.resort == nil) { selection.resort = nil }
                ForEach(ParkGroup.allCases) { resort in
                    ChoiceChip(title: resort.shortName, symbol: resort.systemImage, isSelected: selection.resort == resort) { selection.resort = resort }
                }
            }
            if store.people.count > 1 {
                ChipRow {
                    ChoiceChip(title: "Household", symbol: "person.2.fill", isSelected: selection.holder == nil) { selection.holder = nil }
                    ForEach(store.people) { person in
                        ChoiceChip(title: person.name, symbol: "person.fill", isSelected: selection.holder == person.key) { selection.holder = person.key }
                    }
                }
            }
        }
        .padding(.top, 4)
        .onChange(of: selection.resort) { _, _ in selection.pastPassId = nil }
        .onChange(of: selection.holder) { _, _ in selection.pastPassId = nil }
    }

    private var periodMenu: some View {
        Menu {
            Picker("Period", selection: Binding(get: { selection.period }, set: { period in
                selection.period = period
                if period == .custom { showsDates = true }
            })) {
                ForEach(SavingsPeriod.allCases) { Text($0.rawValue).tag($0) }
            }
            if selection.period == .pastYears {
                Picker("Pass Year", selection: $selection.pastPassId) {
                    Text("All Past Years").tag(String?.none)
                    ForEach(closed) { pass in
                        Text("\(ParkGroup(rawValue: pass.resort)?.shortName ?? "") \(pass.tierName), ended \((pass.end ?? .now).formatted(.dateTime.month(.abbreviated).year()))")
                            .tag(Optional(pass.id))
                    }
                }
            }
            if selection.period == .custom { Button("Change Dates…", systemImage: "calendar") { showsDates = true } }
            Toggle("Count Admission", isOn: $selection.includeAdmission)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar").font(.caption)
                Text(selection.period.rawValue).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(Theme.accentInk)
            .background(Theme.gold, in: Capsule())
        }
        .accessibilityLabel("Period: \(selection.period.rawValue)")
        .accessibilityIdentifier("savingsPeriod")
    }

    private var closed: [LedgerPass] {
        store.book.closedPasses(SavingsQuery(resorts: selection.resort.map { [$0.rawValue] }, holders: selection.holder.map { [$0] }))
    }
}

private struct CustomDatesSheet: View {
    @Binding var selection: SavingsSelection
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $selection.customStart, in: ...selection.customEnd, displayedComponents: .date)
                DatePicker("To", selection: $selection.customEnd, in: selection.customStart..., displayedComponents: .date)
            }
            .canvasBackground()
            .navigationTitle("Custom Dates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
