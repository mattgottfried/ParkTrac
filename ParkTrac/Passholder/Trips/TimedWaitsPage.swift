import SwiftUI
import SwiftData

/// The rides you timed: the latest ones, then each ride's average against its sign.
struct TimedWaitsPage: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \WaitTimerLog.startedAt, order: .reverse) private var allTimers: [WaitTimerLog]
    @Query(filter: #Predicate<RideLog> { $0.actualWaitMinutes != nil && $0.waitMinutes != nil }, sort: \RideLog.riddenAt, order: .reverse)
    private var allTimedRides: [RideLog]

    private static let recentShown = 10

    private struct RideAccuracy {
        let name: String
        let count: Int
        let posted: Double
        let actual: Double
    }

    private func byRide(_ timers: [WaitTimerLog]) -> [RideAccuracy] {
        Dictionary(grouping: timers) { RideCatalog.officialName(feedId: $0.rideId, name: $0.rideName, resortRaw: $0.resort) }.map { name, logs in
            let count = Double(logs.count)
            return RideAccuracy(name: name, count: logs.count,
                                posted: Double(logs.reduce(0) { $0 + $1.postedMinutes }) / count,
                                actual: Double(logs.reduce(0) { $0 + $1.actualMinutes }) / count)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    var body: some View {
        let resort = appState.selectedResort.rawValue
        let recent = Array(allTimedRides.lazy.filter { $0.resort == resort && !UndoDeleteCenter.shared.isHidden($0) }.prefix(Self.recentShown))
        let timers = allTimers.filter { $0.resort == resort }
        LookBackPage(title: "Waits") {
            if recent.isEmpty && timers.isEmpty {
                LookBackEmpty(symbol: "stopwatch", title: "No waits timed yet", detail: "Tap Time My Wait on any ride and it shows here.",
                              button: "Open the Map") { DeepLinkRouter.shared.open(.waitTimes) }
            }
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 11) {
                    CardTitle("Latest")
                    ForEach(recent) { log in
                        WaitComparedRow(name: log.rideName, posted: log.waitMinutes ?? 0, actual: log.actualWaitMinutes ?? 0,
                                        detail: LookBackWords.day(log.riddenAt))
                        if log.persistentModelID != recent.last?.persistentModelID { RowDivider() }
                    }
                }
                .cardStyle()
            }
            if !timers.isEmpty {
                let rides = byRide(timers)
                VStack(alignment: .leading, spacing: 11) {
                    CardTitle("By ride")
                    ForEach(rides, id: \.name) { ride in
                        WaitComparedRow(name: ride.name, posted: Int(ride.posted.rounded()), actual: Int(ride.actual.rounded()),
                                        detail: "Timed \(LookBackWords.count(ride.count, "time"))")
                        if ride.name != rides.last?.name { RowDivider() }
                    }
                }
                .cardStyle()
            }
        }
    }
}

private struct WaitComparedRow: View {
    let name: String
    let posted: Int
    let actual: Int
    let detail: String

    private var difference: String {
        if actual == posted { return "Same" }
        return "\(abs(actual - posted)) min \(actual < posted ? "less" : "more")"
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).type(16.5, .semibold).lineLimit(2)
                Text("\(detail), posted \(posted) min, waited \(actual)").type(13.5).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(difference).type(16, .bold, .rounded).monospacedDigit().fixedSize()
                .foregroundStyle(actual < posted ? Theme.gain : actual > posted ? Theme.loss : Color.primary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}
