import SwiftUI
import SwiftData

/// Logs a ride with one tap; the info button opens the full form (wait, notes, photo).
struct RideLogView: View {
    var prefill = LogPrefill()
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    @Query private var recentLogs: [RideLog]
    @State private var search = ""
    @State private var detailRide: DisplayRide?
    @State private var errorText: String?

    init(prefill: LogPrefill = LogPrefill(), onDone: @escaping () -> Void) {
        self.prefill = prefill
        self.onDone = onDone
        var descriptor = FetchDescriptor<RideLog>(sortBy: [SortDescriptor(\.riddenAt, order: .reverse)])
        descriptor.fetchLimit = 60
        _recentLogs = Query(descriptor)
    }

    /// A ride you can log: from the park's list, or one you've logged before
    private struct Choice: Identifiable {
        let id: String
        let name: String
        let parkId: String
        let parkName: String
        var ride: DisplayRide?
    }

    private var resort: ParkGroup { appState.selectedResort }

    private var recents: [Choice] {
        var seen = Set<String>()
        return recentLogs.lazy.filter { $0.resort == resort.rawValue && seen.insert($0.rideId).inserted }.prefix(5).map { log in
            Choice(id: log.rideId, name: log.rideName, parkId: log.parkId, parkName: log.parkName,
                   ride: viewModel.allRides.first { $0.id == log.rideId })
        }
    }

    private var sections: [(park: String, rides: [Choice])] {
        let words = search.split(separator: " ")
        let first = viewModel.filterPark?.id
        return viewModel.currentParks.sorted { ($0.id == first ? 0 : 1, $0.name) < ($1.id == first ? 0 : 1, $1.name) }.compactMap { park in
            let rides = viewModel.allRides
                .filter { ride in ride.parkId == park.id && words.allSatisfy { ride.name.localizedCaseInsensitiveContains($0) } }
                .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
                .map { Choice(id: $0.id, name: $0.name, parkId: park.id, parkName: park.name, ride: $0) }
            return rides.isEmpty ? nil : (park.name, rides)
        }
    }

    var body: some View {
        List {
            if let errorText { InlineNotice(text: errorText, kind: .error) }
            if search.isEmpty, !recents.isEmpty {
                Section("Recent") { ForEach(recents) { row($0) } }
            }
            let sections = sections
            if sections.isEmpty {
                if viewModel.isLoading || viewModel.isLoadingParks {
                    HStack { Spacer(); ThinkingOrb(size: 44); Spacer() }.listRowBackground(Color.clear)
                } else {
                    EmptyStateCard(title: search.isEmpty ? "No ride list yet" : "No matching rides",
                                   detail: search.isEmpty ? "The list loads the first time you're online." : "Check the spelling, or switch resorts.",
                                   symbol: "sparkles")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            ForEach(sections, id: \.park) { section in
                Section(section.park) { ForEach(section.rides) { row($0) } }
            }
        }
        .canvasBackground()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search rides")
        .navigationTitle("Log a Ride")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { ResortMenu() } }
        .sheet(item: $detailRide) { ride in
            LogRideSheet(ride: ride, parkName: viewModel.currentParks.first { $0.id == ride.parkId }?.name ?? "", resort: resort.rawValue)
        }
        .task(id: resort) {
            viewModel.selectedGroup = resort
            if viewModel.allRides.isEmpty { await viewModel.loadAllParks() }
        }
    }

    private func row(_ choice: Choice) -> some View {
        HStack {
            Button { log(choice) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name).foregroundStyle(.primary)
                    if let wait = choice.ride?.waitMinutes, choice.ride?.isOperating == true {
                        Text("\(wait) min posted").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Logs this ride now")
            if let ride = choice.ride {
                Button { detailRide = ride } label: { Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Add details for \(choice.name)")
            }
        }
        .buttonStyle(.borderless)
    }

    private func log(_ choice: Choice) {
        errorText = nil
        let openTime = viewModel.currentParks.first { $0.id == choice.parkId }
            .flatMap { park in viewModel.schedule(for: park, on: .now).first { !$0.isExtraHours && !$0.isTicketedEvent }?.openingDate }
        let ride = choice.ride
        let entry = RideLog(rideId: choice.id, rideName: choice.name, parkId: choice.parkId, parkName: choice.parkName,
                            resort: resort.rawValue, riddenAt: .now, waitMinutes: ride?.isOperating == true ? ride?.waitMinutes : nil,
                            wasGoodTimeDeal: GoodTimeService.shared.deal(for: choice.id) != nil,
                            wasNearRopeDrop: RopeDropLogging.isNearOpen(riddenAt: .now, openTime: openTime))
        let context = context
        do {
            try ActivityLogger.insert([entry], in: context)
            RideMilestoneService.checkMilestones(rideId: choice.id, rideName: choice.name, resort: resort.rawValue, context: context)
            LogCenter.shared.didSave("\(choice.name) logged", detail: choice.parkName, again: .ride) {
                try ActivityLogger.remove([entry], in: context)
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
