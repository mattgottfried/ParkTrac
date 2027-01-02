import CoreLocation
import SwiftData
import SwiftUI

/// What time it is, for everything about waits. Debug builds on a simulator can pretend it's
/// another hour (`-sampleHour 14`), to check the screens after the parks close.
enum WaitClock {
    static var now: Date {
        guard let hour = SampleWaits.hour else { return .now }
        return Calendar.current.date(bySettingHour: hour, minute: 20, second: 0, of: .now) ?? .now
    }
    static var hour: Int { Calendar.current.component(.hour, from: now) }
}

/// Every ride's expected wait by hour today: the same numbers the Smart Planner and Tip Board use.
/// Worked out after each refresh, away from the main thread.
@Observable
final class RideOutlooks {
    static let shared = RideOutlooks()
    private(set) var hours: [String: [Int: Int]] = [:]
    @ObservationIgnored private var run = 0
    private init() {}

    private struct Input {
        let id: String, wait: Int?, curve: [Int: Double], community: [Int: Int], predicted: [Int: Int]
    }

    @MainActor
    func update(rides: [DisplayRide], parks: [ParkEntity]) async {
        run += 1
        let mine = run
        let now = WaitClock.now
        var curves: [String: [Int: Double]] = [:]
        for park in parks {
            for hour in RideProfile.dayHours {
                curves[park.id, default: [:]][hour] = CommunityBaselineService.shared.adjustedHourlyAvg(for: park.name, hour: hour)
            }
        }
        let inputs = rides.filter { $0.isOperating || $0.status == "DOWN" }.map { ride in
            Input(id: ride.id, wait: ride.waitMinutes, curve: curves[ride.parkId] ?? [:],
                  community: CommunityHistoryService.shared.waitsByHour(rideId: ride.id, parkId: ride.parkId),
                  predicted: ParkyStore.shared.predicted(rideId: ride.id, day: .now))
        }
        let history = await WaitHistoryStore.shared.samples(for: Set(inputs.map(\.id)), days: RideProfile.historyDays)
        let found = await Task.detached(priority: .userInitiated) {
            Dictionary(inputs.map { ride in
                (ride.id, RideProfile.waitsByHour(samples: history[ride.id] ?? [], currentWait: ride.wait, now: now, parkCurve: ride.curve,
                                                  community: ride.community, predicted: ride.predicted))
            }, uniquingKeysWith: { first, _ in first })
        }.value
        // A later refresh has started: its answer is the one to show
        guard mine == run, found != hours else { return }
        hours = found
    }
}

/// The rides as the map, the ride card, the list and the ride page show them. `RideBoardFeed`
/// works them out in one place; everyone else reads plain values.
@Observable
final class RideBoard {
    struct Contents: Equatable {
        /// Every ride at the resort
        var all: [RideBrief] = []
        /// What's running where you're looking, best first
        var deck: [RideBrief] = []
        /// The one that earns "Best right now"
        var bestId: String?
    }

    private(set) var contents = Contents()
    @ObservationIgnored private var byId: [String: RideBrief] = [:]

    var deck: [RideBrief] { contents.deck }

    func set(_ new: Contents) {
        byId = Dictionary(new.all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        contents = new
    }

    func brief(_ id: String?) -> RideBrief? {
        _ = contents
        return id.flatMap { byId[$0] }
    }

    /// The last hour you can get in line today (pure)
    static func lastHour(_ schedule: [ParkScheduleDay], now: Date, calendar: Calendar = .current) -> Int {
        let regular = schedule.filter { !$0.isTicketedEvent && !$0.isExtraHours }
        guard let closing = regular.compactMap(\.closingDate).max() else { return 21 }
        // Open past midnight
        if closing > now, !calendar.isDate(closing, inSameDayAs: now) { return 23 }
        return WaitForecast.lastHour(closing: closing, calendar: calendar) ?? 21
    }
}

/// Invisible. Gathers everything a ride's card says and hands it to the board.
struct RideBoardFeed: View {
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query(filter: #Predicate<RideAlert> { $0.isActive }) private var alerts: [RideAlert]

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: contents, initial: true) { _, new in screen.board.set(new) }
    }

    private var contents: RideBoard.Contents {
        // A new refresh is also when the hour can have changed
        _ = viewModel.lastRefreshed
        let now = WaitClock.now, hour = WaitClock.hour
        let parks = Dictionary(viewModel.currentParks.map { park in
            (park.id, (name: park.name, lastHour: RideBoard.lastHour(viewModel.todaySchedule(for: park), now: now)))
        }, uniquingKeysWith: { first, _ in first })
        let outlooks = RideOutlooks.shared.hours, usuals = GoodTimeService.shared.usuals
        let reliability = ParkyStore.shared.reliability
        let me = LocationService.shared.userCoordinate
        let alertsSet = Dictionary(alerts.map { ($0.rideId, $0.thresholdMinutes) }, uniquingKeysWith: { first, _ in first })
        let watched = Set(ReopenWatchService.shared.watches.filter(\.isToday).map(\.rideId))
        let all = viewModel.listedRides.map { ride -> RideBrief in
            let park = parks[ride.parkId]
            let lastHour = park?.lastHour ?? 21
            let hours = outlooks[ride.id] ?? [:]
            let advice = RideAdvice.make(status: ride.status, isOperating: ride.isOperating, wait: ride.waitMinutes, usual: usuals[ride.id]?.minutes,
                                         hours: hours, now: hour, lastHour: lastHour, averageOutage: reliability[ride.id]?.averageOutageMinutes)
            let walk = me.flatMap { me in ride.coordinate.flatMap { WalkEstimate.minutes(from: me, to: $0) } }
            return RideBrief(ride: ride, parkName: park?.name ?? "", advice: advice, walk: walk, isMustDo: appState.wishList.contains(ride.id),
                             ahead: hour > lastHour ? [] : (hour...lastHour).compactMap { h in hours[h].map { .init(hour: h, wait: $0) } },
                             alertAt: alertsSet[ride.id], isWatchingReopen: watched.contains(ride.id))
        }
        let focus = viewModel.filterPark?.id, timing = appState.activeTimerRideId
        let deck = RideOrder.sorted(all.filter { ride in
            if ride.id == timing { return true }
            guard focus == nil || ride.ride.parkId == focus, !screen.mustDoOnly || ride.isMustDo else { return false }
            return ride.advice.call != .closed && ride.advice.call != .noSignal
        }, by: .best)
        return .init(all: all, deck: deck, bestId: RideOrder.bestId(deck))
    }
}
