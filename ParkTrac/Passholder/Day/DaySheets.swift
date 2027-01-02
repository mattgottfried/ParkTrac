import SwiftUI

// The pages behind My Day's short rows: what's being watched, and the hotel's buses.

/// Every watch set today at this resort, with a way to stop each.
struct DayWatchesSheet: View {
    let resort: ParkGroup
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let returns = LightningLaneWatchService.shared.watches.filter { $0.isToday && $0.resort == resort }
        let reopens = ReopenWatchService.shared.watches.filter { $0.isToday && $0.resortRaw == resort.rawValue }
        let count = Set((returns.map(\.rideId) + reopens.map(\.rideId)).map(RideCatalog.key)).count
        SheetPage(title: count == 0 ? "Watching" : "Watching \(DayWords.count(count, "Ride"))", subtitle: "You get an alert, then you do the booking") {
            if count == 0 {
                Text("Nothing is being watched now. Set an alert from a ride's page.").type(16).foregroundStyle(.secondary)
            }
            if !returns.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(resort.returnPassNames.section)
                    ForEach(returns) { watch in
                        if watch.id != returns.first?.id { RowDivider() }
                        row(watch.rideName, "Alert if a return opens \(DayWords.spelledOut(watch.windowText))", now: current(watch)) {
                            LightningLaneWatchService.shared.remove(id: watch.id)
                        }
                    }
                }
                .cardStyle()
                SmallPrint("Book in the \(resort.shortName) app when an alert arrives.")
            }
            if !reopens.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle("Reopening")
                    ForEach(reopens) { watch in
                        if watch.id != reopens.first?.id { RowDivider() }
                        row(watch.rideName, "Alert when it's running again", now: nil) { ReopenWatchService.shared.remove(rideId: watch.rideId) }
                    }
                }
                .cardStyle()
            }
            if !viewModel.parkyParkIds.isEmpty, !returns.isEmpty { DayCredit() }
        }
        .presentationDetents([.medium, .large])
    }

    private func current(_ watch: LightningLaneWatch) -> LightningLaneInfo? {
        RideCatalog.live(watch.rideId, in: viewModel.allRides)?.multiPass
    }

    private func row(_ title: String, _ detail: String, now: LightningLaneInfo?, stop: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(17, .semibold)
                Text(detail).type(14).foregroundStyle(.secondary)
                if let now {
                    Text("Now: \(now.shortText(prefix: resort.returnPassNames.short))").type(14, .semibold)
                        .foregroundStyle(now.isAvailable ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                }
            }
            Spacer(minLength: 4)
            Button("Stop", action: stop).buttonStyle(.smallQuiet).accessibilityLabel("Stop watching \(title)")
        }
        .frame(minHeight: 50)
    }
}

/// The next bus to each place from your Disney hotel, refreshed every minute while it shows
/// (Parky, from Disney's own bus tracking).
struct DayBusTimes {
    /// "Disney's Pop Century Resort" → "Pop Century Resort"
    static func short(_ hotel: String) -> String { hotel.replacingOccurrences(of: "Disney's ", with: "") }

    static func minutes(_ bus: BusTimes.Next) -> Int { max(0, Int((bus.departs.timeIntervalSinceNow / 60).rounded())) }

    /// "EPCOT in 6 min, Animal Kingdom in 11"
    static func summary(_ buses: [BusTimes.Next]) -> String {
        buses.prefix(2).enumerated().map { index, bus -> String in
            let wait = minutes(bus), name = ParkLine.name(bus.destination)
            if wait == 0 { return "\(name) now" }
            return index == 0 ? "\(name) in \(wait) min" : "\(name) in \(wait)"
        }
        .joined(separator: ", ")
    }
}

struct DayBusesRow: View {
    let hotel: String
    @State private var next: [BusTimes.Next] = []
    @State private var loaded = false

    var body: some View {
        CardRow(symbol: "bus.fill", title: "Buses from \(DayBusTimes.short(hotel))",
                detail: !next.isEmpty ? DayBusTimes.summary(next) : loaded ? "No buses predicted right now" : "Checking buses")
            .task(id: hotel) {
                while !Task.isCancelled {
                    next = BusTimes.next(stops: await ParkyClient.shared.buses(hotel: hotel))
                    loaded = true
                    try? await Task.sleep(for: .seconds(60))
                }
            }
    }
}

struct DayBusesSheet: View {
    let hotel: String
    @State private var next: [BusTimes.Next] = []
    @State private var loaded = false

    var body: some View {
        SheetPage(title: "Next Buses", subtitle: "From \(DayBusTimes.short(hotel))") {
            VStack(alignment: .leading, spacing: 8) {
                if next.isEmpty {
                    Text(loaded ? "No buses predicted right now." : "Checking buses").type(16).foregroundStyle(.secondary).frame(minHeight: 44)
                }
                ForEach(next) { bus in
                    if bus.id != next.first?.id { RowDivider(inset: 48) }
                    CardRow(symbol: "bus.fill", title: bus.destination, detail: times(bus)) {
                        Text(wait(bus)).type(17, .bold, .rounded).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .cardStyle()
            DayCredit()
        }
        .presentationDetents([.medium, .large])
        .task(id: hotel) {
            while !Task.isCancelled {
                next = BusTimes.next(stops: await ParkyClient.shared.buses(hotel: hotel))
                loaded = true
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func wait(_ bus: BusTimes.Next) -> String {
        let minutes = DayBusTimes.minutes(bus)
        return minutes == 0 ? "Now" : "\(minutes) min"
    }

    private func times(_ bus: BusTimes.Next) -> String {
        let clock = ParkTime.formatter("h:mm a", ParkGroup.disney.timeZone)
        let leaves = "Leaves \(clock.string(from: bus.departs))"
        return bus.arrives.map { "\(leaves), arrives \(clock.string(from: $0))" } ?? leaves
    }
}
