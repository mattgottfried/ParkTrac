import SwiftUI

/// Waits are lowest right at rope drop — for a guest without a return-time pass, being first
/// at the gate for the day's Must-Dos is the single best lever left. This times your starred
/// Must-Dos from the park's opening (nearest-neighbour ordered, since at rope drop everyone's
/// wait is near zero and walking distance is what actually costs you time), reusing the same
/// scheduler the Smart Planner uses for the actual timing.
enum RopeDropPlan {
    /// Nearest-neighbour route through the Must-Dos — nothing about wait time matters yet at
    /// park open, only how far apart they are.
    static func order(_ rides: [PlanRide]) -> [PlanRide] {
        PlanOrdering.lessWalking(rides)
    }
}

struct RopeDropPlanView: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    @State private var stops: [PlannedStop] = []
    @State private var openTime: Date?
    @State private var hasLoaded = false
    @State private var parkName = ""
    @State private var crowdHistory = CrowdHistoryService.shared

    private var resort: ParkGroup { appState.selectedResort }

    private var crowdLevelToday: CrowdLevel? {
        guard let data = crowdHistory.days(for: resort) else { return nil }
        return CrowdHistory.level(for: .now, resort: resort, data: data)
    }

    var body: some View {
        SheetPage(title: "Rope Drop Plan", subtitle: "Your Must-Dos, in walking order") {
            if appState.wishList.isEmpty {
                EmptyStateCard(title: "No Must-Dos yet",
                               detail: "Star a few rides as Must-Do and they show up here, timed from when the park opens.", symbol: "star")
            } else if !hasLoaded {
                ThinkingOrb(size: 24).frame(maxWidth: .infinity, minHeight: 200)
            } else if let openTime {
                gateCard(openTime)
                if stops.isEmpty {
                    EmptyStateCard(title: "Nothing to plan",
                                   detail: "Your Must-Dos may be at a different park, or already sold out for today.", symbol: "questionmark.circle")
                } else {
                    stopsCard
                    SmallPrint("Waits are shortest right at opening, so this order is about walking, not waits.")
                    if creditsParky {
                        Link(ParkyCredit.text, destination: ParkyCredit.url).type(13.5, .semibold).foregroundStyle(Theme.accentText)
                    }
                }
            } else {
                EmptyStateCard(title: "No hours yet",
                               detail: "Today's opening time for \(parkName.isEmpty ? "this park" : shortParkName) isn't published yet.", symbol: "clock")
            }
        }
        .presentationDetents([.fraction(0.72), .large])
        .task { await crowdHistory.refreshIfNeeded(resort: resort) }
        .task { await build() }
    }

    /// "Disney's Hollywood Studios" → "Hollywood Studios"
    private var shortParkName: String {
        let name = ParkLine.name(parkName)
        return name.hasPrefix("Disney's ") ? String(name.dropFirst("Disney's ".count)) : name
    }

    private var creditsParky: Bool {
        viewModel.currentParks.contains { viewModel.parkyParkIds.contains($0.id) }
            || stops.contains { !ParkyStore.shared.predicted(rideId: $0.rideId ?? "", day: .now).isEmpty }
    }

    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// The one time that matters; without a crowd forecast, that's when the park opens
    private func gateCard(_ openTime: Date) -> some View {
        let level = crowdLevelToday
        let arrival = level.map { ArrivalAdvisor.suggestedArrival(openTime: openTime, level: $0) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(arrival == nil ? "\(shortParkName) opens at" : "Be at the gate by").type(15).foregroundStyle(.secondary)
            Text(clock(arrival ?? openTime)).type(38, .bold, .rounded).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let level {
                Text("\(shortParkName) opens at \(clock(openTime)), \(crowdWords(level))").type(15).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The earlier you're through the gate, the better.").type(15).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .combine)
    }

    private func crowdWords(_ level: CrowdLevel) -> String {
        level == .ghost ? "hardly any crowds" : "\(level.rawValue.lowercased()) crowds"
    }

    private var stopsCard: some View {
        VStack(spacing: 8) {
            ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                if index > 0 { RowDivider(inset: 44) }
                stopRow(index: index, stop: stop)
            }
        }
        .cardStyle()
    }

    private func stopRow(index: Int, stop: PlannedStop) -> some View {
        // A stop starts with the walk there; the time shown is when you get in line
        let inLine = stop.start.addingTimeInterval(Double(stop.walkMinutes) * 60)
        let walk = index > 0 && stop.walkMinutes > 0 ? ", \(stop.walkMinutes) min walk" : ""
        return HStack(spacing: 12) {
            Text("\(index + 1)").type(16, .bold, .rounded).foregroundStyle(Theme.accentText)
                .frame(width: 32, height: 32)
                .background(Theme.gold.opacity(0.25), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.title).type(16, .semibold).lineLimit(2)
                Text(clock(inLine) + walk).type(13.5).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 4)
            WaitSquare(minutes: stop.waitMinutes, size: 42)
        }
        .frame(minHeight: 50)
        .accessibilityElement(children: .combine)
    }

    @MainActor
    private func build() async {
        defer { hasLoaded = true }
        guard let park = viewModel.filterPark ?? viewModel.currentParks.first else { return }
        parkName = park.name
        let today = viewModel.schedule(for: park, on: .now)
            .first { !$0.isExtraHours && !$0.isTicketedEvent }
        guard let open = today?.openingDate else { openTime = nil; return }
        openTime = open
        let close = today?.closingDate

        let mustDoRides = viewModel.allRides.filter { appState.wishList.contains($0.id) && $0.parkId == park.id }
        guard !mustDoRides.isEmpty else { stops = []; return }

        let planRides = await PlanInputs.planRides(mustDoRides, parks: viewModel.currentParks,
                                                   fallbackParkName: park.name, resort: resort)
        let ordered = RopeDropPlan.order(planRides)
        let plan = DayPlanBuilder.build(ordered: ordered, fixed: [], start: open, end: close)
        stops = plan.stops
    }
}
