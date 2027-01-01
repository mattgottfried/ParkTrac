import SwiftData
import SwiftUI

/// Passholder Tools: the blocks your layout picks, then every tool. Pushed from Stats and Settings,
/// or shown as a sheet by the day bar and links.
struct PocketToolsView: View {
    var body: some View {
        PocketReader { PocketToolsScreen(book: $0) }
            .navigationTitle("Passholder Tools")
            .navigationBarTitleDisplayMode(.inline)
            .pocketScreen()
    }
}

/// The tools over whatever's showing, with their own Done button and toasts
struct PocketToolsSheet: View {
    let route: PocketRouter.Route
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let pin = route.pin {
                    PocketPlaceView(place: pin.place, resort: pin.resort, pin: pin)
                } else if let tool = route.tool {
                    tool.screen
                } else {
                    PocketToolsView()
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .modifier(PocketSheetExtras())
        }
        .tint(PocketPalette.goldText)
        // The app's own toasts are underneath this sheet
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) { PocketToast(); UndoToast() }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.bottom, 12)
        }
    }
}

// MARK: - Screen

private struct PocketToolsScreen: View {
    let book: PocketBook
    @State private var draft: PocketDraft?
    @State private var showsCalendar = false
    @State private var showsBudget = false
    /// Same keys as the calendar, so tapping a day here opens it there
    @SceneStorage("pocketCalendarDay") private var storedDay = 0.0
    @SceneStorage("pocketCalendarMonth") private var storedMonth = 0.0
    @SceneStorage("pocketToolsPlace") private var place: String?
    @AppStorage("pocketWalletCard") private var cardId = ""
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    private var preferences: PocketPreferences { .shared }
    private var resort: ParkGroup { appState.selectedResort }
    private var hasPass: Bool { !book.passes.isEmpty }

    var body: some View {
        let sections = preferences.layout.sections(hasPass: hasPass)
        let days = book.ledger.filtered(resort: resort.rawValue).days()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                hero.id("hero")
                NavigationLink { PocketSearchView() } label: { searchField }.buttonStyle(.plain).id("search")
                if !preferences.setupDone { setup.id("setup") }
                ForEach(sections) { section in
                    PocketFoldingSection(title: section.title, key: "tools-\(section.rawValue)") { block(section, days: days) }
                        .id(section.rawValue)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("All Tools").font(Theme.display(22)).accessibilityAddTraits(.isHeader)
                    PocketGrid(minimum: 150) {
                        ForEach(PocketTool.allCases) { tool in
                            NavigationLink { tool.screen } label: { PocketToolTile(tool: tool) }
                                .buttonStyle(.jelly(ripple: Theme.accent, radius: Theme.Radius.card))
                                .accessibilityIdentifier("tool-\(tool.rawValue)")
                        }
                    }
                }
                .id("all")
            }
            .scrollTargetLayout()
            .padding(Theme.Space.gutter)
        }
        .scrollPosition(id: $place, anchor: .top)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Layout", selection: Binding(get: { preferences.layout.preset ?? .suggested(hasPass: hasPass) },
                                                        set: { preferences.choose($0) })) {
                        ForEach(PocketPreset.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    Toggle("Hide Amounts", systemImage: "eye.slash", isOn: Binding(get: { preferences.hidesAmounts }, set: { preferences.hidesAmounts = $0 }))
                    Toggle("Outdoor Contrast", systemImage: "sun.max.fill", isOn: Binding(get: { preferences.highContrast }, set: { preferences.highContrast = $0 }))
                } label: {
                    Label("Layout and Display", systemImage: "slider.horizontal.3")
                }
            }
        }
        .navigationDestination(isPresented: $showsCalendar) { PocketCalendarView() }
        .pocketDraftSheet(item: $draft)
        .sheet(isPresented: $showsBudget) { TripBudgetSheet(resort: resort) }
    }

    // MARK: Top

    private var hero: some View {
        let mine = book.passes.first { $0.resort == resort && $0.isMine } ?? book.passes.first { $0.resort == resort }
        let recovery = mine.map(book.recovery)
        let totals = recovery?.totals ?? book.ledger.filtered(resort: resort.rawValue).totals
        let hidden = preferences.hidesAmounts
        return HeroCard(eyebrow: resort.shortName, title: mine?.tier.name ?? "Your Visits",
                        figure: hidden || totals.value == 0 ? nil : pocketMoney(totals.value, whole: true),
                        figureCaption: recovery.map { $0.cost > 0 ? "back of \(pocketMoney($0.cost, whole: true)), est." : "earned, est." } ?? "in tickets and parking, est.",
                        pills: [HeroPill(value: "\(totals.visits)", label: "Visits"),
                                HeroPill(value: "\(book.ledger.filtered(resort: resort.rawValue).rides.count)", label: "Rides")]
                            + (mine.flatMap { card in
                                card.expiry.map { [HeroPill(value: "\(max(0, PocketRecovery.daysLeft(expiry: $0)))", label: "Days left")] }
                            } ?? [])) {
            HStack(spacing: 10) {
                Button { draft = .purchase(PocketPurchaseDraft(resort: resort)) } label: { HeroButtonLabel(title: "Purchase", systemImage: "cart.fill") }
                Button { draft = .visit(visitDraft) } label: { HeroButtonLabel(title: "Visit", systemImage: "ticket.fill") }
            }
            .buttonStyle(.jelly())
        }
    }

    /// Filled in from where you are or what you rode, when the app can tell
    private var visitDraft: PocketVisitDraft {
        let today = book.ledger.days()[PocketMath.day(.now)]
        let near = PocketNearPark.name(at: LocationService.shared.userCoordinate, parks: viewModel.parksByGroup[resort] ?? [])
        return PocketSuggestions.visit(today: today, resort: resort, atPark: near) ?? PocketVisitDraft(resort: resort)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
            Text("Rides, food, shops, purchases…")
            Spacer()
        }
        .pocketQuiet()
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).strokeBorder(Theme.hairline))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Search")
        .accessibilityAddTraits(.isButton)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Make It Yours").font(.headline)
            Text("Pick a layout, and check that your passes, prices and dates are in. Anything you've already set stays.")
                .font(.subheadline).pocketQuiet()
            HStack(spacing: 16) {
                NavigationLink { PocketSetupView() } label: { Text("Set Up").frame(minHeight: 30) }.buttonStyle(.borderedProminent)
                Button("Skip") { withAnimation { preferences.setupDone = true } }.frame(minHeight: 44)
            }
            .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    // MARK: Blocks

    @ViewBuilder private func block(_ section: PocketSection, days: [Date: PocketDay]) -> some View {
        switch section {
        case .today:    today(days[PocketMath.day(.now)])
        case .passes:   passes
        case .quickLog: quickLog
        case .nearby:   nearby
        case .calendar: calendar(days)
        case .records:  records
        case .planning: planning
        case .benefits: benefits
        }
    }

    @ViewBuilder private func today(_ day: PocketDay?) -> some View {
        if let day {
            PocketTotalsCard(totals: day.totals)
            PocketDayEntries(day: day, book: book, draft: $draft)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nothing logged at \(resort.shortName) today.").font(.subheadline)
                if preferences.arrivals[resort.rawValue].map(PocketMath.day) != PocketMath.day(.now) {
                    Button("I'm Here", systemImage: "figure.walk") { preferences.arrive(at: resort.rawValue) }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityHint("Starts today's bar at the top of the app")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard()
        }
    }

    @ViewBuilder private var passes: some View {
        if book.passes.isEmpty {
            PocketNoPassCard().padding(.horizontal, -Theme.Space.gutter)
        } else {
            // Edge to edge, so the next card peeks in
            PocketPassStack(cards: book.passes, recoveries: book.passes.map(book.recovery), current: $cardId)
                .padding(.horizontal, -Theme.Space.gutter)
            NavigationLink { PocketWalletView() } label: { PocketLinkLabel("Details, Benefits & Limits", symbol: "creditcard.fill") }
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var quickLog: some View {
        let frequent = PocketSuggestions.frequent(book.ledger.purchases, resort: resort.rawValue)
        if frequent.isEmpty {
            Text("Buy the same thing twice and it shows here, ready to log with last time's price.")
                .font(.subheadline).pocketQuiet().frame(maxWidth: .infinity, alignment: .leading).pocketCard()
        } else {
            PocketGrid(minimum: 150) {
                ForEach(frequent) { item in
                    Button {
                        draft = .again(book.purchases[item.last.ref])
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.last.category == "Food" ? "fork.knife" : item.last.category == "Merchandise" ? "bag.fill" : "cart.fill")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.last.place).font(.subheadline.weight(.semibold)).lineLimit(2)
                                PocketText("\(pocketMoney(item.last.amount)) · \(item.count) times").font(.caption).pocketQuiet()
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .pocketCard(padding: 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the form filled in, to check and save")
                }
            }
        }
    }

    private var nearby: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink { PocketNearbyView() } label: { PocketLinkLabel("Restaurants and Shops with a Discount", symbol: "mappin.and.ellipse") }
            Divider()
            Toggle("Show on the Wait Times map", isOn: Binding(get: { PocketPlaces.shared.showsOnMap }, set: { PocketPlaces.shared.showsOnMap = $0 }))
                .font(.subheadline.weight(.medium))
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .pocketCard(padding: 12)
    }

    private func calendar(_ days: [Date: PocketDay]) -> some View {
        let month = PocketMath.month(.now)
        return VStack(alignment: .leading, spacing: 12) {
            Text(PocketRecords.monthText(month)).font(.headline)
            PocketMonthGrid(month: month, days: days) { day in
                storedDay = day.timeIntervalSince1970
                storedMonth = month.timeIntervalSince1970
                showsCalendar = true
            }
            NavigationLink { PocketCalendarView() } label: { PocketLinkLabel("Open the Calendar", symbol: "calendar") }.buttonStyle(.plain)
        }
        .pocketCard()
    }

    private var records: some View {
        let all = PocketRecords.build(ledger: book.ledger, passes: book.passes.map { .init(name: "\($0.resort.shortName) \($0.tier.name)", value: book.recovery($0).value) })
        let best = all.filter(\.hasValue).prefix(3)
        return VStack(alignment: .leading, spacing: 0) {
            if best.isEmpty { Text("Log a visit, a purchase or a ride and your records start here.").font(.subheadline).pocketQuiet().padding(.vertical, 8) }
            ForEach(best) { PocketRecordRow(record: $0, opens: false) }
            NavigationLink { PocketRecordsView() } label: { PocketLinkLabel("All Records & Charts", symbol: "chart.bar.fill") }.buttonStyle(.plain)
        }
        .pocketCard(padding: 12)
    }

    private var planning: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(book.passes.filter { $0.resort == resort }) { card in
                let next = PocketBlockouts.upcoming(limit: 1) { card.isBlockedOut($0) }.first
                HStack {
                    Text("\(card.holderName)'s next blocked-out days")
                    Spacer()
                    Text(next?.text ?? "None on file").fontWeight(.semibold)
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
                Divider()
            }
            NavigationLink { TripPlannerView() } label: { PocketLinkLabel(TripService.shared.countdownText ?? "Plan a Trip", symbol: "airplane") }
            Divider()
            NavigationLink { CrowdCalendarView(resort: resort) } label: { PocketLinkLabel("Crowds & Blockouts", symbol: "person.3.fill") }
            if EventNightService.parkyResort(resort) != nil {
                Divider()
                NavigationLink { EventNightsView(resort: resort) } label: { PocketLinkLabel("Party & Event Nights", symbol: "moon.stars.fill") }
            }
            if book.passes.contains(where: \.hasEpic) {
                Divider()
                NavigationLink { EpicReservationsView() } label: { PocketLinkLabel("Epic Universe Reservations", symbol: "ticket.fill") }
            }
            Divider()
            Button { showsBudget = true } label: { PocketLinkLabel("Trip Budget", symbol: "dollarsign.circle") }
        }
        .buttonStyle(.plain)
        .pocketCard(padding: 12)
    }

    @ViewBuilder private var benefits: some View {
        let cards = book.passes.filter { $0.resort == resort }
        let mine = PocketBenefits.current().filter { benefit in cards.contains { benefit.isIncluded(in: $0) } }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(mine.prefix(4)) { benefit in
                Label(benefit.title, systemImage: benefit.kind.symbol).font(.subheadline).frame(minHeight: 36)
            }
            NavigationLink { PocketBenefitsView(start: resort) } label: {
                PocketLinkLabel(mine.isEmpty ? "What Passes Include" : "All \(mine.count) on Your Pass, and the Limits", symbol: "tag.fill")
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard(padding: 12)
    }
}

private struct PocketToolTile: View {
    let tool: PocketTool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IconBadge(symbol: tool.symbol, tint: Theme.accent, size: 36)
            Text(tool.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(tool.detail).font(.caption).pocketQuiet()
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .pocketCard(padding: 14)
        .accessibilityElement(children: .combine)
    }
}
