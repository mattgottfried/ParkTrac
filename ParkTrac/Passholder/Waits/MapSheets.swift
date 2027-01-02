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
            ShowsListView(shows: viewModel.currentShows, place: viewModel.filterPark.map { ParkLine.name($0.name) },
                          timeZone: resort.timeZone, resort: resort,
                          parkNames: Dictionary(viewModel.currentParks.map { ($0.id, ParkLine.name($0.name)) }, uniquingKeysWith: { a, _ in a }))
        case .hours:
            if let park = viewModel.filterPark {
                ParkHoursSheet(park: park, schedule: viewModel.schedulesByPark[park.id] ?? [], timeZone: resort.timeZone)
            }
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
    static func bingo(viewModel: WaitTimesViewModel, logs: [RideLog]) -> (place: String, ridden: [String], remaining: [String])? {
        let park = viewModel.filterPark
        let roster = viewModel.rideRoster(for: park)
        guard !roster.isEmpty else { return nil }
        let place = park.map { ParkLine.name($0.name) } ?? "Every park at \(viewModel.selectedGroup.rawValue)"
        let trip = VisitTripGrouper.latestTripLogs(newestFirst: logs)
            .filter { park == nil || $0.parkName == park?.name }
        let progress = ParkBingo.progress(roster: roster, riddenThisTrip: Set(trip.map(\.officialName)))
        return (place, progress.ridden, progress.remaining)
    }

    /// Short waits on rides you haven't logged yet today, in one park or the whole resort
    static func wrapUpPicks(viewModel: WaitTimesViewModel, logs: [RideLog], parkId: String?) -> [DisplayRide] {
        let rides = viewModel.allRides.filter { parkId == nil || $0.parkId == parkId }
        let riddenToday = RideCatalog.withAllIds(Set(logs.prefix { Calendar.current.isDateInToday($0.riddenAt) || $0.riddenAt > .now }.map(\.rideId)))
        let picks = ParkWrapUp.picks(rides: rides.map { (id: $0.id, waitMinutes: $0.waitMinutes, isOperating: $0.isOperating) },
                                     riddenTodayIds: riddenToday)
        let byId = Dictionary(rides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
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
            ParkBingoSheet(place: bingo.place, ridden: bingo.ridden, remaining: bingo.remaining,
                           byType: TypeBingo.progress(roster: known.map { (name: $0.name, type: $0.info.type) },
                                                      riddenThisTrip: Set(bingo.ridden)),
                           byThrill: ThrillBingo.progress(roster: known.map { (name: $0.name, level: $0.info.thrill) },
                                                          riddenThisTrip: Set(bingo.ridden)))
        } else {
            SheetPage(title: "Ride Bingo") {
                EmptyStateCard(title: "No Rides Yet", detail: "The list of rides hasn't loaded.", symbol: "checklist")
            }
            .presentationDetents([.medium, .large])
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
        // The park you're in, else the one on the map, else every park with its name on each ride
        let park = LocationService.shared.nearestPark(from: viewModel.currentParks) ?? viewModel.filterPark
        let rides = TripProgress.wrapUpPicks(viewModel: viewModel, logs: logs, parkId: park?.id)
        SheetPage(title: "One Last Ride?", subtitle: subtitle(park)) {
            if rides.isEmpty {
                EmptyStateCard(title: "All Caught Up", detail: "Nothing short that you haven't ridden today.", symbol: "checkmark.circle")
            } else {
                VStack(spacing: 9) {
                    ForEach(rides) { ride in
                        if ride.id != rides.first?.id { RowDivider(inset: 60) }
                        Button {
                            dismiss()
                            screen.openAfterSheet = ride.id
                        } label: { row(ride, showsPark: park == nil) }
                        .buttonStyle(.plain)
                    }
                }
                .cardStyle()
                if rides.contains(where: { viewModel.parkyParkIds.contains($0.parkId) }) { ParkyCreditLink() }
            }
        }
        .presentationDetents([.height(640), .large])
    }

    private func subtitle(_ park: ParkEntity?) -> String {
        let short = "Short waits you haven't ridden today."
        let schedule = park.map { viewModel.todaySchedule(for: $0) } ?? viewModel.todaySchedule(forResort: viewModel.selectedGroup)
        guard let minutes = ClosingSoon.minutesUntilClose(schedule: schedule, now: WaitClock.now) else { return short }
        return "\(short) \(park.map { ParkLine.name($0.name) } ?? "The last park") closes in \(minutes) min."
    }

    private func row(_ ride: DisplayRide, showsPark: Bool) -> some View {
        HStack(spacing: 14) {
            WaitSquare(minutes: ride.waitMinutes, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(ride.name).type(17, .semibold).fixedSize(horizontal: false, vertical: true)
                if showsPark, let park = viewModel.currentParks.first(where: { $0.id == ride.parkId }) {
                    Text(ParkLine.name(park.name)).type(13.5).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            RowChevron()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
