import SwiftUI
import CoreLocation

enum AppTab: Hashable {
    case home, parks, log, savings, trips
}

struct ContentView: View {
    @State private var appState = AppState()
    @State private var waitTimesVM = WaitTimesViewModel()
    /// Launch screen: pick a resort while wait times start loading underneath
    @State private var showLaunchPicker = LaunchResort.shouldAsk
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var router = DeepLinkRouter.shared
    @Bindable private var log = LogCenter.shared

    var body: some View {
        VStack(spacing: 0) {
            if PersistenceController.storageMode == .inMemory {
                StorageWarningBanner()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            UnsavedChangesBanner()
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            TodayBlockOutBanner(appState: appState)   // limits its own text, so its calendar isn't limited too
            ReturnTimeBanner()
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            if appState.activeTimerRideId != nil {
                WaitTimerBanner(appState: appState)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            PassPocketBar(resort: appState.selectedResort)

            MainTabs()
                .preferredColorScheme(appearance.scheme(for: appState.selectedResort))
                .tint(Theme.accent)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .background {
            SavingsFeed(store: .shared)
            LiveUpdates(isLive: router.tab == .home || router.tab == .parks)
        }
        .overlay(alignment: .bottom) {
            // Sits just above the tab bar
            VStack(spacing: 8) {
                SavedToast()
                UndoToast()
                    .animation(.spring(duration: 0.3), value: UndoDeleteCenter.shared.message)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.bottom, 60)
        }
        .overlay {
            if showLaunchPicker && appState.hasCompletedOnboarding {
                LaunchResortView(appState: appState, isLoading: waitTimesVM.isLoadingParks) {
                    withAnimation(.easeOut(duration: 0.3)) { showLaunchPicker = false }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        // Onboarding already asked for the resort — don't show the launch picker right after it
        .onChange(of: appState.hasCompletedOnboarding) { _, done in if done { showLaunchPicker = false } }
        .onAppear {
            // Not asking? Then open on the resort you're at, if the phone already knows
            guard !showLaunchPicker, appState.hasCompletedOnboarding else { return }
            let here = LaunchResort.suggested(last: appState.selectedResort, location: LaunchResort.lastLocation)
            if here != appState.selectedResort { appState.selectedResort = here }
        }
        .pocketHost(appState: appState, viewModel: waitTimesVM)
        .onOpenURL { url in router.open(url: url) }
        // `initial: true` catches a link that arrived before this view existed (cold launch)
        .onChange(of: router.pending, initial: true) { _, link in
            guard let link else { return }
            handle(link)
            router.pending = nil
        }
        .onChange(of: scenePhase) { _, phase in
            // Don't leave a deletion pending if the app gets suspended or killed
            if phase == .background { UndoDeleteCenter.shared.commit() }
            if phase == .active { appState.reloadTodayGuestsIfNewDay() }
        }
        .environment(appState)
        .environment(waitTimesVM)
        .fullScreenCover(isPresented: Binding(
            get: { !appState.hasCompletedOnboarding },
            set: { _ in }
        )) {
            OnboardingView()
                .environment(appState)
        }
        // With the tools open, they show it over themselves (`PocketSheetExtras`)
        .sheet(item: Binding(get: { PocketRouter.shared.route == nil ? log.request : nil }, set: { log.request = $0 })) { request in
            QuickLogSheet(request: request)
                .tint(Theme.accent)
                .environment(appState)
                .environment(waitTimesVM)
        }
        .sheet(isPresented: $router.showSettings) {
            SettingsView()
                .tint(Theme.accent)
                .environment(appState)
                .environment(waitTimesVM)
        }
        // Car locator — from the map, My Day, the car pin or thrilltrack://parking
        .sheet(isPresented: $router.showParking) {
            ParkingSheet(resort: appState.selectedResort)
                .environment(appState)
                .environment(waitTimesVM)
        }
        .sheet(isPresented: $appState.showResortPicker) {
            ResortPickerSheet(appState: appState)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func handle(_ link: DeepLink) {
        // Opened from a notification, Siri, a Home Screen shortcut or a link — go straight there
        showLaunchPicker = false
        // The tools cover everything, so they close first and then this link opens
        if PocketRouter.shared.covers(link) { PocketRouter.shared.leave(for: link); return }
        if link != .settings { router.showSettings = false }
        switch link {
        case .waitTimes:
            router.tab = .parks
        case .ride(let id):
            router.tab = .parks
            router.pendingRideId = id
        case .activeTimer:
            router.tab = .parks
            router.pendingRideId = appState.activeTimerRideId
        case .plan:
            router.show(.myDay, in: .trips)
        case .dining:
            router.show(.dining, in: .trips)
        case .settings:
            router.showSettings = true
        case .bucketList:
            router.show(.bucketList, in: .trips)
        case .parking:
            router.showParking = true
        case .planner:
            router.show(.myDay, in: .trips)
            router.showSmartPlanner = true
        case .home:
            router.show(nil, in: .home)
        case .savings:
            router.show(nil, in: .savings)
        case .passes:
            router.show(.passes, in: .savings)
        case .activity:
            router.show(.activity(ActivityFilter()), in: .savings)
        case .log(let action):
            log.open(action)
        case .tools(let tool):
            PocketRouter.shared.open(tool)
        }
    }
}

// MARK: - Tabs

private struct MainTabs: View {
    @Bindable private var router = DeepLinkRouter.shared

    /// Tab selection that also reports a tap on the tab that's already selected.
    private var selection: Binding<AppTab> {
        Binding(get: { router.tab }, set: { tab in
            if tab == router.tab { reselected(tab) }
            router.tab = tab
        })
    }

    var body: some View {
        tabs
            // Log isn't a place: it opens over whatever you were doing and leaves that alone.
            // Letting it select and going straight back keeps the tab bar in step.
            .onChange(of: router.tab) { old, new in
                guard new == .log else { return }
                router.tab = old == .log ? .home : old
                LogCenter.shared.open()
            }
    }

    @ViewBuilder
    private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: selection) {
                Tab("Home", systemImage: "house.fill", value: AppTab.home) { TabRoot { HomeView() }.equatable() }
                Tab("Parks", systemImage: "map.fill", value: AppTab.parks) { TabRoot { ParksTab() }.equatable() }
                Tab("Log", systemImage: "plus.circle.fill", value: AppTab.log) { Theme.canvas.ignoresSafeArea() }
                Tab("Savings", systemImage: "dollarsign.circle.fill", value: AppTab.savings) { TabRoot { SavingsView() }.equatable() }
                Tab("My Trips", systemImage: "suitcase.fill", value: AppTab.trips) { TabRoot { TripsView() }.equatable() }
            }
            // iPad: the tab bar can open into a sidebar
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: selection) {
                TabRoot { HomeView() }.equatable()
                    .tabItem { Label("Home", systemImage: "house.fill") }.tag(AppTab.home)
                TabRoot { ParksTab() }.equatable()
                    .tabItem { Label("Parks", systemImage: "map.fill") }.tag(AppTab.parks)
                Theme.canvas.ignoresSafeArea()
                    .tabItem { Label("Log", systemImage: "plus.circle.fill") }.tag(AppTab.log)
                TabRoot { SavingsView() }.equatable()
                    .tabItem { Label("Savings", systemImage: "dollarsign.circle.fill") }.tag(AppTab.savings)
                TabRoot { TripsView() }.equatable()
                    .tabItem { Label("My Trips", systemImage: "suitcase.fill") }.tag(AppTab.trips)
            }
        }
    }

    /// Tapping the open tab goes back to its first screen
    private func reselected(_ tab: AppTab) {
        switch tab {
        case .home:    router.homePath = []
        case .parks:   router.waitTimesReselectCount += 1
        case .savings: router.savingsPath = []
        case .trips:   router.tripsPath = []
        case .log:     break
        }
    }
}

/// The map and ride list, under the resort they're showing.
private struct ParksTab: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ResortBannerView(appState: appState)
                Button { DeepLinkRouter.shared.open(.settings) } label: {
                    Image(systemName: "person.crop.circle").font(.title3).foregroundStyle(.white).frame(minWidth: 52, minHeight: 44)
                }
                .accessibilityLabel("Profile and Settings")
            }
            .background(appState.selectedResort.theme.primaryColor)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            ParkMapView()
        }
    }
}

/// Always "equal", so switching tabs (or a banner coming and going) redraws `ContentView` without
/// redrawing all five tabs. Each tab still updates from what it reads itself.
private struct TabRoot<Content: View>: View, Equatable {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// A screen that's a root of its own or pushed inside another one's stack.
struct StackUnlessEmbedded<Content: View>: View {
    let embedded: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
}

// MARK: - Storage Warning Banner

private struct StorageWarningBanner: View {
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

// MARK: - Resort Banner

private struct ResortBannerView: View {
    let appState: AppState

    var body: some View {
        Button {
            appState.showResortPicker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: appState.selectedResort.systemImage)
                    .font(.subheadline.weight(.semibold))

                Text(appState.selectedResort.rawValue)
                    .font(.subheadline.weight(.semibold))

                Spacer()

                Text("Switch")
                    .font(.caption.weight(.medium))
                    .opacity(0.75)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(appState.selectedResort.theme.primaryColor)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Resort Picker Sheet

private struct ResortPickerSheet: View {
    @ScaledMetric(relativeTo: .largeTitle) private var resortIconSize: CGFloat = 36
    let appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 24) {
            Text("Choose Resort")
                .font(.title2.weight(.bold))
                .padding(.top, 8)

            HStack(spacing: 16) {
                ForEach(ParkGroup.allCases) { resort in
                    resortCard(resort)
                }
            }
            .padding(.horizontal)

            Spacer()
        }
        .padding(.top, 8)
    }

    private func resortCard(_ resort: ParkGroup) -> some View {
        let isSelected = appState.selectedResort == resort
        return Button {
            appState.selectedResort = resort
            dismiss()
        } label: {
            VStack(spacing: 12) {
                Image(systemName: resort.systemImage)
                    .font(.system(size: resortIconSize))
                    .foregroundStyle(isSelected ? Color.white : resort.theme.primaryColor)

                Text(resort.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.9))
                } else {
                    Image(systemName: "circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
                isSelected
                    ? resort.theme.primaryColor
                    : resort.theme.primaryColor.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? resort.theme.primaryColor : resort.theme.primaryColor.opacity(0.2),
                        lineWidth: 2
                    )
            )
        }
        .buttonStyle(.plain)
    }
}


// MARK: - Launch resort picker

/// Which resort the launch screen suggests: the one you're at (last known location), else last used.
enum LaunchResort {
    static let askKey = "askResortOnLaunch"
    /// Within this distance of a resort's center counts as "you're here"
    static let nearbyMeters: CLLocationDistance = 10_000

    /// Off unless turned on: opening should show what you've saved, not a question
    static let asksByDefault = false

    static var shouldAsk: Bool {
        UserDefaults.standard.object(forKey: askKey) as? Bool ?? asksByDefault
    }

    /// The phone's last fix, without asking for location
    static var lastLocation: CLLocationCoordinate2D? { CLLocationManager().location?.coordinate }

    static func suggested(last: ParkGroup, location: CLLocationCoordinate2D?) -> ParkGroup {
        guard let location else { return last }
        let here = CLLocation(latitude: location.latitude, longitude: location.longitude)
        let nearest = ParkGroup.allCases
            .map { (resort: $0, distance: here.distance(from: CLLocation(latitude: $0.defaultCoordinate.latitude,
                                                                          longitude: $0.defaultCoordinate.longitude))) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= nearbyMeters else { return last }
        return nearest.resort
    }
}

private struct LaunchResortView: View {
    let appState: AppState
    let isLoading: Bool
    let onDone: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 34
    @State private var suggested: ParkGroup = .disney
    @State private var isNearby = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [suggested.theme.primaryColor.opacity(0.95), suggested.theme.primaryColor.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut, value: suggested)

            VStack(spacing: 22) {
                Spacer(minLength: 12)
                VStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: iconSize, weight: .bold))
                    Text("ThrillTrack")
                        .font(.largeTitle.weight(.heavy))
                    Text("Where are you headed?")
                        .font(.title3.weight(.medium))
                        .opacity(0.9)
                    if let countdown = TripService.shared.countdownText {
                        Label(countdown, systemImage: "airplane")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(.white.opacity(0.18), in: Capsule())
                            .padding(.top, 4)
                    }
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    ForEach(ParkGroup.allCases) { resort in
                        card(resort)
                    }
                }
                .padding(.horizontal)

                Spacer()

                HStack(spacing: 8) {
                    if isLoading { ThinkingOrb(size: 12) }
                    Text(isLoading ? "Loading wait times…" : "Wait times ready")
                        .font(.footnote.weight(.medium))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.bottom, 8)
            }
            .padding(.vertical)
        }
        .onAppear {
            let location = LaunchResort.lastLocation
            suggested = LaunchResort.suggested(last: appState.selectedResort, location: location)
            if let location {
                let center = CLLocation(latitude: suggested.defaultCoordinate.latitude,
                                        longitude: suggested.defaultCoordinate.longitude)
                isNearby = CLLocation(latitude: location.latitude, longitude: location.longitude)
                    .distance(from: center) <= LaunchResort.nearbyMeters
            }
        }
    }

    private func card(_ resort: ParkGroup) -> some View {
        let highlighted = resort == suggested
        return Button {
            if appState.selectedResort != resort { appState.selectedResort = resort }
            onDone()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: resort.systemImage)
                    .font(.system(size: iconSize))
                    .foregroundStyle(resort.theme.primaryColor)
                Text(resort.rawValue)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(highlighted ? (isNearby ? "You're here" : "Last time") : " ")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(resort.theme.primaryColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 6)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(highlighted ? Color.white : Color.clear, lineWidth: 3))
            .shadow(color: .black.opacity(highlighted ? 0.25 : 0.12), radius: highlighted ? 8 : 4, y: 2)
            .scaleEffect(highlighted ? 1.03 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resort.rawValue + (highlighted ? (isNearby ? ", you're here" : ", last time") : ""))
    }
}
