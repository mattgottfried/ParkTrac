import SwiftUI

/// Above the ride card: the list on the left; what the pins show, your location and the rest on
/// the right.
struct MapControls: View {
    let screen: MapScreenState
    let lens: MapLens
    let onLocate: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                screen.panel = nil
                withAnimation(.snappy(duration: 0.3)) { screen.showsList = true }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "checklist").font(.system(size: 17, weight: .semibold))
                    Text("All rides").type(15, .semibold)
                }
                .padding(.leading, 14).padding(.trailing, 18)
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .floating()
            .accessibilityIdentifier("allRides")
            Spacer(minLength: 0)
            button("square.3.layers.3d", "What the pins show", .layers, isOn: lens != .wait).accessibilityIdentifier("mapLayers")
            Button { screen.panel = nil; onLocate() } label: { RoundIcon(name: "location") }
                .floating(Circle())
                .accessibilityLabel("Show my location")
            button("ellipsis", "More", .more).accessibilityIdentifier("mapMore")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func button(_ symbol: String, _ label: String, _ panel: MapScreenState.Panel, isOn: Bool = false) -> some View {
        let isOpen = screen.panel == panel || (panel == .more && screen.panel == .style)
        return Button { withAnimation(.snappy(duration: 0.2)) { screen.panel = isOpen ? nil : panel } } label: { RoundIcon(name: symbol, isOn: isOpen || isOn) }
            .floating(Circle())
            .accessibilityLabel(label)
    }
}

/// The menu that's open above the controls
struct MapMenu: View {
    let screen: MapScreenState
    @Binding var lens: MapLens
    @Binding var isSatellite: Bool
    let onRest: () -> Void
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        VStack(spacing: 0) {
            switch screen.panel {
            case .layers:
                ForEach(MapLens.allCases) { item in
                    choice(item.label, isOn: lens == item) { lens = item; screen.panel = nil }
                }
                line
                choice("Must-Dos only", isOn: screen.mustDoOnly) { screen.mustDoOnly.toggle(); screen.cardId = nil; screen.panel = nil }
            case .more:
                more
            case .style:
                choice("Illustrated", isOn: !isSatellite) { isSatellite = false; screen.panel = nil }
                choice("Satellite", isOn: isSatellite) { isSatellite = true; screen.panel = nil }
                line
                choice("Pass discounts", isOn: PocketPlaces.shared.showsOnMap) { PocketPlaces.shared.showsOnMap.toggle(); screen.panel = nil }
            case .parks, nil:
                EmptyView()
            }
        }
        .padding(.vertical, 6)
        .frame(width: 240)
        .floating(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { screen.panel = nil }
    }

    private var line: some View { Rectangle().fill(WaitsPalette.ink.opacity(0.12)).frame(height: 1).padding(.vertical, 4) }

    @ViewBuilder private var more: some View {
        let resort = appState.selectedResort
        item("Tip Board", "list.star") { screen.sheet = .tipBoard }
        item(ParkingService.shared.spot(for: resort) == nil ? "Save my parking spot" : "Find my car", "car") { DeepLinkRouter.shared.open(.parking) }
        if !viewModel.currentShows.isEmpty { item("Shows", "theatermasks") { screen.sheet = .shows } }
        item("Somewhere to sit", "chair.lounge") { onRest() }
        // Only where Parky has them
        if viewModel.currentParks.contains(where: { ParkyParks.key(forParkName: $0.name) != nil }) {
            item("\(resort.returnPassNames.section) prices", "bolt") { screen.sheet = .passPrices }
        }
        item("Ride bingo", "checklist") { screen.sheet = .bingo }
        Button { screen.panel = .style } label: { row("Map style", "map", trailing: "chevron.right") }.buttonStyle(.plain)
    }

    private func item(_ name: String, _ symbol: String, act: @escaping () -> Void) -> some View {
        Button { screen.panel = nil; act() } label: { row(name, symbol) }.buttonStyle(.plain)
    }

    private func row(_ name: String, _ symbol: String, trailing: String? = nil) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(width: 24)
            Text(name).type(16).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if let trailing { Image(systemName: trailing).font(.system(size: 13, weight: .semibold)).foregroundStyle(WaitsPalette.soft) }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private func choice(_ name: String, isOn: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack {
                Text(name).type(16, isOn ? .bold : .regular).foregroundStyle(isOn ? WaitsPalette.gold : WaitsPalette.ink)
                Spacer(minLength: 8)
                if isOn { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(WaitsPalette.gold) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Park

/// The park you're looking at and its hours, always in sight. Tap the name for another park.
struct ParkBar: View {
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    /// Also in the moment before the first load starts
    private var isGettingHours: Bool {
        viewModel.isLoading || viewModel.isLoadingParks || (viewModel.lastRefreshed == nil && viewModel.errorMessage == nil && !viewModel.isOffline)
    }

    var body: some View {
        let park = viewModel.filterPark
        HStack(spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.2)) { screen.panel = screen.panel == .parks ? nil : .parks } } label: {
                HStack(spacing: 7) {
                    Text(park.map { ParkLine.name($0.name) } ?? "All parks").type(20, .bold, .serif).lineLimit(1).minimumScaleFactor(0.62)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(WaitsPalette.gold)
                        .rotationEffect(.degrees(screen.panel == .parks ? 180 : 0))
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Park: \(park?.name ?? "All parks")")
            .accessibilityHint("Choose a park. It also changes as you zoom the map.")
            .accessibilityIdentifier("parkMenu")
            Spacer(minLength: 0)
            if let park {
                Button { screen.panel = nil; screen.sheet = .hours } label: {
                    TimelineView(.everyMinute) { _ in
                        Text(ParkLine.hours(viewModel.todaySchedule(for: park), now: WaitClock.now, timeZone: appState.selectedResort.timeZone)
                             ?? (isGettingHours ? "Getting hours" : "Hours unavailable"))
                            .type(15, .semibold)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .layoutPriority(1)
                .accessibilityHint("Shows the next two weeks")
                .accessibilityIdentifier("parkHours")
            } else if let average = viewModel.currentAverageWait {
                Text("Average wait \(Int(average.rounded())) min").type(15, .semibold).monospacedDigit().lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .floating()
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Every park at the resort with how busy it is and its hours
struct ParkList: View {
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.waits) private var palette

    var body: some View {
        let waits = Dictionary(grouping: viewModel.listedRides.filter(\.isOperating), by: \.parkId).mapValues { $0.compactMap(\.waitMinutes) }
        VStack(spacing: 0) {
            row(nil, waits: waits.values.flatMap { $0 })
            ForEach(viewModel.currentParks) { park in
                Rectangle().fill(palette.line).frame(height: 1).padding(.leading, 76)
                row(park, waits: waits[park.id] ?? [])
            }
        }
        .padding(.vertical, 6)
        .floating(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { screen.panel = nil }
    }

    private func row(_ park: ParkEntity?, waits: [Int]) -> some View {
        let isSelected = viewModel.filterPark?.id == park?.id
        let average = waits.isEmpty ? nil : Int((Double(waits.reduce(0, +)) / Double(waits.count)).rounded())
        let hours = park.flatMap { ParkLine.hours(viewModel.todaySchedule(for: $0), now: WaitClock.now, timeZone: appState.selectedResort.timeZone) }
        return Button { screen.go(toPark: park?.id) } label: {
            HStack(spacing: 14) {
                VStack(spacing: -2) {
                    if let average {
                        Text("\(average)").type(18, .bold, .rounded).monospacedDigit()
                        Text("avg").type(10.5).foregroundStyle(WaitsPalette.soft)
                    } else {
                        Text("–").type(18, .bold).foregroundStyle(WaitsPalette.soft)
                    }
                }
                .frame(width: 48, height: 46)
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WaitHue(wait: average).color, lineWidth: 2.5) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(park.map { ParkLine.name($0.name) } ?? "All parks").type(16.5, .semibold).foregroundStyle(isSelected ? WaitsPalette.gold : WaitsPalette.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(average.map { crowd($0) } ?? "No waits right now").type(13.5).foregroundStyle(WaitsPalette.soft)
                }
                Spacer(minLength: 6)
                if let hours { Text(hours.replacingOccurrences(of: "Open ", with: "")).type(13.5).foregroundStyle(WaitsPalette.soft).lineLimit(1) }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(park?.name ?? "All parks")
        .accessibilityValue([average.map { "average wait \($0) minutes, \(crowd($0))" }, hours].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func crowd(_ average: Int) -> String {
        switch CrowdLevel.from(averageWait: Double(average)) {
        case .ghost:    return "Almost empty"
        case .low:      return "Not busy"
        case .moderate: return "A little busy"
        case .high:     return "Busy"
        case .veryHigh: return "Very busy"
        }
    }
}
