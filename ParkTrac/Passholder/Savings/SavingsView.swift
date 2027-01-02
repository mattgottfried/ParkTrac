import SwiftUI

/// The Savings tab: for each pass, whether you've gotten back what you paid. What that's made of
/// and the charts are on their own screens.
struct SavingsView: View {
    @Environment(AppState.self) private var appState
    private let store = SavingsStore.shared

    @State private var filters = SavingsSelection()
    @State private var answers: [PassAnswer] = []
    /// For a day, a trip or custom dates, and for entries with no pass
    @State private var total = SavingsSummary()
    @State private var showsDates = false

    /// Always the resort you're in; the period and person are picked here
    private var selection: SavingsSelection {
        var value = filters
        value.resort = appState.selectedResort
        return value
    }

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
                    SavingsFilters(selection: $filters, resort: appState.selectedResort, showsDates: $showsDates)
                    content(query)
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.section)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Savings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: AppRoute.passes) { Label("Passes", systemImage: "wallet.pass.fill") }
                        .accessibilityIdentifier("openPasses")
                }
            }
            .appDestinations()
            .onChange(of: Inputs(book: store.book, query: query), initial: true) { _, new in
                answers = PassAnswer.all(book: new.book, query: new.query)
                total = new.book.summary(new.query)
            }
        }
        .sheet(isPresented: $showsDates) { CustomDatesSheet(selection: $filters) }
        .onChange(of: appState.selectedResort) { _, _ in filters.pastPassId = nil }
    }

    @ViewBuilder
    private func content(_ query: SavingsQuery) -> some View {
        let here = store.book.only(appState.selectedResort)
        if !store.isLoaded {
            ThinkingOrb(size: 44).padding(.top, 60)
        } else if here.passes.isEmpty && here.visits.isEmpty && here.purchases.isEmpty {
            SavingsEmptyState(resort: appState.selectedResort)
        } else {
            if answers.isEmpty {
                card(eyebrow: "\(appState.selectedResort.shortName) · \(periodName)", summary: total, query: query)
                    .accessibilityIdentifier("savingsHero")
            } else {
                ForEach(answers) { answer in
                    card(eyebrow: eyebrow(answer), summary: answer.summary, query: answer.query)
                        .accessibilityIdentifier(answer.id == answers.first?.id ? "savingsHero" : "savingsHero-\(answer.holder)")
                    MissingPriceCard(passes: answer.summary.passesMissingPrice)
                }
            }
            if here.passes.isEmpty { addPassCard }
            links(query)
        }
    }

    private func card(eyebrow: String, summary: SavingsSummary, query: SavingsQuery) -> some View {
        NavigationLink(value: AppRoute.savingsBreakdown(query, title: eyebrow)) {
            SavingsHero(eyebrow: eyebrow, summary: summary)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows where it came from")
    }

    private func eyebrow(_ answer: PassAnswer) -> String {
        var parts = [store.name(for: answer.holder), "\(appState.selectedResort.shortName) \(answer.tierName)".trimmingCharacters(in: .whitespaces)]
        switch answer.query.scope {
        case .lifetime: parts.append("Lifetime")
        case .pastYears: if let end = answer.summary.passes.first?.end { parts.append("Ended \(end.formatted(.dateTime.month(.abbreviated).year()))") }
        default: break
        }
        return parts.joined(separator: " · ")
    }

    private var periodName: String {
        guard selection.period == .custom else { return selection.period.rawValue }
        return "\(selection.customStart.formatted(date: .abbreviated, time: .omitted)) – \(selection.customEnd.formatted(date: .abbreviated, time: .omitted))"
    }

    private var addPassCard: some View {
        EmptyStateCard(title: "Add your \(appState.selectedResort.tabName) pass", detail: "Pick your pass and what it cost to see when it pays for itself.",
                       symbol: "wallet.pass.fill", action: (label: "Add Pass", run: { DeepLinkRouter.shared.savingsPath.append(.passes) }))
    }

    // MARK: Links

    private func links(_ query: SavingsQuery) -> some View {
        VStack(spacing: 0) {
            link("Where It Came From", "Tickets, parking and discounts", "list.bullet.rectangle.fill",
                 .savingsBreakdown(query, title: "\(appState.selectedResort.shortName) · \(periodName)"))
                .accessibilityIdentifier("openBreakdown")
            Divider().padding(.leading, 52)
            link("Charts", "Over time, by month and by pass year", "chart.bar.fill",
                 .savingsCharts(query, title: "\(appState.selectedResort.shortName) · \(periodName)"))
                .accessibilityIdentifier("openSavingsCharts")
            Divider().padding(.leading, 52)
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
    let resort: ParkGroup

    var body: some View {
        VStack(spacing: 16) {
            SavingsHero(eyebrow: "\(resort.shortName) pass savings", summary: SavingsSummary(), plainCaption: "Add a pass or log a visit to get started")
            EmptyStateCard(title: "Add your \(resort.tabName) pass", detail: "Its price is what everything is measured against.",
                           symbol: "wallet.pass.fill", action: (label: "Add Pass", run: { DeepLinkRouter.shared.savingsPath.append(.passes) }))
            EmptyStateCard(title: "Log a visit", detail: "The ticket and parking you didn't pay for are filled in for you.",
                           symbol: LogAction.visit.symbol, action: (label: "Log a Visit", run: { LogCenter.shared.open(.visit) }))
        }
    }
}

// MARK: - Filters

private struct SavingsFilters: View {
    @Binding var selection: SavingsSelection
    let resort: ParkGroup
    @Binding var showsDates: Bool
    private let store = SavingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipRow {
                periodMenu
            }
        }
        .padding(.top, 4)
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
        store.book.closedPasses(SavingsQuery(resorts: [resort.rawValue], holders: selection.holder.map { [$0] }))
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
