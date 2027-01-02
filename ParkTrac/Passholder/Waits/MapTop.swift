import SwiftUI

/// Notices that can show on any tab: storage trouble, a blocked-out day, a return window closing,
/// the line you're in.
struct AppBanners: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            if PersistenceController.storageMode == .inMemory {
                StorageWarningBanner().dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            UnsavedChangesBanner().dynamicTypeSize(...DynamicTypeSize.accessibility2)
            TodayBlockOutBanner(appState: appState)   // limits its own text, so its calendar isn't limited too
            ReturnTimeBanner().dynamicTypeSize(...DynamicTypeSize.accessibility2)
            if appState.activeTimerRideId != nil {
                WaitTimerBanner(appState: appState).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
        }
    }
}

struct StorageWarningBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold))
            Text("Storage unavailable — changes won't be saved")
                .font(.caption.weight(.semibold))
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red)
    }
}

/// What floats at the top of the map: the resort, your profile, any notices, and where the data
/// and the drawing come from.
struct MapTop: View {
    let screen: MapScreenState
    let lens: MapLens
    /// A ride's page is open: only the sources stay, so its pin can be seen
    let isBehindPage: Bool
    @State private var bannerHeight: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                MapResortSwitch()
                Spacer(minLength: 0)
                Button { DeepLinkRouter.shared.open(.settings) } label: { RoundIcon(name: "person") }
                    .buttonStyle(.plain)
                    .floating(Circle())
                    .accessibilityLabel("Profile and Settings")
                    .accessibilityIdentifier("profileButton")
            }
            .onNavy()
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .opacity(isBehindPage ? 0 : 1)

            AppBanners()
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(bannerHeight > 0 ? 0.2 : 0), radius: 6, y: 3)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bannerHeight = $0 }
                .padding(.top, bannerHeight > 0 ? 8 : 0)
                // Keeps its room, so the map doesn't shift under the page
                .opacity(isBehindPage ? 0 : 1)
                .allowsHitTesting(!isBehindPage)
                .accessibilityHidden(isBehindPage)

            MapCredits(showsDrawing: screen.showsDrawing)
                .padding(.horizontal, 2)
                .padding(.top, 6)
            MapNote(screen: screen, lens: lens)
                .frame(maxWidth: .infinity)
                .opacity(isBehindPage ? 0 : 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .animation(.easeInOut(duration: 0.25), value: isBehindPage)
    }
}

/// Disney, Universal or SeaWorld: never more than one on the map
private struct MapResortSwitch: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ParkGroup.allCases) { resort in
                let isSelected = appState.selectedResort == resort
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { DeepLinkRouter.shared.enter(resort, appState: appState) }
                } label: {
                    Text(resort.tabName)
                        .type(15, isSelected ? .bold : .medium)
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? WaitsPalette.onGold : WaitsPalette.ink)
                        .padding(.horizontal, isSelected ? 16 : 14)
                        .frame(minHeight: 36)
                        .background {
                            if isSelected { Capsule().fill(WaitsPalette.gold).matchedGeometryEffect(id: "resort", in: highlight) }
                        }
                        .padding(.vertical, 4)   // a full 44 to tap
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(resort.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("resort-\(resort.tabName)")
            }
        }
        .padding(.horizontal, 4)
        .floating()
        .sensoryFeedback(.selection, trigger: appState.selectedResort)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resort")
    }
}

/// Both sources ask to be named wherever their data shows.
private struct MapCredits: View {
    let showsDrawing: Bool
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack {
            if !viewModel.parkyParkIds.isEmpty {
                Link(destination: ParkyCredit.url) { chip(Text("Live data from \(Text("parkypass.com").underline())")) }
            }
            Spacer(minLength: 4)
            if showsDrawing {
                Link(destination: URL(string: "https://www.openstreetmap.org/copyright")!) { chip(Text("© OpenStreetMap contributors")) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func chip(_ text: Text) -> some View {
        text
            .font(.system(size: 10.5))
            .foregroundStyle(scheme == .dark ? Color(rgb: 0xC9D2E3) : Color(rgb: 0x27303F))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background((scheme == .dark ? Color(rgb: 0x0B1120) : .white).opacity(0.8), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// The one thing worth saying about what's on the map, most urgent first
private struct MapNote: View {
    let screen: MapScreenState
    let lens: MapLens
    @Environment(WaitTimesViewModel.self) private var viewModel

    private enum Note: Equatable { case text(String, String), refresh(String), wrapUp }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            if let note = note(at: time.date) {
                Group {
                    switch note {
                    case .text(let words, let symbol):
                        pill(words, symbol)
                    case .refresh(let words):
                        Button {
                            Task {
                                await viewModel.refresh()
                                screen.userRefreshCount += 1
                            }
                        } label: { pill(words, "arrow.clockwise") }
                    case .wrapUp:
                        Button { screen.sheet = .wrapUp } label: { pill("One last ride?", "sparkles") }
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .onNavy()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func pill(_ words: String, _ symbol: String) -> some View {
        Label { Text(words) } icon: { Image(systemName: symbol).foregroundStyle(WaitsPalette.gold) }
            .type(13.5, .semibold)
            .lineLimit(2)
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .floating()
    }

    private func note(at now: Date) -> Note? {
        if viewModel.isOffline { return .text("Offline, no live wait times", "wifi.slash") }
        if let refreshed = viewModel.lastRefreshed {
            // Waits refresh on their own every minute; this is the manual nudge
            let old = Int(now.timeIntervalSince(refreshed) / 60)
            if old >= 5 { return .refresh("\(old) min old, tap to refresh") }
        }
        let parks = viewModel.filterPark.map { [$0.id] } ?? viewModel.currentParks.map(\.id)
        if let headsUp = parks.compactMap({ ParkyStore.shared.conditions[$0]?.headsUp }).first { return .text(headsUp, "cloud.bolt.fill") }
        let closing = ClosingSoon.minutesUntilClose(schedule: viewModel.todaySchedule(forResort: viewModel.selectedGroup), now: WaitClock.now, leadMinutes: ParkWrapUp.leadMinutes)
        if closing != nil, viewModel.allRides.contains(where: { $0.isOperating && ($0.waitMinutes ?? .max) <= ParkWrapUp.maxWaitMinutes }) { return .wrapUp }
        return lensNote.map { .text($0, lens == .walk ? "figure.walk" : "clock.arrow.circlepath") }
    }

    /// What the numbers mean when they aren't waits, or why there aren't any
    private var lensNote: String? {
        guard !viewModel.allRides.isEmpty else { return nil }
        switch lens {
        case .wait:
            return nil
        case .usual:
            return GoodTimeService.shared.usuals.isEmpty ? "No usual waits to compare with yet" : "Minutes more or less than usual"
        case .walk:
            if LocationService.shared.userCoordinate == nil { return "Turn on your location to see walks" }
            let park = viewModel.filterPark
            let hasWalks = screen.board.contents.all.contains { $0.walk != nil && (park == nil || $0.ride.parkId == park?.id) }
            return hasWalks ? "Minutes to walk there" : "Walks show once you’re at \(park.map { ParkLine.name($0.name) } ?? "a park")"
        }
    }
}
