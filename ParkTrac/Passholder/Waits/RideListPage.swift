import SwiftData
import SwiftUI

/// The list's filters, saved across launches
struct RideListFilters: DynamicProperty {
    @AppStorage("hideClosedRides") var hideClosed: Bool = false
    @AppStorage("singleRiderOnly") var singleRiderOnly: Bool = false
    /// 0 = no limit
    @AppStorage("maxWaitFilter") var maxWait: Int = 0

    func isActive(at resort: ParkGroup) -> Bool { hideClosed || maxWait > 0 || (singleRiderOnly && resort == .universal) }

    func clear() {
        hideClosed = false
        maxWait = 0
        singleRiderOnly = false
    }

    func shows(_ brief: RideBrief, resort: ParkGroup) -> Bool {
        let ride = brief.ride
        if hideClosed && !ride.isOperating && !ride.isUnposted && ride.status != "DOWN" { return false }
        if maxWait > 0 {
            guard ride.isOperating else { return false }
            if let wait = ride.waitMinutes, wait > maxWait { return false }
        }
        // Only Universal's rides are known to have one
        return !singleRiderOnly || resort != .universal || RideMetadata.hasSingleRider(name: ride.officialName, resort: resort)
    }
}

/// All rides: every ride where you're looking, with what to do about it and how the rest of its
/// day looks.
struct RideListPage: View {
    let screen: MapScreenState
    @AppStorage("rideListSort") private var sort: RideListSort = .best
    @State private var search = ""
    @State private var isSearching = false
    @FocusState private var isTyping: Bool
    private var filters = RideListFilters()
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.waits) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.tabBarRoom) private var tabBarRoom

    init(screen: MapScreenState) { self.screen = screen }

    private var rides: [RideBrief] {
        let focus = viewModel.filterPark?.id, resort = appState.selectedResort
        return RideOrder.sorted(screen.board.contents.all.filter { brief in
            (focus == nil || brief.ride.parkId == focus) && (!screen.mustDoOnly || brief.isMustDo) && filters.shows(brief, resort: resort)
                && (search.isEmpty || brief.name.localizedCaseInsensitiveContains(search))
        }, by: sort)
    }

    var body: some View {
        let rides = rides
        // Every row's bars share one scale, so a tall bar is a long wait wherever it is
        let tallest = max(45, rides.flatMap { $0.ahead.map(\.wait) }.max() ?? 0)
        let parkName = viewModel.filterPark == nil && viewModel.currentParks.count > 1
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    header.padding(.horizontal, 16).id("top")
                    Section {
                        if rides.isEmpty {
                            empty
                        } else {
                            if search.isEmpty { NextUpCard(resort: appState.selectedResort, look: .list, listed: Set(rides.map(\.id))).padding(.horizontal, 16).padding(.bottom, 12) }
                            ForEach(rides) { brief in
                                RideRow(brief: brief, tallest: tallest, showsPark: parkName, screen: screen)
                            }
                        }
                    } header: { controls(showsNow: rides.contains { $0.ahead.count > 1 }) }
                }
                .padding(.bottom, tabBarRoom + 16)
            }
            .scrollDismissesKeyboard(.immediately)
            .modifier(PullDownToClose(close: close))
            .onChange(of: screen.openRideId) { _, open in if open != nil { isTyping = false } }   // or it covers the ride's page
            .onChange(of: DeepLinkRouter.shared.waitTimesReselectCount) { _, _ in withAnimation { proxy.scrollTo("top", anchor: .top) } }
        }
        .background(palette.page.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: sort)
        .sensoryFeedback(.selection, trigger: screen.mustDoOnly)
        .accessibilityAction(.escape) { close() }
    }

    private func close() {
        isTyping = false
        withAnimation(.snappy(duration: 0.3)) { screen.showsList = false }
    }

    // MARK: Top

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("All rides").type(30, .bold, .serif).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button {
                    isSearching.toggle()
                    isTyping = isSearching
                    if !isSearching { search = "" }
                } label: { RoundIcon(name: isSearching ? "xmark" : "magnifyingglass") }
                    .background(palette.raised, in: Circle())
                    .accessibilityLabel(isSearching ? "Close search" : "Search rides")
                RideFilterMenu(sort: $sort)
                Button { close() } label: { RoundIcon(name: "map") }
                    .background(palette.raised, in: Circle())
                    .accessibilityLabel("Back to the map")
                    .accessibilityIdentifier("backToMap")
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text(place).type(15).foregroundStyle(WaitsPalette.soft)
            ListFacts()
            if isSearching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(WaitsPalette.soft).accessibilityHidden(true)
                    TextField("Ride name", text: $search).focused($isTyping).autocorrectionDisabled().submitLabel(.done)
                    if !search.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).foregroundStyle(WaitsPalette.soft)
                    }
                }
                .type(16)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(palette.raised, in: Capsule())
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Magic Kingdom, open 9 AM to 10 PM"
    private var place: String {
        guard let park = viewModel.filterPark else { return "Every park at \(appState.selectedResort.rawValue)" }
        let hours = ParkLine.hours(viewModel.todaySchedule(for: park), now: WaitClock.now, timeZone: appState.selectedResort.timeZone)
        return ParkLine.name(park.name) + (hours.map { ", " + $0.prefix(1).lowercased() + $0.dropFirst() } ?? "")
    }

    private func controls(showsNow: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(RideListSort.main) { item in
                        let isOn = sort == item
                        Button { withAnimation(.snappy(duration: 0.25)) { sort = item } } label: {
                            Text(item.label)
                                .type(15, isOn ? .bold : .medium)
                                .foregroundStyle(isOn ? WaitsPalette.onGold : WaitsPalette.ink)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background { if isOn { Capsule().fill(WaitsPalette.gold) } }
                                .contentShape(Capsule())
                        }
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(palette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.edge))
                Button { withAnimation(.snappy(duration: 0.25)) { screen.mustDoOnly.toggle(); screen.cardId = nil } } label: {
                    Label("Must-Dos", systemImage: screen.mustDoOnly ? "star.fill" : "star")
                        .type(15, screen.mustDoOnly ? .bold : .medium)
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(screen.mustDoOnly ? WaitsPalette.onGold : WaitsPalette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 52)
                        .background(screen.mustDoOnly ? WaitsPalette.gold : palette.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.edge))
                }
                .accessibilityAddTraits(screen.mustDoOnly ? .isSelected : [])
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            HStack(spacing: 0) {
                if !viewModel.parkyParkIds.isEmpty { Link(ParkyCredit.text, destination: ParkyCredit.url) }
                Spacer(minLength: 8)
                if showsNow, !typeSize.isAccessibilitySize {
                    HStack {
                        Text("Now")
                        Spacer(minLength: 0)
                        Text(RideAdvice.clock(closingHour))
                    }
                    .frame(width: 94)
                }
            }
            .type(12.5)
            .foregroundStyle(WaitsPalette.soft)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(palette.page)
    }

    private var closingHour: Int {
        let schedule = viewModel.filterPark.map { viewModel.todaySchedule(for: $0) } ?? viewModel.todaySchedule(forResort: appState.selectedResort)
        return RideBoard.lastHour(schedule, now: WaitClock.now)
    }

    // MARK: Nothing to show

    @ViewBuilder private var empty: some View {
        VStack(spacing: 10) {
            if viewModel.allRides.isEmpty, let problem = viewModel.errorMessage, !viewModel.isLoading {
                Text("Couldn’t load the waits").type(20, .bold, .serif)
                Text(problem).type(15).foregroundStyle(WaitsPalette.soft)
                action("Try Again") { Task { await viewModel.retry() } }
            } else if viewModel.allRides.isEmpty {
                ThinkingOrb(size: 24)
                Text("Getting today’s waits").type(16).foregroundStyle(WaitsPalette.soft)
            } else if !search.isEmpty {
                Text("No rides called “\(search)”").type(20, .bold, .serif)
            } else if filters.isActive(at: appState.selectedResort) {
                Text("No rides match your filters").type(20, .bold, .serif)
                action("Clear Filters") { filters.clear() }
            } else if screen.mustDoOnly {
                Text("No Must-Dos here yet").type(20, .bold, .serif)
                Text("Star a ride on its page to add it.").type(15).foregroundStyle(WaitsPalette.soft)
            } else {
                Text("No rides to show").type(20, .bold, .serif)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 64)
    }

    private func action(_ name: String, act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(name).type(15, .bold).padding(.horizontal, 20) }.buttonStyle(WaitsButtonStyle()).padding(.top, 6)
    }
}

/// How the day compares, for the park you're looking at
private struct ListFacts: View {
    @Environment(WaitTimesViewModel.self) private var viewModel
    @State private var comparison: Double?

    var body: some View {
        let park = viewModel.filterPark
        let average = park == nil ? nil : viewModel.currentAverageWait
        let busy = comparison.flatMap { pct in abs(pct) < 5 ? nil : "\(Int(abs(pct).rounded()))% \(pct > 0 ? "busier" : "quieter") than usual" }
        let words = [busy, park.flatMap(quietest)].compactMap { $0 }
        Group {
            if !words.isEmpty {
                Text(words.joined(separator: ". ")).type(13.5).foregroundStyle(WaitsPalette.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: "\(park?.id ?? "")|\(average ?? 0)") {
            guard let park, let average else { comparison = nil; return }
            let history = await WaitHistoryStore.shared.parkAverage(parkId: park.id)
            guard !Task.isCancelled else { return }
            comparison = WaitTimePredictionService.parkComparison(parkName: park.name, currentAvgWait: average, history: history)
        }
    }

    /// "Quietest around 9am, busiest around 2pm", from everyone's recorded waits
    private func quietest(_ park: ParkEntity) -> String? {
        let schedule = viewModel.todaySchedule(for: park)
        guard let open = schedule.compactMap(\.openingDate).min(), let close = schedule.compactMap(\.closingDate).max() else { return nil }
        let first = Calendar.current.component(.hour, from: open), last = max(first, Calendar.current.component(.hour, from: close))
        let waits = viewModel.allRides.filter { $0.parkId == park.id }
            .map { CommunityHistoryService.shared.waitsByHour(rideId: $0.id, parkId: park.id) }
            .filter { !$0.isEmpty }
        return QuietestHour.compute(rideWaitsByHour: waits, openHours: first...last).map { QuietestHour.headline(quiet: $0.quiet, busy: $0.busy) }
    }
}

private struct RideFilterMenu: View {
    @Binding var sort: RideListSort
    private var filters = RideListFilters()
    @Environment(AppState.self) private var appState
    @Environment(\.waits) private var palette

    init(sort: Binding<RideListSort>) { _sort = sort }

    var body: some View {
        let isOn = filters.isActive(at: appState.selectedResort) || !RideListSort.main.contains(sort)
        Menu {
            Picker("Order", selection: $sort) { ForEach(RideListSort.allCases) { Text($0.label).tag($0) } }
            Section {
                Toggle("Hide closed rides", isOn: filters.$hideClosed)
                Picker("Longest wait", selection: filters.$maxWait) {
                    Text("Any wait").tag(0)
                    ForEach([15, 30, 45, 60], id: \.self) { Text("Up to \($0) min").tag($0) }
                }
                .pickerStyle(.menu)
                if appState.selectedResort == .universal { Toggle("Single rider only", isOn: filters.$singleRiderOnly) }
            }
            if filters.isActive(at: appState.selectedResort) { Button("Clear Filters", role: .destructive) { filters.clear() } }
        } label: {
            RoundIcon(name: "line.3.horizontal.decrease", isOn: isOn).background(palette.raised, in: Circle())
        }
        .accessibilityLabel("Order and filters")
        .accessibilityIdentifier("rideFilters")
    }
}

private struct RideRow: View {
    let brief: RideBrief
    let tallest: Int
    let showsPark: Bool
    let screen: MapScreenState
    @Environment(\.waits) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let words = brief.advice.short
        let isOff = !brief.advice.isRunning && brief.advice.call != .unposted
        Button { screen.openRideId = brief.id } label: {
            HStack(spacing: 13) {
                WaitBadge(advice: brief.advice, size: .row)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Text(brief.name))\(brief.isMustDo ? Text(" \(Image(systemName: "star.fill"))").font(.system(size: 12)).foregroundStyle(WaitsPalette.gold) : Text(""))")
                        .type(16.5, .semibold)
                        .foregroundStyle(isOff ? WaitsPalette.soft : WaitsPalette.ink)
                        .lineLimit(2)
                    Text(details(words)).type(14).foregroundStyle(WaitsPalette.soft).lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if !typeSize.isAccessibilitySize {
                    WaitBars(ahead: brief.ahead, best: brief.bestHour, tallest: tallest, isOff: isOff)
                }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 16) }
        .contextMenu { RideMenu(brief: brief, screen: screen) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(brief.name + (brief.isMustDo ? ", Must-Do" : ""))
        .accessibilityValue("\(brief.ride.spokenStatus). \(details(words))")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("rideRow")
    }

    private func details(_ words: (lead: String, rest: String)) -> String {
        words.lead + words.rest + (brief.walk.map { ", \($0)\u{a0}min\u{a0}walk" } ?? "") + (showsPark ? ", \(ParkLine.name(brief.parkName))" : "")
    }
}

/// The rest of the day, an hour a bar
struct WaitBars: View {
    let ahead: [RideAdvice.Hour]
    let best: Int?
    let tallest: Int
    var isOff = false
    @Environment(\.waits) private var palette

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(ahead) { hour in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(isOff ? palette.past : hour.hour == best ? WaitsPalette.gold : palette.bar)
                    .frame(maxWidth: 12)
                    .frame(height: 4 + 32 * CGFloat(min(hour.wait, tallest)) / CGFloat(max(tallest, 1)))
            }
        }
        .frame(width: 94, height: 38, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }
}
