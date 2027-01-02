import SwiftUI

/// Genie-style Tip Board: your Must-Dos and plan picks, split into the ones with a good wait now and
/// the ones that get better later, then what Lightning Lane would save right now.
struct TipBoardView: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    private struct Pick: Identifiable {
        let row: TipBoard.Row
        let ride: DisplayRide
        var id: String { row.id }
    }

    @State private var picks: [Pick] = []
    @State private var hasLoaded = false
    @State private var llValue: LightningLaneValue.Summary?
    @State private var showsPrices = false

    var body: some View {
        let goodNow = picks.filter(\.row.isGoodNow)
        let others = picks.filter { !$0.row.isGoodNow }
        SheetPage(title: "Tip Board", subtitle: "Your Must-Dos and the rides in your plan", spacing: 14) {
            if picks.isEmpty && !hasLoaded {
                ThinkingOrb(size: 24).frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if picks.isEmpty {
                EmptyStateCard(title: "No Picks Yet", detail: "Star rides as Must-Do, or start a plan in the Smart Planner, and they'll show up here with the best time to go.", symbol: "star")
            }
            if !goodNow.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").type(19).foregroundStyle(Theme.gain).accessibilityHidden(true)
                    Text("Good time now").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                }
                card(goodNow)
            }
            if !others.isEmpty {
                PageSection(goodNow.isEmpty ? "Your picks" : "Your other picks")
                card(others)
            }
            lightningLane
            if viewModel.currentParks.contains(where: { viewModel.parkyParkIds.contains($0.id) }) { ParkyCreditLink() }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $showsPrices) { PassPricesSheet() }
        // Again after every refresh
        .task(id: viewModel.lastRefreshed) { await rebuild() }
    }

    // MARK: Your rides

    private func card(_ picks: [Pick]) -> some View {
        VStack(spacing: 11) {
            ForEach(picks) { pick in
                if pick.id != picks.first?.id { RowDivider(inset: 61) }
                Button {
                    dismiss()
                    DeepLinkRouter.shared.open(.ride(id: pick.id))
                } label: { label(pick) }
                .buttonStyle(.plain)
            }
        }
        .cardStyle()
    }

    private func label(_ pick: Pick) -> some View {
        let caption = caption(for: pick.row)
        return HStack(spacing: 13) {
            WaitTile(ride: pick.ride, size: 48, numberSize: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(pick.row.name).type(17, .semibold).lineLimit(2)
                    if pick.row.isMustDo { Image(systemName: "star.fill").type(12).foregroundStyle(Theme.accent) }
                }
                Text(caption).type(13.5).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            RowChevron()
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pick.row.name + (pick.row.isMustDo ? ", Must-Do" : ""))
        .accessibilityValue("\(pick.ride.spokenStatus). \(caption)")
        .accessibilityAddTraits(.isButton)
    }

    /// "Usually about 35 min now" when it's a good time, "Best at 9 PM, about 20 min" when later is better
    private func caption(for row: TipBoard.Row) -> String {
        let usual = row.usualNow.map { "Usually about \($0) min now" }
        if row.isGoodNow {
            if let usual, let minutes = row.usualNow, minutes > (row.waitNow ?? 0) { return usual }
            return "About as short as it gets today"
        }
        if let hour = row.bestHour, let wait = row.bestWait { return "Best at \(RideAdvice.clock(hour)), about \(wait) min" }
        return usual ?? "Not enough history yet"
    }

    // MARK: Lightning Lane

    /// Real minutes saved and any real paid cost across your picks' return times right now. No
    /// verdict, just the numbers.
    @ViewBuilder private var lightningLane: some View {
        let names = appState.selectedResort.returnPassNames
        let hasPrices = viewModel.currentParks.contains { ParkyParks.key(forParkName: $0.name) != nil }
        if let value = llValue, !value.isEmpty, let best = LightningLaneValue.bestPick(value) {
            CardTitle(title: "\(names.section) now") {
                if hasPrices { Button("See Prices") { showsPrices = true } }
            }
            .padding(.top, 4)
            VStack(spacing: 10) {
                figure("Best pick, \(best.name)", best.minutesSaved, best.cost.map { "\(names.paid), \(money($0))" } ?? names.free)
                if value.rides.count > 1 {
                    RowDivider()
                    figure(value.rides.count == 2 ? "Both with a return time" : "All \(value.rides.count) with a return time",
                           value.totalMinutesSaved, value.hasPaidRides ? "\(money(value.totalCost)) in all" : nil)
                }
            }
            .cardStyle()
            SmallPrint("Compared with the lines now, counting \(LightningLaneValue.assumedLLWaitMinutes) min in each \(names.section).")
        } else if hasPrices {
            Button { showsPrices = true } label: {
                CardRow(symbol: "bolt.fill", title: "\(names.section) prices", detail: "What it costs at each park today").cardStyle()
            }
            .buttonStyle(.plain)
        }
    }

    private func figure(_ title: String, _ minutes: Int, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(16)
                if let detail { Text(detail).type(13).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Text("\(minutes) min saved").type(17, .bold, .rounded).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    private func money(_ amount: Double) -> String {
        let places = amount.rounded() == amount ? 0 : 2
        return amount.formatted(.currency(code: appState.selectedResort.currencyCode).precision(.fractionLength(places)))
    }

    @MainActor
    private func rebuild() async {
        let resort = appState.selectedResort
        let planIds = Set(ItineraryService.shared.active(for: resort)?.rides.map(\.id) ?? [])
        let ids = Set(RideCatalog.todaysRides(for: planIds, in: viewModel.allRides).map(\.id)).union(appState.mustDos(in: viewModel.allRides).map(\.id))
        let rides = viewModel.allRides.filter { ids.contains($0.id) }
        guard !rides.isEmpty else { picks = []; llValue = nil; hasLoaded = true; return }

        let parks = viewModel.parksByGroup[resort] ?? []
        let planRides = await PlanInputs.planRides(rides, parks: parks, fallbackParkName: parks.first?.name ?? "")
        let profiles = Dictionary(planRides.map { ($0.id, $0.waitByHour) }, uniquingKeysWith: { a, _ in a })
        let history = await WaitHistoryStore.shared.samples(for: ids, days: 14)
        guard !Task.isCancelled else { return }
        let nowHour = Calendar.current.component(.hour, from: .now)
        let closeHour = parks.flatMap { viewModel.todaySchedule(for: $0) }
            .filter { !$0.isTicketedEvent }.compactMap(\.closingDate).max()
            .map { Calendar.current.component(.hour, from: $0) } ?? 22

        picks = rides.map { ride -> Pick in
            let best = TipBoard.best(profile: profiles[ride.id] ?? [:], fromHour: nowHour, untilHour: closeHour)
            let row = TipBoard.Row(id: ride.id, name: ride.name, waitNow: ride.waitMinutes, isOperating: ride.isOperating,
                                usualNow: GoodTimeToRide.usual(
                                    samples: history[ride.id] ?? [],
                                    community: CommunityHistoryService.shared.waitsByHour(
                                        rideId: ride.id, parkId: ride.parkId)[nowHour])?.minutes,
                                bestHour: best?.hour, bestWait: best?.wait,
                                isMustDo: appState.wishList.contains(ride.id))
            return Pick(row: row, ride: ride)
        }
        .sorted { a, b in
            if a.row.isMustDo != b.row.isMustDo { return a.row.isMustDo }
            return a.ride.name < b.ride.name
        }
        hasLoaded = true
        let showsReturnTimes = ReturnTimeAvailability.showsReturnTime(resort: resort, expressType: appState.universalExpressType)
        llValue = showsReturnTimes ? LightningLaneValue.summary(rides: rides.map {
            (name: $0.name, standbyWait: $0.isOperating ? $0.waitMinutes : nil, multiPass: $0.multiPass, singlePass: $0.singlePass)
        }) : nil
    }
}
