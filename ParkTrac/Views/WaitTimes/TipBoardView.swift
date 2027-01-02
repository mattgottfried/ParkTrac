import SwiftUI

/// Genie-style Tip Board: your Must-Dos and plan picks with the wait now, what it usually is
/// at this time, and the best time left today.
struct TipBoardView: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    @State private var rows: [TipBoard.Row] = []
    @State private var hasLoaded = false
    @State private var llValue: LightningLaneValue.Summary?
    /// Park name → today's return-pass prices (Parky, Orlando only)
    @State private var passPrices: [(park: String, prices: [PassPrice])] = []

    private var goodNow: [TipBoard.Row] { rows.filter(\.isGoodNow) }
    private var others: [TipBoard.Row] { rows.filter { !$0.isGoodNow } }

    var body: some View {
        NavigationStack {
            List {
                if let llValue, !llValue.isEmpty {
                    Section {
                        lightningLaneValueCard(llValue)
                    }
                }
                if !passPrices.isEmpty {
                    Section {
                        ForEach(passPrices, id: \.park) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.park).font(.caption.weight(.semibold))
                                Text(entry.prices.map(\.shortText).joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption2)
                    } header: {
                        Text("\(appState.selectedResort.returnPassNames.section) Prices Today")
                    }
                }
                if rows.isEmpty && !hasLoaded {
                    ThinkingOrb(size: 24)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if rows.isEmpty {
                    ContentUnavailableView {
                        Label("No Picks Yet", systemImage: "star")
                    } description: {
                        Text("Star rides as Must-Do, or start a plan in the Smart Planner, and they'll show up here with the best time to go.")
                    }
                } else {
                    if !goodNow.isEmpty {
                        Section {
                            ForEach(goodNow) { row(for: $0) }
                        } header: {
                            Label("Good Time Now", systemImage: "arrow.down.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                    if !others.isEmpty {
                        Section("Your Picks") {
                            ForEach(others) { row(for: $0) }
                        }
                    }
                }
            }
            .navigationTitle("Tip Board")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            // Again after every refresh
            .task(id: viewModel.lastRefreshed) { await rebuild() }
            .task { await loadPassPrices() }
        }
    }

    private func loadPassPrices() async {
        let today = EpicDay.key(.now)
        var out: [(park: String, prices: [PassPrice])] = []
        for park in viewModel.currentParks {
            guard let key = ParkyParks.key(forParkName: park.name) else { continue }
            let prices = await ParkyClient.shared.passPrices(park: key, date: today)
            if !prices.isEmpty { out.append((park.name, prices)) }
        }
        passPrices = out
    }

    /// "Worth it today?" — real minutes saved and any real paid cost across your picks' current
    /// Lightning Lane returns. No made-up verdict, just the numbers.
    private func lightningLaneValueCard(_ value: LightningLaneValue.Summary) -> some View {
        let passSection = appState.selectedResort.returnPassNames.section
        return VStack(alignment: .leading, spacing: 6) {
            Label("\(passSection) Today", systemImage: "bolt.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.yellow)
            Text("~\(value.totalMinutesSaved) min saved across \(value.rides.count) ride\(value.rides.count == 1 ? "" : "s") right now")
                .font(.subheadline)
            if let best = LightningLaneValue.bestPick(value) {
                Label("Best pick: \(best.name) — ~\(best.minutesSaved) min saved\(best.cost.map { " (\($0, format: .currency(code: appState.selectedResort.currencyCode)))" } ?? "")",
                      systemImage: "star.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
            if value.hasPaidRides {
                Text("Includes \(value.totalCost, format: .currency(code: appState.selectedResort.currencyCode)) in paid \(passSection)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Based on today's standby waits vs. a typical \(LightningLaneValue.assumedLLWaitMinutes)-minute \(passSection) wait — updates as waits change.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func row(for row: TipBoard.Row) -> some View {
        Button {
            dismiss()
            DeepLinkRouter.shared.open(.ride(id: row.id))
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if row.isMustDo { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
                        Text(row.name).font(.body.weight(.semibold)).lineLimit(2)
                    }
                    Text(caption(for: row))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if row.isOperating, let wait = row.waitNow {
                    VStack(spacing: 0) {
                        Text("\(wait)")
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(row.isGoodNow ? Color.green : Color.primary)
                        Text("min").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Closed").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    /// "Usually ~70 now · Best today: 8pm (~20)"
    private func caption(for row: TipBoard.Row) -> String {
        var parts: [String] = []
        if let usual = row.usualNow { parts.append("Usually ~\(usual) now") }
        if let hour = row.bestHour, let wait = row.bestWait {
            parts.append("Best today: \(PlannerAI.hourLabel(hour)) (~\(wait))")
        }
        return parts.isEmpty ? "Not enough history yet — shows up after a few visits" : parts.joined(separator: " · ")
    }

    @MainActor
    private func rebuild() async {
        let resort = appState.selectedResort
        let planIds = Set(ItineraryService.shared.active(for: resort)?.rides.map(\.id) ?? [])
        let ids = planIds.union(appState.mustDos(in: viewModel.allRides).map(\.id))
        let rides = viewModel.allRides.filter { ids.contains($0.id) }
        guard !rides.isEmpty else { rows = []; llValue = nil; hasLoaded = true; return }

        let parks = viewModel.parksByGroup[resort] ?? []
        let planRides = await PlanInputs.planRides(rides, parks: parks, fallbackParkName: parks.first?.name ?? "")
        let profiles = Dictionary(planRides.map { ($0.id, $0.waitByHour) }, uniquingKeysWith: { a, _ in a })
        let history = await WaitHistoryStore.shared.samples(for: ids, days: 14)
        guard !Task.isCancelled else { return }
        let nowHour = Calendar.current.component(.hour, from: .now)
        let closeHour = parks.flatMap { viewModel.todaySchedule(for: $0) }
            .filter { !$0.isTicketedEvent }.compactMap(\.closingDate).max()
            .map { Calendar.current.component(.hour, from: $0) } ?? 22

        rows = rides.map { ride -> TipBoard.Row in
            let best = TipBoard.best(profile: profiles[ride.id] ?? [:], fromHour: nowHour, untilHour: closeHour)
            return TipBoard.Row(id: ride.id, name: ride.name, waitNow: ride.waitMinutes, isOperating: ride.isOperating,
                                usualNow: GoodTimeToRide.usual(
                                    samples: history[ride.id] ?? [],
                                    community: CommunityHistoryService.shared.waitsByHour(
                                        rideId: ride.id, parkId: ride.parkId)[nowHour])?.minutes,
                                bestHour: best?.hour, bestWait: best?.wait,
                                isMustDo: appState.wishList.contains(ride.id))
        }
        .sorted { a, b in
            if a.isMustDo != b.isMustDo { return a.isMustDo }
            return a.name < b.name
        }
        hasLoaded = true
        let showsReturnTimes = ReturnTimeAvailability.showsReturnTime(resort: resort, expressType: appState.universalExpressType)
        llValue = showsReturnTimes ? LightningLaneValue.summary(rides: rides.map {
            (name: $0.name, standbyWait: $0.isOperating ? $0.waitMinutes : nil, multiPass: $0.multiPass, singlePass: $0.singlePass)
        }) : nil
    }
}
