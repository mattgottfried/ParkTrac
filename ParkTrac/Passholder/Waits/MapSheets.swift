import SwiftData
import SwiftUI

/// What the map's More menu opens
struct MapSheetContent: View {
    let sheet: MapSheet
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let resort = appState.selectedResort
        switch sheet {
        case .tipBoard:   TipBoardView()
        case .wrapUp:     ParkWrapUpSheet(screen: screen, resort: resort)
        case .bingo:      ParkBingoScreen(resort: resort)
        case .passPrices: PassPricesSheet()
        case .shows:
            ClosableSheet(title: "Shows") {
                ShowsListView(shows: viewModel.currentShows, theme: resort.theme, timeZone: resort.timeZone, resort: resort,
                              parkName: { id in viewModel.currentParks.first { $0.id == id }?.name ?? "" })
            }
        case .hours:
            if let park = viewModel.filterPark {
                ParkHoursSheet(park: park, schedule: viewModel.schedulesByPark[park.id] ?? [], theme: resort.theme, timeZone: resort.timeZone)
            }
        }
    }
}

private struct ClosableSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Today's Lightning Lane or Express prices for each park
private struct PassPricesSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    /// nil while they load
    @State private var parks: [(name: String, prices: [PassPrice])]?

    var body: some View {
        ClosableSheet(title: "\(appState.selectedResort.returnPassNames.section) Prices") {
            List {
                if let parks, !parks.isEmpty {
                    ForEach(parks, id: \.name) { park in
                        Section(park.name) {
                            ForEach(park.prices) { Text($0.shortText).monospacedDigit() }
                        }
                    }
                    Link(ParkyCredit.text, destination: ParkyCredit.url).font(.footnote)
                } else if parks != nil {
                    ContentUnavailableView("No Prices Yet", systemImage: "bolt", description: Text("Today's prices aren't posted, or couldn't be loaded."))
                } else {
                    ThinkingOrb(size: 24).frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
        }
        .task {
            var found: [(name: String, prices: [PassPrice])] = []
            for park in viewModel.currentParks {
                guard let key = ParkyParks.key(forParkName: park.name) else { continue }
                let prices = await ParkyClient.shared.passPrices(park: key, date: EpicDay.key(.now))
                if !prices.isEmpty { found.append((park.name, prices)) }
            }
            if !Task.isCancelled { parks = found }
        }
    }
}

// MARK: - Bingo and "One last ride?"

/// Worked out from the resort's ride logs, newest first.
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
        let progress = ParkBingo.progress(roster: roster, riddenThisTrip: Set(trip.map(\.officialName)))
        return (title, progress.ridden, progress.remaining)
    }

    /// Short waits on rides you haven't logged yet today
    static func wrapUpPicks(viewModel: WaitTimesViewModel, logs: [RideLog]) -> [DisplayRide] {
        let riddenToday = RideCatalog.withAllIds(Set(logs.prefix { Calendar.current.isDateInToday($0.riddenAt) || $0.riddenAt > .now }.map(\.rideId)))
        let picks = ParkWrapUp.picks(rides: viewModel.allRides.map { (id: $0.id, waitMinutes: $0.waitMinutes, isOperating: $0.isOperating) },
                                     riddenTodayIds: riddenToday)
        let byId = Dictionary(viewModel.allRides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return picks.compactMap { byId[$0] }
    }
}

/// The Bingo sheet for what the map is showing.
private struct ParkBingoScreen: View {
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
        } else {
            ClosableSheet(title: "Ride Bingo") {
                ContentUnavailableView("No Rides Yet", systemImage: "checklist", description: Text("The list of rides hasn't loaded."))
            }
        }
    }
}

/// Short waits on rides not yet logged today, offered as the park's close approaches.
private struct ParkWrapUpSheet: View {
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
        ClosableSheet(title: "One Last Ride?") {
            List {
                if rides.isEmpty {
                    ContentUnavailableView("All Caught Up", systemImage: "checkmark.circle",
                                           description: Text("Nothing short that you haven't ridden today."))
                }
                ForEach(rides) { ride in
                    Button {
                        dismiss()
                        screen.openAfterSheet = ride.id
                    } label: {
                        LabeledContent(ride.name, value: "\(ride.waitMinutes ?? 0) min").foregroundStyle(.primary)
                    }
                }
            }
        }
    }
}
