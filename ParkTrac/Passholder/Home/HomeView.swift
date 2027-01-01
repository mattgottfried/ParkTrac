import SwiftUI
import SwiftData

extension HomeSection {
    var title: String {
        switch self {
        case .savings:    return "Pass Savings"
        case .quickLog:   return "Quick Log"
        case .today:      return "Today"
        case .milestones: return "Milestones"
        case .upcoming:   return "Coming Up"
        case .park:       return "Park Hours and Waits"
        case .recent:     return "Recent Activity"
        }
    }
    var symbol: String {
        switch self {
        case .savings:    return "dollarsign.circle.fill"
        case .quickLog:   return "plus.circle.fill"
        case .today:      return "sun.max.fill"
        case .milestones: return "trophy.fill"
        case .upcoming:   return "calendar"
        case .park:       return "map.fill"
        case .recent:     return "clock.arrow.circlepath"
        }
    }
}

/// The first screen: what your pass has saved, and the quickest way to log the next thing.
/// Everything money-related comes from saved records, so it's all here with no signal.
struct HomeView: View {
    private let prefs = PassholderPrefs.shared
    @State private var showsCustomize = false
    @State private var recent: [ActivityItem] = []
    @State private var milestone: SavingsMilestone?

    var body: some View {
        @Bindable var router = DeepLinkRouter.shared
        NavigationStack(path: $router.homePath) {
            ScrollView {
                VStack(spacing: 16) {
                    HomeHeader()
                    ForEach(prefs.home.visible) { section($0) }
                    Button("Customize Home", systemImage: "slider.horizontal.3") { showsCustomize = true }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(TextButtonStyle())
                        .accessibilityIdentifier("customizeHome")
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.section)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .background(ActivitySource(items: $recent, days: 45))
            .background(MilestoneSource(milestone: $milestone))
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
            .appDestinations()
        }
        .sheet(isPresented: $showsCustomize) {
            NavigationStack {
                CustomizeHomeView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsCustomize = false } } }
            }
        }
    }

    @ViewBuilder
    private func section(_ section: HomeSection) -> some View {
        switch section {
        case .savings:    HomeSavings()
        case .quickLog:   HomeQuickLog()
        case .today:      HomeToday(items: recent)
        case .milestones: if let milestone { HomeMilestone(milestone: milestone) }
        case .upcoming:   HomeUpcoming()
        case .park:       HomePark()
        case .recent:     HomeRecent(items: recent)
        }
    }
}

// MARK: - Greeting

private struct HomeHeader: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // At the largest sizes it would take three lines and push the savings off the screen
            if !typeSize.isAccessibilitySize {
                Text(greeting).displayFont(30, relativeTo: .largeTitle).accessibilityAddTraits(.isHeader)
            }
            ViewThatFits(in: .horizontal) {
                HStack { date; Spacer(minLength: 12); ResortMenu() }
                VStack(alignment: .leading, spacing: 4) { date; ResortMenu() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var date: some View {
        Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline).foregroundStyle(.secondary)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let hello = hour < 5 ? "Good evening" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        let name = appState.raterOneLabel.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? hello : "\(hello), \(name)"
    }
}

// MARK: - Savings

private struct HomeSavings: View {
    @Environment(AppState.self) private var appState
    private let store = SavingsStore.shared

    var body: some View {
        let book = store.book
        let resort = appState.selectedResort
        // The chosen resort's passes, or every pass if there's none there
        let here = SavingsQuery(resorts: [resort.rawValue])
        let hasPassHere = !book.currentPasses(here).isEmpty
        let query = hasPassHere ? here : SavingsQuery()
        let summary = book.summary(query)
        if !store.isLoaded {
            SavingsHero(eyebrow: " ", summary: SavingsSummary()).redacted(reason: .placeholder)
        } else if book.passes.isEmpty && summary.totalValue == 0 {
            NoPassCard()
        } else {
            NavigationLink(value: AppRoute.valueLines(query, .total)) {
                SavingsHero(eyebrow: "\(hasPassHere ? resort.shortName : "All passes") · This pass year", summary: summary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("homeSavings")
            if !summary.passesMissingPrice.isEmpty { MissingPriceCard(passes: summary.passesMissingPrice) }
        }
    }
}

/// Nobody has a pass yet: the app still works, so say what adding one would do.
private struct NoPassCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("Have an annual pass?")
            Text("Add it and ThrillTrack shows what it saves you and when it's paid for itself. Without one you can still log visits, spending and rides.")
                .font(.subheadline).foregroundStyle(.secondary)
            NavigationLink(value: AppRoute.passes) { Text("Add a Pass").foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("homeAddPass")
        }
        .cardStyle()
    }
}

// MARK: - Quick Log

private struct HomeQuickLog: View {
    @Environment(AppState.self) private var appState
    private let prefs = PassholderPrefs.shared
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 84

    var body: some View {
        VStack(spacing: 12) {
            VisitQuickCard(openForm: { LogCenter.shared.open(.visit, prefill: $0) }).id(appState.selectedResort)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    // The visit already has its own card
                    ForEach(prefs.orderedActions.filter { $0 != .visit }) { action in
                        Button { LogCenter.shared.open(action) } label: {
                            VStack(spacing: 6) {
                                IconBadge(symbol: action.symbol, tint: action.tint, size: 40)
                                Text(action.title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: width)
                            .frame(minHeight: 84)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).strokeBorder(Theme.hairline))
                        }
                        .buttonStyle(.jelly(ripple: action.tint, radius: Theme.Radius.medium))
                        .accessibilityLabel("Log \(action.title)")
                        .accessibilityIdentifier("home-\(action.rawValue)")
                    }
                }
                .padding(.horizontal, 1)
            }
            .scrollClipDisabled()
        }
    }
}

// MARK: - Today

private struct HomeToday: View {
    let items: [ActivityItem]
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize
    private let store = SavingsStore.shared

    var body: some View {
        let today = items.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.date > $1.date }
        let day = store.book.day(.now)
        if !today.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "Today") {
                    if today.count > 3 { NavigationLink("See All", value: AppRoute.activity(todayFilter)) }
                }
                let figures = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                figures {
                    figure(Money.text(day.totalValue), "Saved", Theme.gain)
                    figure(Money.text(day.spent), "Spent", .primary)
                    figure("\(today.filter { $0.kind == .ride }.count)", "Rides", .primary)
                }
                Divider()
                ForEach(today.prefix(3)) { item in
                    NavigationLink(value: AppRoute.entry(item.id)) { ActivityLabel(item: item) }.buttonStyle(.plain)
                }
                NavigationLink { DayRecapView(date: .now, resort: appState.selectedResort) } label: {
                    Label("Today's Recap", systemImage: "sparkles").font(.subheadline.weight(.semibold)).frame(minHeight: 32)
                }
            }
            .cardStyle()
        }
    }

    private var todayFilter: ActivityFilter {
        let start = Calendar.current.startOfDay(for: .now)
        return ActivityFilter(from: start, to: Calendar.current.date(byAdding: .day, value: 1, to: start))
    }

    private func figure(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).figureFont(22, relativeTo: .title2).monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Milestone

/// The latest milestone you haven't put away yet. No notification: it waits here.
private struct HomeMilestone: View {
    let milestone: SavingsMilestone
    private let prefs = PassholderPrefs.shared

    var body: some View {
        if !prefs.seenMilestones.contains(milestone.id) {
            HStack(spacing: 12) {
                IconBadge(symbol: milestone.symbol, tint: Theme.accent, size: 44).accessibilityHidden(true)
                NavigationLink(value: AppRoute.milestones) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(milestone.title).font(.headline)
                        Text(milestone.date.formatted(date: .long, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    withAnimation { prefs.markMilestonesSeen([milestone.id]) }
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Dismiss")
            }
            .cardStyle()
        }
    }
}

/// Finds the milestone for Home, behind the screen like `ActivitySource`. The card itself can't:
/// with nothing to show it isn't a view, so it would never look.
private struct MilestoneSource: View {
    @Binding var milestone: SavingsMilestone?
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared

    var body: some View {
        Color.clear.onChange(of: store.book, initial: true) { _, book in
            let recent = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
            let reached = book.milestones()
            milestone = reached.first { $0.date >= recent && !prefs.seenMilestones.contains($0.id) }
            // The badge is kept once earned
            if reached.contains(where: { if case .breakEven = $0.kind { true } else { false } }) { PennyPincher.markBrokeEven() }
        }
    }
}

// MARK: - Coming up

private struct HomeUpcoming: View {
    @Environment(AppState.self) private var appState
    @Query private var reservations: [DiningReservation]

    init() {
        let now = Date()
        _reservations = Query(filter: #Predicate<DiningReservation> { $0.date >= now && !$0.isCompleted }, sort: \.date)
    }

    var body: some View {
        let countdown = TripService.shared.countdownText
        let todayKey = EpicDay.key(.now)
        let epic = EpicReservationService.shared.reservations.filter { $0.day >= todayKey }.min { $0.day < $1.day }
        // The query's "now" is when the app opened; drop what has passed since
        let reservations = reservations.filter { $0.date > .now }
        let hasPlan = ItineraryService.shared.active(for: appState.selectedResort) != nil
        if hasPlan { NextUpCard(resort: appState.selectedResort) }
        if countdown != nil || epic != nil || !reservations.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(title: "Coming Up") { Button("My Trips") { DeepLinkRouter.shared.tab = .trips } }
                if let countdown {
                    NavigationLink(value: AppRoute.tripPlanner) {
                        LinkRow(title: countdown, detail: "Trip planner", symbol: "airplane", tint: Theme.upcoming)
                    }
                }
                if let epic {
                    NavigationLink(value: AppRoute.epicReservations) {
                        LinkRow(title: "Epic Universe", detail: EpicDay.spoken(epic.day), symbol: "globe.americas.fill", tint: .indigo)
                    }
                }
                ForEach(reservations.prefix(3)) { reservation in
                    NavigationLink(value: AppRoute.entry(RecordKeys.shared.key(reservation))) {
                        LinkRow(title: reservation.restaurantName, detail: detail(reservation), symbol: "fork.knife", tint: .orange)
                    }
                }
            }
            .buttonStyle(.plain)
            .cardStyle()
        }
    }

    private func detail(_ reservation: DiningReservation) -> String {
        let day = Calendar.current.isDateInToday(reservation.date) ? "Today" : reservation.date.formatted(.dateTime.weekday().month().day())
        return "\(day) at \(reservation.date.formatted(date: .omitted, time: .shortened)) · \(reservation.partySize) \(reservation.partySize == 1 ? "person" : "people")"
    }
}

// MARK: - Parks

/// Hours and how busy it is, one line per park. Tap for the map.
private struct HomePark: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let resort = appState.selectedResort
        let parks = viewModel.parksByGroup[resort] ?? []
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "At \(resort.shortName)") { Button("Open Map") { DeepLinkRouter.shared.open(.waitTimes) } }
            if parks.isEmpty {
                // Only say there's nothing once that's known: before the first load starts, or while
                // another resort is loading, it's still being checked
                if viewModel.isLoadingParks || !viewModel.parkListFailures.contains(resort) {
                    HStack(spacing: 10) { ThinkingOrb(size: 14); Text("Checking the parks…").font(.subheadline).foregroundStyle(.secondary) }
                        .frame(minHeight: 44)
                } else {
                    Text("No park information right now. Your savings and logging work without it.").font(.subheadline).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await viewModel.loadAllParks() } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
            } else {
                if viewModel.isOffline { InlineNotice(text: "Offline. Hours may be out of date.", kind: .warning) }
                let waits = Dictionary(grouping: viewModel.allRides.filter { $0.isOperating }, by: \.parkId)
                ForEach(parks) { park in
                    Button {
                        viewModel.filterPark = park
                        DeepLinkRouter.shared.open(.waitTimes)
                    } label: {
                        row(park, waits: (waits[park.id] ?? []).compactMap(\.waitMinutes), zone: resort.timeZone)
                    }
                    .buttonStyle(.plain)
                }
                if viewModel.allRides.contains(where: { viewModel.parkyParkIds.contains($0.parkId) }) {
                    Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption)
                }
            }
        }
        .cardStyle()
    }

    private func row(_ park: ParkEntity, waits: [Int], zone: TimeZone) -> some View {
        let average = waits.isEmpty ? nil : Double(waits.reduce(0, +)) / Double(waits.count)
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(PassPark.named(park.name, resort: appState.selectedResort)?.name ?? park.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(hours(park, zone)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let average {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(Int(average.rounded())) min").figureFont(16, weight: .semibold).monospacedDigit()
                    Text(CrowdLevel.from(averageWait: average).rawValue).font(.caption).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(average.map { "\(park.name), \(hours(park, zone)), average wait \(Int($0.rounded())) minutes" } ?? "\(park.name), \(hours(park, zone))")
    }

    private func hours(_ park: ParkEntity, _ zone: TimeZone) -> String {
        guard let day = viewModel.todaySchedule(for: park).first(where: { $0.type == "OPERATING" || $0.type == nil }),
              let open = day.openingDate, let close = day.closingDate else { return "No hours posted for today" }
        let time = ParkTime.formatter("h:mm a", zone)
        return "\(time.string(from: open)) – \(time.string(from: close))"
    }
}

// MARK: - Recent

private struct HomeRecent: View {
    let items: [ActivityItem]

    var body: some View {
        // Today has its own card
        let earlier = items.filter { !Calendar.current.isDateInToday($0.date) && $0.kind != .ride }.sorted { $0.date > $1.date }
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Recent Activity") {
                    NavigationLink("See All", value: AppRoute.activity(ActivityFilter())).accessibilityIdentifier("seeAllActivity")
                }
                ForEach(earlier.prefix(4)) { item in
                    NavigationLink(value: AppRoute.entry(item.id)) { ActivityLabel(item: item, showsDate: true) }.buttonStyle(.plain)
                }
            }
            .cardStyle()
        }
    }
}

// MARK: - Customize

/// What's on Home and in what order.
struct CustomizeHomeView: View {
    private let prefs = PassholderPrefs.shared

    var body: some View {
        List {
            Section {
                ForEach(prefs.home.order) { section in
                    Toggle(isOn: Binding(get: { !prefs.home.hidden.contains(section) }, set: { prefs.home.setVisible(section, $0) })) {
                        Label(section.title, systemImage: section.symbol)
                    }
                }
                .onMove { from, to in prefs.home.order.move(fromOffsets: from, toOffset: to) }
            } footer: {
                Text("Drag to change the order. Cards with nothing to show stay hidden until they have something.")
            }
            Section {
                Button("Back to Standard") { prefs.home = HomeLayout() }.disabled(prefs.home == HomeLayout())
            }
        }
        .environment(\.editMode, .constant(.active))
        .canvasBackground()
        .navigationTitle("Customize Home")
        .navigationBarTitleDisplayMode(.inline)
    }
}
