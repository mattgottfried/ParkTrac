import SwiftUI
import SwiftData
import CoreLocation

// The Wait Times bottom panel, in small views on purpose: SwiftUI redraws a view only when what
// it was given or what it reads changes. They're handed plain values and shared objects, never
// closures (a closure always counts as changed), so dragging the panel, moving the map or opening
// a ride doesn't redraw the ride list.

// MARK: - Shared with the map screen

/// What the panel and the map screen (`ParkMapView`) both use. The panel sets it; the map screen
/// shows the sheets.
@Observable
final class MapScreenState {
    var selectedRide: DisplayRide?
    var rideAction: RideMenuAction?
    var showWrapUp = false
    var showParkBingo = false
    var mustDoOnly = false
    /// The list covers the map
    var expanded = false
    /// Bumped only when the user taps to refresh, so the success haptic doesn't fire on the 60s auto-refresh.
    var userRefreshCount = 0
}

/// Sheets opened from a ride card's or map pin's long-press menu.
enum RideMenuAction: Identifiable {
    case addToPlan(DisplayRide)
    case alert(DisplayRide)

    var id: String {
        switch self {
        case .addToPlan(let ride): return "plan-\(ride.id)"
        case .alert(let ride):     return "alert-\(ride.id)"
        }
    }
}

private enum BottomTab: String { case rides, shows }

// MARK: - Panel

struct RideListPanel: View {
    let screen: MapScreenState
    let location: LocationService

    /// Savings, the park line and two rides, above the tab bar
    static let collapsedHeight: CGFloat = 396
    private var expanded: Bool { screen.expanded }
    /// Live finger offset while dragging the panel header (springs back to 0 on release)
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.35, dampingFraction: 0.8)))
    private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 0) {
                    handle
                    PanelContent(screen: screen, location: location)
                }
                // The shadow belongs to the background shape: on the panel itself it would be
                // worked out again from the whole ride list on every frame of a scroll
                .background(Theme.canvas.shadow(.drop(color: .black.opacity(0.16), radius: 10, x: 0, y: -2)),
                            in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(height: PanelDrag.height(expanded: expanded, drag: drag,
                                                collapsed: Self.collapsedHeight, full: geo.size.height * 0.82))
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: expanded)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    /// The whole top of the panel (grabber + park name + crowd/updated line) drags or taps
    /// to expand/collapse — not just the little grabber bar
    private var handle: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.secondary.opacity(0.5))
                .frame(width: 40, height: 5)
                .padding(.top, 8).padding(.bottom, 8)
            MapSavingsStrip().padding(.horizontal, 12).padding(.bottom, 10)
            PanelHeader(screen: screen)
        }
        .contentShape(Rectangle())
        .onTapGesture { screen.expanded.toggle() }
        .highPriorityGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .updating($drag) { value, state, _ in state = value.translation.height }
                .onEnded { value in
                    screen.expanded = PanelDrag.shouldExpand(wasExpanded: expanded,
                                                      translation: value.translation.height,
                                                      predicted: value.predictedEndTranslation.height)
                }
        )
        .accessibilityAction(named: expanded ? "Collapse list" : "Expand list") {
            screen.expanded.toggle()
        }
    }
}

// MARK: - Header

private struct PanelHeader: View {
    let screen: MapScreenState
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(viewModel.filterPark?.name ?? viewModel.selectedGroup.shortName)
                    .displayFont(21)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let level = viewModel.currentCrowdLevel {
                    // A dot carries the color: yellow words can't be read on cream
                    HStack(spacing: 5) {
                        Circle().fill(level.color).frame(width: 8, height: 8)
                        Text(level.rawValue).font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(level.color.opacity(0.18), in: Capsule())
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 4)
                if let average = viewModel.currentAverageWait {
                    Text("Average \(Int(average.rounded())) min").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                RefreshingOrb()
            }
            if let headsUp = (viewModel.filterPark.map { [$0.id] } ?? viewModel.currentParks.map(\.id))
                .compactMap({ ParkyStore.shared.conditions[$0]?.headsUp }).first {
                capsule(headsUp, icon: "cloud.bolt.fill", color: .purple)
            }
            if viewModel.isOffline {
                capsule("Offline — no live wait times", icon: "wifi.slash", color: .gray)
            }
            if let minutes = closingSoonMinutes {
                capsule(minutes <= 1 ? "Rides closing very soon" : "Rides closing in about \(minutes) min",
                        icon: "clock.badge.exclamationmark.fill", color: .orange)
            }
            if screen.expanded, let avg = viewModel.currentAverageWait, let park = viewModel.filterPark {
                ParkComparisonView(parkName: park.name, parkId: park.id, currentAvgWait: avg)
            }
            PanelTripLines(screen: screen, resort: viewModel.selectedGroup, showsAll: screen.expanded)
            HStack(spacing: 6) {
                if !viewModel.parkyParkIds.isEmpty {
                    // Required by Parky's API terms wherever its data shows
                    Link("Live data from parkypass.com", destination: URL(string: "https://parkypass.com/")!)
                    if viewModel.lastRefreshed != nil { Text("·") }
                }
                if let refreshed = viewModel.lastRefreshed { age(refreshed) }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func age(_ refreshed: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let minutesOld = Int(ctx.date.timeIntervalSince(refreshed) / 60)
            if minutesOld >= 5 {
                // Wait times refresh on their own every minute; this is the manual nudge
                Button {
                    Task {
                        await viewModel.refresh()
                        screen.userRefreshCount += 1
                    }
                } label: {
                    capsule("\(minutesOld) min old, tap to refresh", icon: "exclamationmark.triangle.fill", color: .orange)
                }
                .buttonStyle(.plain)
            } else {
                Text("Updated \(refreshed, style: .relative) ago")
            }
        }
    }

    private func capsule(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color, in: Capsule())
    }

    /// Minutes until rides start closing at the focused park, nil unless a single park is in
    /// focus and its close is within `ClosingSoon.leadMinutes`.
    private var closingSoonMinutes: Int? {
        guard let park = viewModel.filterPark else { return nil }
        return ClosingSoon.minutesUntilClose(schedule: viewModel.todaySchedule(for: park))
    }
}

/// Its own view, so the orb coming and going each minute doesn't redraw the header
private struct RefreshingOrb: View {
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        if viewModel.isLoading { ThinkingOrb(size: 12) }
    }
}

/// The header lines that need ride history: "One Last Ride?", quietest hour and Bingo.
private struct PanelTripLines: View {
    let screen: MapScreenState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query private var logs: [RideLog]

    /// Off while the list is small: only "One Last Ride?"
    private let showsAll: Bool

    init(screen: MapScreenState, resort: ParkGroup, showsAll: Bool) {
        self.screen = screen
        self.showsAll = showsAll
        _logs = Query(filter: TripProgress.isAt(resort), sort: \RideLog.riddenAt, order: .reverse)
    }

    var body: some View {
        if !TripProgress.wrapUpPicks(viewModel: viewModel, logs: logs).isEmpty {
            Button {
                screen.showWrapUp = true
            } label: {
                Label("One Last Ride?", systemImage: "sparkles")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.purple, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        if showsAll, let quietestHourText {
            Text(quietestHourText)
                .font(.caption2).foregroundStyle(.secondary)
        }
        if showsAll, let bingo = TripProgress.bingo(viewModel: viewModel, logs: logs) {
            Button {
                screen.showParkBingo = true
            } label: {
                Label("\(viewModel.filterPark == nil ? "Resort" : "Park") Bingo: \(bingo.ridden.count) of \(bingo.ridden.count + bingo.remaining.count) this trip",
                      systemImage: "checklist")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.purple)
            }
            .buttonStyle(.plain)
        }
    }

    /// "Quietest around 9 AM, busiest around 2 PM" for the focused park, from community history.
    private var quietestHourText: String? {
        guard let park = viewModel.filterPark else { return nil }
        let schedule = viewModel.todaySchedule(for: park)
        guard let open = schedule.compactMap(\.openingDate).min(),
              let close = schedule.compactMap(\.closingDate).max() else { return nil }
        let cal = Calendar.current
        let openHour = cal.component(.hour, from: open)
        let closeHour = max(openHour, cal.component(.hour, from: close))
        let waits = viewModel.allRides
            .filter { $0.parkId == park.id }
            .map { CommunityHistoryService.shared.waitsByHour(rideId: $0.id, parkId: park.id) }
            .filter { !$0.isEmpty }
        guard let result = QuietestHour.compute(rideWaitsByHour: waits, openHours: openHour...closeHour) else { return nil }
        return QuietestHour.headline(quiet: result.quiet, busy: result.busy)
    }
}

// MARK: - Bingo and "One Last Ride?"

/// Worked out from the resort's ride logs, newest first, for the header lines and their sheets.
private enum TripProgress {
    static func isAt(_ resort: ParkGroup) -> Predicate<RideLog> {
        let raw = resort.rawValue
        return #Predicate<RideLog> { $0.resort == raw }
    }

    /// Park Bingo when a single park is in focus, else Resort Bingo across every park in the group.
    /// Counts rides since the current trip started (not lifetime) — trips are inferred from gaps
    /// between logged days, same as Visit History.
    static func bingo(viewModel: WaitTimesViewModel, logs: [RideLog]) -> (title: String, ridden: [String], remaining: [String])? {
        let park = viewModel.filterPark
        let roster = viewModel.rideRoster(for: park)
        guard !roster.isEmpty else { return nil }
        let title = park?.name ?? "\(viewModel.selectedGroup.rawValue) (All Parks)"
        let trip = VisitTripGrouper.latestTripLogs(newestFirst: logs)
            .filter { park == nil || $0.parkName == park?.name }
        let progress = ParkBingo.progress(roster: roster, riddenThisTrip: Set(trip.map(\.rideName)))
        return (title, progress.ridden, progress.remaining)
    }

    /// "One last ride?" when the resort's close is within `ParkWrapUp.leadMinutes` — short waits
    /// on rides you haven't logged yet today.
    static func wrapUpPicks(viewModel: WaitTimesViewModel, logs: [RideLog]) -> [DisplayRide] {
        let schedule = viewModel.todaySchedule(forResort: viewModel.selectedGroup)
        guard ClosingSoon.minutesUntilClose(schedule: schedule, leadMinutes: ParkWrapUp.leadMinutes) != nil else { return [] }
        let today = Calendar.current.startOfDay(for: .now)
        let riddenToday = Set(logs.prefix { $0.riddenAt >= today }
            .filter { Calendar.current.isDateInToday($0.riddenAt) }
            .map(\.rideId))
        let candidates = viewModel.allRides.map { (id: $0.id, waitMinutes: $0.waitMinutes, isOperating: $0.isOperating) }
        let pickedIds = ParkWrapUp.picks(rides: candidates, riddenTodayIds: riddenToday)
        let byId = Dictionary(viewModel.allRides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return pickedIds.compactMap { byId[$0] }
    }
}

/// The Bingo sheet for what the map is showing.
struct ParkBingoScreen: View {
    private let resort: ParkGroup
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query private var logs: [RideLog]

    init(resort: ParkGroup) {
        self.resort = resort
        _logs = Query(filter: TripProgress.isAt(resort), sort: \RideLog.riddenAt, order: .reverse)
    }

    var body: some View {
        if let bingo = TripProgress.bingo(viewModel: viewModel, logs: logs) {
            // Only rides with known metadata are categorized
            let known = (bingo.ridden + bingo.remaining).compactMap { name -> (name: String, info: RideInfo)? in
                RideMetadata.info(for: name, resort: resort).map { (name: name, info: $0) }
            }
            ParkBingoSheet(title: bingo.title, ridden: bingo.ridden, remaining: bingo.remaining,
                           byType: TypeBingo.progress(roster: known.map { (name: $0.name, type: $0.info.type) },
                                                      riddenThisTrip: Set(bingo.ridden)),
                           byThrill: ThrillBingo.progress(roster: known.map { (name: $0.name, level: $0.info.thrill) },
                                                          riddenThisTrip: Set(bingo.ridden)))
        }
    }
}

/// Short waits on rides not yet logged today, offered as the park's close approaches.
struct ParkWrapUpSheet: View {
    let screen: MapScreenState

    @Environment(\.dismiss) private var dismiss
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query private var logs: [RideLog]

    init(screen: MapScreenState, resort: ParkGroup) {
        self.screen = screen
        _logs = Query(filter: TripProgress.isAt(resort), sort: \RideLog.riddenAt, order: .reverse)
    }

    var body: some View {
        let rides = TripProgress.wrapUpPicks(viewModel: viewModel, logs: logs)
        NavigationStack {
            List {
                if rides.isEmpty {
                    ContentUnavailableView("All Caught Up", systemImage: "checkmark.circle",
                                           description: Text("Nothing short and un-ridden right now."))
                } else {
                    ForEach(rides) { ride in
                        Button {
                            screen.selectedRide = ride
                            dismiss()
                        } label: {
                            HStack {
                                Text(ride.name).foregroundStyle(.primary)
                                Spacer()
                                Text("\(ride.waitMinutes ?? 0) min")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("One Last Ride?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Everything under the header

private struct PanelContent: View {
    let screen: MapScreenState
    let location: LocationService
    @Environment(WaitTimesViewModel.self) private var viewModel
    @AppStorage("waitTimesBottomTab") private var tab: BottomTab = .rides

    var body: some View {
        VStack(spacing: 0) {
            if screen.expanded {
                // Only for a specific park — zoomed out to the whole resort there's no single park's hours
                if let park = viewModel.filterPark {
                    ParkHoursHeaderView(
                        park: park,
                        schedule: viewModel.todaySchedule(for: park),
                        theme: viewModel.selectedGroup.theme,
                        timeZone: viewModel.selectedGroup.timeZone
                    )
                    .padding(.horizontal)
                }

                Picker("Tab", selection: $tab) {
                    Text("Rides").tag(BottomTab.rides)
                    Text("Shows").tag(BottomTab.shows)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 4)

                if tab == .rides { RideSearchBar() }
            }

            Divider()

            if tab == .shows && screen.expanded {
                ShowsListView(shows: viewModel.currentShows, theme: viewModel.selectedGroup.theme,
                              timeZone: viewModel.selectedGroup.timeZone, resort: viewModel.selectedGroup,
                              parkName: { id in viewModel.currentParks.first { $0.id == id }?.name ?? "" })
            } else {
                RideList(screen: screen, location: location)
            }
        }
        .sensoryFeedback(.selection, trigger: tab)
    }
}

// MARK: - Search and filters

private struct RideSearchBar: View {
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.subheadline)
                    .accessibilityHidden(true)
                TextField("Search rides", text: Bindable(viewModel).searchText)
                    .font(.subheadline).autocorrectionDisabled()
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color(.systemFill), in: RoundedRectangle(cornerRadius: 10))

            RideFilterMenu()
        }
        .padding(.horizontal).padding(.top, 4).padding(.bottom, 6)
    }
}

/// The list-only filters, saved across launches. Kept out of `viewModel.filteredRides` so crowd
/// level / average wait still reflect the whole park.
private struct RideListFilters: DynamicProperty {
    @AppStorage("hideClosedRides") var hideClosed: Bool = false
    @AppStorage("singleRiderOnly") var singleRiderOnly: Bool = false
    /// 0 = no limit
    @AppStorage("maxWaitFilter") var maxWait: Int = 0

    var isActive: Bool { hideClosed || maxWait > 0 || singleRiderOnly }

    func clear() {
        hideClosed = false
        maxWait = 0
        singleRiderOnly = false
    }

    func shows(_ ride: DisplayRide, resort: ParkGroup) -> Bool {
        if hideClosed && !ride.isOperating && !ride.isUnposted { return false }
        if maxWait > 0 {
            guard ride.isOperating else { return false }
            if let m = ride.waitMinutes, m > maxWait { return false }
        }
        return !singleRiderOnly || RideMetadata.hasSingleRider(name: ride.name, resort: resort)
    }
}

private struct RideFilterMenu: View {
    @Environment(WaitTimesViewModel.self) private var viewModel
    @AppStorage("rideSort") private var rideSort: RideSort = .longestWait
    private var filters = RideListFilters()

    var body: some View {
        Menu {
            Picker("Sort", selection: $rideSort) {
                ForEach(RideSort.allCases) { Text($0.label).tag($0) }
            }
            Section {
                Toggle("Hide Closed Rides", isOn: filters.$hideClosed)
                Picker("Max Wait", selection: filters.$maxWait) {
                    Text("Any Wait").tag(0)
                    ForEach([15, 30, 45, 60], id: \.self) { Text("≤ \($0) min").tag($0) }
                }
                if viewModel.selectedGroup == .universal {
                    Toggle("Single Rider Only", isOn: filters.$singleRiderOnly)
                }
            }
            if filters.isActive {
                Button("Clear Filters", role: .destructive) { filters.clear() }
            }
        } label: {
            Image(systemName: filters.isActive
                  ? "line.3.horizontal.decrease.circle.fill"
                  : "line.3.horizontal.decrease.circle")
                .font(.title3)
        }
        .accessibilityLabel("Sort and filter rides")
    }
}

// MARK: - Ride list

private struct RideList: View {
    let screen: MapScreenState
    let location: LocationService
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    private var filters = RideListFilters()

    init(screen: MapScreenState, location: LocationService) {
        self.screen = screen
        self.location = location
    }

    var body: some View {
        let resort = viewModel.selectedGroup
        let rides = viewModel.filteredRides.filter { ride in
            (!screen.mustDoOnly || appState.wishList.contains(ride.id)) && filters.shows(ride, resort: resort)
        }
        if viewModel.isLoadingParks || (viewModel.allRides.isEmpty && viewModel.isLoading) {
            VStack(spacing: 14) {
                ThinkingOrb(size: 24)
                Text("Loading wait times…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.allRides.isEmpty, let errorMsg = viewModel.errorMessage {
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                Text(errorMsg).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { Task { await viewModel.retry() } }.buttonStyle(.borderedProminent)
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rides.isEmpty && filters.isActive && !viewModel.filteredRides.isEmpty {
            ContentUnavailableView {
                Label("No Rides Match Your Filters", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("Try a longer max wait or show closed rides.")
            } actions: {
                Button("Clear Filters") { filters.clear() }
                    .buttonStyle(.borderedProminent)
            }
        } else if rides.isEmpty {
            ContentUnavailableView(
                screen.mustDoOnly ? "No Must-Do Rides" : "No Rides",
                systemImage: screen.mustDoOnly ? "star" : "figure.walk",
                description: Text(screen.mustDoOnly
                    ? "Star rides in their detail page to add to your Must-Do list."
                    : (viewModel.searchText.isEmpty ? "Loading wait times…" : "No rides match \"\(viewModel.searchText)\"."))
            )
        } else {
            list(rides, resort: resort)
        }
    }

    private func list(_ rides: [DisplayRide], resort: ParkGroup) -> some View {
        let showsReturnPass = ReturnTimeAvailability.showsReturnTime(resort: resort,
                                                                    expressType: appState.universalExpressType)
        let me = location.userCoordinate
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    // With the list small, straight to the rides: the map already shows what's next
                    if screen.expanded {
                        NextUpCard(resort: resort)
                        RideStrips(rides: rides, screen: screen, location: location)
                    }
                    ForEach(rides) { ride in
                        RideRow(ride: ride, resort: resort,
                                walkMinutes: ride.walkMinutes(from: me),
                                goodTime: GoodTimeService.shared.deal(for: ride.id),
                                usual: GoodTimeService.shared.usual(for: ride.id),
                                trend: viewModel.waitTrends[ride.id],
                                showsReturnPass: showsReturnPass,
                                isMustDo: appState.wishList.contains(ride.id),
                                screen: screen)
                    }
                }
                .padding(.horizontal).padding(.vertical, 8)
            }
            .onChange(of: DeepLinkRouter.shared.waitTimesReselectCount) { _, _ in
                if let first = rides.first {
                    withAnimation { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }
}

private extension DisplayRide {
    func walkMinutes(from me: CLLocationCoordinate2D?) -> Int? {
        guard let me, let coordinate else { return nil }
        return WalkEstimate.minutes(from: me, to: coordinate)
    }
}

private struct RideRow: View {
    let ride: DisplayRide
    let resort: ParkGroup
    let walkMinutes: Int?
    let goodTime: GoodTimeToRide.Deal?
    let usual: GoodTimeToRide.Usual?
    let trend: WaitTrend?
    let showsReturnPass: Bool
    let isMustDo: Bool
    let screen: MapScreenState
    @Environment(AppState.self) private var appState

    var body: some View {
        RideCardView(ride: ride, theme: resort.theme, walkMinutes: walkMinutes,
                     returnPassShort: resort.returnPassNames.short,
                     returnPassName: resort.returnPassNames.free,
                     resort: resort, goodTime: goodTime, usual: usual, trend: trend,
                     showsReturnPass: showsReturnPass, isMustDo: isMustDo)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onTapGesture { screen.selectedRide = ride }
            .contextMenu {
                Button {
                    appState.toggleWish(ride.id)
                } label: {
                    Label(mustDoTitle, systemImage: isMustDo ? "star.slash" : "star")
                }
                Button {
                    screen.rideAction = .addToPlan(ride)
                } label: {
                    Label("Add to My Day", systemImage: "calendar.badge.plus")
                }
                Button {
                    screen.rideAction = .alert(ride)
                } label: {
                    Label("Set Wait Alert", systemImage: "bell.badge")
                }
                Button {
                    screen.selectedRide = ride
                } label: {
                    Label("Details & Rode It", systemImage: "info.circle")
                }
            }
            // Same shortcuts as the long-press menu, for VoiceOver's Actions rotor
            .accessibilityAction { screen.selectedRide = ride }
            .accessibilityAction(named: mustDoTitle) { appState.toggleWish(ride.id) }
            .accessibilityAction(named: "Add to My Day") { screen.rideAction = .addToPlan(ride) }
            .accessibilityAction(named: "Set Wait Alert") { screen.rideAction = .alert(ride) }
    }

    private var mustDoTitle: String { isMustDo ? "Remove from Must-Do" : "Add to Must-Do" }
}

// MARK: - Strips atop the list

/// Down Right Now, Good Time to Ride, Easy Wins and Nearby & Short. Each ride shows in at most one
/// of the last three.
private struct RideStrips: View {
    let rides: [DisplayRide]
    let screen: MapScreenState
    let location: LocationService
    @Environment(AppState.self) private var appState

    var body: some View {
        let me = location.userCoordinate
        let down = rides.filter { $0.status == "DOWN" }
        let goodTime = GoodTimeService.shared.ranked(rides: rides, mustDo: appState.wishList)
        let goodTimeIds = Set(goodTime.map(\.ride.id))
        let easyWins = EasyWins.pick(rides: rides, excluding: goodTimeIds)
        let nearby = nearbyShort(excluding: goodTimeIds.union(EasyWins.pick(rides: rides).map(\.id)), me: me)

        // A quick list of currently-down rides, so you don't walk over to one that's broken
        if !down.isEmpty {
            RideStrip(title: "Down Right Now", icon: "exclamationmark.triangle.fill", color: .orange) {
                ForEach(down) { ride in
                    StripCard(ride: ride, border: .orange.opacity(0.4), spoken: "\(ride.name), currently down",
                              screen: screen) {
                        Label("Down", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        if let back = ParkyStore.shared.reliability[ride.id]?.backText {
                            Text(back.prefix(1).uppercased() + back.dropFirst())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        // Waits well below usual right now — Must-Dos first
        if !goodTime.isEmpty {
            RideStrip(title: "Good Time to Ride", icon: "arrow.down.circle.fill", color: .green) {
                ForEach(goodTime, id: \.ride.id) { pick in
                    StripCard(ride: pick.ride, isMustDo: appState.wishList.contains(pick.ride.id), width: 160,
                              border: .green.opacity(0.5),
                              spoken: "\(pick.ride.name), \(pick.deal.wait) minutes, \(pick.deal.longText)",
                              screen: screen) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(pick.deal.wait) min")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.green)
                            Text("usually \(pick.deal.usual.minutes)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        // Shortest absolute waits right now — a ride doesn't need a long "usual" to belong here,
        // just a short line, so this catches things Good Time to Ride can't
        if !easyWins.isEmpty {
            RideStrip(title: "Easy Wins", icon: "bolt.fill", color: .blue) {
                ForEach(easyWins) { ride in
                    StripCard(ride: ride, isMustDo: appState.wishList.contains(ride.id), border: .blue.opacity(0.4),
                              spoken: "\(ride.name), \(ride.waitMinutes ?? 0) minute wait", screen: screen) {
                        Text("\(ride.waitMinutes ?? 0) min")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.blue)
                    }
                }
            }
        }
        // Easy Wins narrowed by actual distance
        if !nearby.isEmpty {
            RideStrip(title: "Nearby & Short", icon: "figure.walk", color: .teal) {
                ForEach(nearby) { ride in
                    let walk = ride.walkMinutes(from: me)
                    StripCard(ride: ride, border: .teal.opacity(0.4),
                              spoken: "\(ride.name), \(ride.waitMinutes ?? 0) minute wait, \(walk.map(String.init) ?? "unknown") minute walk",
                              screen: screen) {
                        HStack(spacing: 6) {
                            Text("\(ride.waitMinutes ?? 0) min")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.teal)
                            if let walk {
                                Label("\(walk)m", systemImage: "figure.walk")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func nearbyShort(excluding: Set<String>, me: CLLocationCoordinate2D?) -> [DisplayRide] {
        guard me != nil else { return [] }
        let candidates = rides.map { ride in
            (id: ride.id, waitMinutes: ride.waitMinutes, isOperating: ride.isOperating, walkMinutes: ride.walkMinutes(from: me))
        }
        let byId = Dictionary(rides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return NearbyShort.pick(rides: candidates, excluding: excluding).compactMap { byId[$0] }
    }
}

private struct RideStrip<Cards: View>: View {
    let title: String
    let icon: String
    let color: Color
    @ViewBuilder let cards: Cards

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(color)
                Text(title).foregroundStyle(.primary)
            }
            .font(.subheadline.weight(.bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) { cards }
                    .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }
}

private struct StripCard<Detail: View>: View {
    let ride: DisplayRide
    var isMustDo = false
    var width: CGFloat = 140
    let border: Color
    let spoken: String
    let screen: MapScreenState
    @ViewBuilder let detail: Detail

    var body: some View {
        Button { screen.selectedRide = ride } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 4) {
                    if isMustDo {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                    }
                    Text(ride.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                detail
            }
            .frame(width: width, alignment: .leading)
            .frame(minHeight: 78)
            .padding(12)
            .background(Color(.systemBackground).shadow(.drop(color: .black.opacity(0.08), radius: 3, y: 1)),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(border, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }
}
