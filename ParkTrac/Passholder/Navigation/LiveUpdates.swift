import SwiftUI
import SwiftData

/// Loads wait times and does everything that follows each refresh: alerts, recorded waits, rain,
/// predictions, today's plan. Invisible and always there, so it works whichever tab is showing.
struct LiveUpdates: View {
    /// A tab that shows live information is open. Elsewhere, refreshing stops unless a watch needs it.
    let isLive: Bool

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    private let location = LocationService.shared
    /// "<parkId>-<openingTime>" of the rope-drop activity we last started —
    /// prevents the 60s auto-refresh from restarting it every cycle.
    @State private var lastRopeDropKey: String?

    private struct Load: Equatable {
        let resort: ParkGroup
        let isLive: Bool
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: Load(resort: appState.selectedResort, isLive: isLive)) { await load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { location.stop() }
                else if phase == .active, isLive { location.startIfAllowed() }
            }
            .onChange(of: viewModel.lastRefreshed) { _, _ in afterRefresh() }
    }

    private func load() async {
        viewModel.selectedGroup = appState.selectedResort
        guard isLive else {
            // Keep refreshing on other tabs while a Lightning Lane or reopen watch is running
            if !LightningLaneWatchService.shared.hasActiveWatches
                && !ReopenWatchService.shared.watches.contains(where: \.isToday) {
                viewModel.stopAutoRefresh()
            }
            location.stop()
            return
        }
        location.startIfAllowed()
        // Just refreshed? Then coming back to this tab needn't load everything again
        if viewModel.allRides.isEmpty || viewModel.lastRefreshed.map({ Date.now.timeIntervalSince($0) > 30 }) ?? true {
            // Its own task: leaving the tab mid-load shouldn't cancel it and read as "couldn't load"
            await Task { await viewModel.loadAllParks() }.value
        }
        guard !Task.isCancelled else { return }
        viewModel.startAutoRefresh()
    }

    private func afterRefresh() {
        NotificationService.shared.checkAlerts(
            rides: viewModel.allRides, context: context, resort: viewModel.selectedGroup,
            parkNames: Dictionary(viewModel.currentParks.map { ($0.id, $0.name) },
                                  uniquingKeysWith: { first, _ in first }))
        WaitTimeRecorder.shared.record(rides: viewModel.allRides, context: context)
        let liveRides = viewModel.allRides
        let mustDos = appState.savedWishes
        Task { await GoodTimeService.shared.update(rides: liveRides, mustDo: mustDos) }
        // Must-Do down / back-up alerts (server pushes when Instant Alerts is on)
        MustDoDownService.shared.update(rides: viewModel.allRides, mustDo: appState.savedWishes,
                                        resort: viewModel.selectedGroup, context: context,
                                        parkName: { id in viewModel.currentParks.first { $0.id == id }?.name ?? "" })
        // Community wait history (server) — once per park per day
        let historyParks = viewModel.currentParks.map(\.id)
        let historyZone = viewModel.selectedGroup.timeZone
        let parks = viewModel.currentParks
        // What each ride's card says about the rest of the day, again as the typical waits and the
        // predictions come in
        Task { await RideOutlooks.shared.update(rides: liveRides, parks: parks) }
        Task {
            await CommunityHistoryService.shared.refreshIfNeeded(parkIds: historyParks, timeZone: historyZone)
            await RideOutlooks.shared.update(rides: viewModel.allRides, parks: viewModel.currentParks)
        }
        // Rain plan: hourly rain chance (≤ every 30 min) + the once-a-day heads-up
        let rainResort = viewModel.selectedGroup
        Task { await RainForecastService.shared.refreshIfNeeded(resort: rainResort) }
        // Parky: ride reliability + lightning / storm conditions (client-cached)
        let parkyParks = viewModel.currentParks.map(\.id)
        Task {
            await ParkyStore.shared.refresh(parkIds: parkyParks)
            await ParkyStore.shared.loadPredictions(parkIds: parkyParks, day: .now)
            await RideOutlooks.shared.update(rides: viewModel.allRides, parks: viewModel.currentParks)
        }
        // Epic Universe watch list (≤ every 15 min, only while dates are watched)
        Task { await EpicAvailabilityService.shared.checkIfDue() }
        // Morning briefing: one consolidated weather/crowd/top-pick notification per trip morning
        Task { await CrowdHistoryService.shared.refreshIfNeeded(resort: rainResort) }
        let currentHour = Calendar.current.component(.hour, from: .now)
        let morningMustDo = viewModel.allRides
            .filter { appState.wishList.contains($0.id) && $0.isOperating }
            .compactMap { ride -> (name: String, wait: Int)? in ride.waitMinutes.map { (name: ride.name, wait: $0) } }
            .min { $0.wait < $1.wait }
        MorningBriefingService.shared.checkAndFire(
            resort: rainResort,
            isWet: RainForecastService.shared.wetHours(for: rainResort).contains(currentHour),
            isHot: HeatForecastService.shared.hotHours(for: rainResort).contains(currentHour),
            crowdLevel: CrowdHistoryService.shared.days(for: rainResort).map { CrowdHistory.level(for: .now, resort: rainResort, data: $0) },
            mustDoPick: morningMustDo,
            trip: TripService.shared.trip)
        // Today's plan re-plans from here and now
        ItineraryService.shared.replan(viewModel: viewModel, resort: viewModel.selectedGroup,
                                       location: location.userCoordinate, context: context)
        syncRopeDropActivity()
        // Schedules may have just loaded — (re)arm the "parks close soon" car reminder
        ParkingReminder.refresh(resort: viewModel.selectedGroup,
                                schedule: viewModel.todaySchedule(forResort: viewModel.selectedGroup))
    }

    /// Starts a park-opening (rope drop) countdown Live Activity for the
    /// currently selected park when its operating opening time is still in the
    /// future. Called after every refresh; a per-(park, day)
    /// key guards against restarting the activity on every refresh cycle.
    /// Once the opening passes, the activity is left to go stale naturally.
    private func syncRopeDropActivity() {
        guard let park = viewModel.filterPark ?? viewModel.currentParks.first else { return }
        let schedule = viewModel.todaySchedule(for: park)
        guard let operatingDay = schedule.first(where: { $0.type == "OPERATING" || $0.type == nil }),
              let opening = operatingDay.openingDate,
              opening > .now
        else { return }
        let key = "\(park.id)-\(opening.timeIntervalSince1970)"
        guard key != lastRopeDropKey else { return }
        lastRopeDropKey = key
        LiveActivityManager.startRopeDrop(parkName: park.name, openingTime: opening,
                                          resortRaw: viewModel.selectedGroup.rawValue)
    }
}
