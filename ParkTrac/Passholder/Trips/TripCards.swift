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

extension HomeSection {
    /// The cards on My Trips. Savings and Log Visit are on the map now.
    static let tripCards: Set<HomeSection> = [.today, .milestones, .upcoming, .park, .recent]
}

/// What's happening at this resort: today, coming up and lately, in the order you've put them.
struct TripCards: View {
    @Environment(AppState.self) private var appState
    private let prefs = PassholderPrefs.shared
    @State private var allRecent: [ActivityItem] = []
    @State private var milestone: SavingsMilestone?

    var body: some View {
        let resort = appState.selectedResort
        let recent = allRecent.filter { $0.resort == resort.rawValue }
        // A stack, not a Group: with every card hidden the sources behind it still have to run
        VStack(spacing: 16) {
            ForEach(prefs.home.visible.filter(HomeSection.tripCards.contains)) { section in
                switch section {
                case .today:             TodayCard(items: recent)
                case .milestones:        if let milestone { MilestoneCard(milestone: milestone, resort: resort) }
                case .upcoming:          UpcomingCard()
                case .park:              ParkHoursCard()
                case .recent:            RecentCard(items: recent)
                case .savings, .quickLog: EmptyView()
                }
            }
        }
        .background(ActivitySource(items: $allRecent, days: 45))
        .background(MilestoneSource(milestone: $milestone, resort: resort))
    }
}

// MARK: - Today

private struct TodayCard: View {
    let items: [ActivityItem]
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize
    private let store = SavingsStore.shared

    var body: some View {
        let today = items.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.date > $1.date }
        let day = store.book.day(.now, resorts: [appState.selectedResort.rawValue])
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
        return ActivityFilter(resorts: [appState.selectedResort.rawValue], from: start, to: Calendar.current.date(byAdding: .day, value: 1, to: start))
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
private struct MilestoneCard: View {
    let milestone: SavingsMilestone
    let resort: ParkGroup
    private let prefs = PassholderPrefs.shared

    var body: some View {
        if !prefs.seenMilestones.contains(milestone.seenKey(at: resort)) {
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
                    withAnimation { prefs.markMilestonesSeen([milestone.seenKey(at: resort)]) }
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Dismiss")
            }
            .cardStyle()
        }
    }
}

/// Finds the latest milestone, behind the screen like `ActivitySource`. The card itself can't:
/// with nothing to show it isn't a view, so it would never look.
private struct MilestoneSource: View {
    @Binding var milestone: SavingsMilestone?
    let resort: ParkGroup
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared

    var body: some View {
        Color.clear.onChange(of: store.book.only(resort), initial: true) { _, book in
            let recent = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
            let reached = book.milestones()
            milestone = reached.first { $0.date >= recent && !prefs.seenMilestones.contains($0.seenKey(at: resort)) }
            // The badge is kept once earned
            if reached.contains(where: { if case .breakEven = $0.kind { true } else { false } }) { PennyPincher.markBrokeEven() }
        }
    }
}

// MARK: - Coming up

private struct UpcomingCard: View {
    @Environment(AppState.self) private var appState
    @Query private var reservations: [DiningReservation]

    init() {
        // From a day back: a mobile order is dated when it was placed, before its pickup time
        let start = Date().addingTimeInterval(-86_400)
        _reservations = Query(filter: #Predicate<DiningReservation> { $0.date >= start && !$0.isCompleted }, sort: \.date)
    }

    var body: some View {
        let resort = appState.selectedResort
        let countdown = TripService.shared.trip.flatMap { $0.resorts.contains(resort) ? TripService.shared.countdownText : nil }
        let todayKey = EpicDay.key(.now)
        let epic = resort != .universal ? nil : EpicReservationService.shared.reservations.filter { $0.day >= todayKey }.min { $0.day < $1.day }
        let reservations = reservations.filter { $0.resort == resort.rawValue && $0.isComingUp() }
        if countdown != nil || epic != nil || !reservations.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle("Coming Up")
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
        return "\(day) at \(reservation.date.formatted(date: .omitted, time: .shortened))" + (reservation.isMobileOrder ? ", mobile order" : ", party of \(reservation.partySize)")
    }
}

// MARK: - Parks

/// Hours and how busy it is, one line per park. Tap for the map.
private struct ParkHoursCard: View {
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
        return "\(time.string(from: open)) to \(time.string(from: close))"
    }
}

// MARK: - Recent

private struct RecentCard: View {
    let items: [ActivityItem]
    @Environment(AppState.self) private var appState

    var body: some View {
        // Today has its own card
        let earlier = items.filter { !Calendar.current.isDateInToday($0.date) && $0.kind != .ride }.sorted { $0.date > $1.date }
        if !earlier.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Recent Activity") {
                    NavigationLink("See All", value: AppRoute.activity(ActivityFilter(resorts: [appState.selectedResort.rawValue]))).accessibilityIdentifier("seeAllActivity")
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

/// Which cards are on My Trips, and in what order.
struct CustomizeTripsView: View {
    private let prefs = PassholderPrefs.shared
    private var cards: [HomeSection] { prefs.home.order.filter(HomeSection.tripCards.contains) }

    var body: some View {
        List {
            Section {
                ForEach(cards) { section in
                    Toggle(isOn: Binding(get: { !prefs.home.hidden.contains(section) }, set: { prefs.home.setVisible(section, $0) })) {
                        Label(section.title, systemImage: section.symbol)
                    }
                }
                .onMove { from, to in
                    var moved = cards
                    moved.move(fromOffsets: from, toOffset: to)
                    // The sections this screen doesn't show keep their place at the front
                    prefs.home.order = prefs.home.order.filter { !HomeSection.tripCards.contains($0) } + moved
                }
            } footer: {
                Text("Drag to change the order. Cards with nothing to show stay hidden until they have something.")
            }
            Section {
                Button("Back to Standard") { prefs.home = HomeLayout() }.disabled(prefs.home == HomeLayout())
            }
        }
        .environment(\.editMode, .constant(.active))
        .canvasBackground()
        .navigationTitle("Customize My Trips")
        .navigationBarTitleDisplayMode(.inline)
    }
}
