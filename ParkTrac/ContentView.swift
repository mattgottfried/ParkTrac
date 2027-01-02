import SwiftUI
import CoreLocation

enum AppTab: Hashable {
    /// `parks` is the map, where the app opens
    case parks, bucketList, log, savings, trips
}

struct ContentView: View {
    @State private var appState = AppState()
    @State private var waitTimesVM = WaitTimesViewModel()
    /// Launch screen: pick a resort while wait times start loading underneath
    @State private var showLaunchPicker = LaunchResort.shouldAsk
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var widthClass
    @Bindable private var router = DeepLinkRouter.shared
    @Bindable private var log = LogCenter.shared

    var body: some View {
        MainTabs()
            .preferredColorScheme(needsWhiteClock ? .dark : appearance.scheme(for: appState.selectedResort))
            .tint(Theme.accent)
        .background(Theme.canvas.ignoresSafeArea())
        .background {
            SavingsFeed(store: .shared)
            LiveUpdates(isLive: router.tab == .parks || router.tab == .trips)
        }
        .overlay(alignment: .bottom) {
            // Sits just above the tab bar, or the map's buttons
            VStack(spacing: 8) {
                SavedToast()
                UndoToast()
                    .animation(.spring(duration: 0.3), value: UndoDeleteCenter.shared.message)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.bottom, router.tab == .parks && widthClass == .compact ? 318 : 66)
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
        // Last, so the sheets above get it too
        .environment(\.heroPalette, appState.selectedResort.heroPalette)
    }

    /// All rides is showing, with nothing over it
    private var needsWhiteClock: Bool {
        NavyPage.shared.palette != nil && router.tab == .parks && log.request == nil && !router.showSettings && !router.showParking
            && !appState.showResortPicker && PocketRouter.shared.route == nil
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
            router.show(nil, in: .bucketList)
        case .rateMeal(let key):
            if let resort = MealReminder.resort(ofKey: key) { router.enter(resort, appState: appState) }
            router.rateMeal = key
            router.show(nil, in: .bucketList)
        case .parking:
            router.showParking = true
        case .planner:
            router.show(.myDay, in: .trips)
            router.showSmartPlanner = true
        case .home:
            router.tab = .parks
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
    @Environment(\.horizontalSizeClass) private var widthClass
    /// The phone's own room at the bottom
    @State private var safeArea: CGFloat = 34

    private var isCompact: Bool { widthClass == .compact }

    private func select(_ tab: AppTab) {
        // Log isn't a place: it opens over whatever you were doing and leaves that alone
        if tab == .log { LogCenter.shared.open(); return }
        if tab == router.tab { reselected(tab) }
        router.tab = tab
    }

    var body: some View {
        tabs
            .environment(\.tabBarRoom, isCompact ? NavyTabBar.room(safeArea: safeArea) : 8)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { new in
                // The keyboard counts as one, too
                if new < 100 { safeArea = new }
            }
            .overlay(alignment: .bottom) {
                if isCompact {
                    NavyTabBar(tab: router.tab, select: select)
                        .onNavy()
                        .padding(.bottom, NavyTabBar.margin)
                        .ignoresSafeArea(.all, edges: .bottom)
                }
            }
            // The system's bar can select Log (on iPad, or a phone on its side): go straight back
            .onChange(of: router.tab) { old, new in
                guard new == .log else { return }
                router.tab = old == .log ? .parks : old
                LogCenter.shared.open()
            }
    }

    @ViewBuilder
    private var tabs: some View {
        let selection = Binding(get: { router.tab }, set: { select($0) })
        let bar: Visibility = isCompact ? .hidden : .automatic
        if #available(iOS 18.0, *) {
            TabView(selection: selection) {
                Tab("Map", systemImage: "map.fill", value: AppTab.parks) { TabRoot { ParkMapView() }.equatable().toolbar(bar, for: .tabBar) }
                Tab("Bucket List", systemImage: "checklist", value: AppTab.bucketList) {
                    TabRoot { TabPage { BucketListTab() } }.equatable().toolbar(bar, for: .tabBar)
                }
                Tab("Log", systemImage: "plus.circle.fill", value: AppTab.log) { Theme.canvas.ignoresSafeArea().toolbar(bar, for: .tabBar) }
                Tab("Savings", systemImage: "dollarsign.circle.fill", value: AppTab.savings) {
                    TabRoot { TabPage { SavingsView() } }.equatable().toolbar(bar, for: .tabBar)
                }
                Tab("My Trips", systemImage: "suitcase.fill", value: AppTab.trips) {
                    TabRoot { TabPage { TripsView() } }.equatable().toolbar(bar, for: .tabBar)
                }
            }
            // iPad: the tab bar can open into a sidebar
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: selection) {
                TabRoot { ParkMapView() }.equatable().toolbar(bar, for: .tabBar)
                    .tabItem { Label("Map", systemImage: "map.fill") }.tag(AppTab.parks)
                TabRoot { TabPage { BucketListTab() } }.equatable().toolbar(bar, for: .tabBar)
                    .tabItem { Label("Bucket List", systemImage: "checklist") }.tag(AppTab.bucketList)
                Theme.canvas.ignoresSafeArea().toolbar(bar, for: .tabBar)
                    .tabItem { Label("Log", systemImage: "plus.circle.fill") }.tag(AppTab.log)
                TabRoot { TabPage { SavingsView() } }.equatable().toolbar(bar, for: .tabBar)
                    .tabItem { Label("Savings", systemImage: "dollarsign.circle.fill") }.tag(AppTab.savings)
                TabRoot { TabPage { TripsView() } }.equatable().toolbar(bar, for: .tabBar)
                    .tabItem { Label("My Trips", systemImage: "suitcase.fill") }.tag(AppTab.trips)
            }
        }
    }

    /// Tapping the open tab goes back to its first screen
    private func reselected(_ tab: AppTab) {
        switch tab {
        case .parks:      router.waitTimesReselectCount += 1
        case .bucketList: router.bucketPath = []
        case .savings: router.savingsPath = []
        case .trips:   router.tripsPath = []
        case .log:     break
        }
    }
}

private struct BucketListTab: View {
    var body: some View {
        @Bindable var router = DeepLinkRouter.shared
        NavigationStack(path: $router.bucketPath) {
            BucketListView(embedded: true).appDestinations()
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

// MARK: - Resort Picker Sheet

private struct ResortPickerSheet: View {
    let appState: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: "Choose Resort", subtitle: "The whole app switches with it", spacing: 12) {
            ForEach(ParkGroup.allCases) { resort in
                let isSelected = appState.selectedResort == resort
                Button {
                    DeepLinkRouter.shared.enter(resort, appState: appState)
                    dismiss()
                } label: {
                    ResortChoice(resort: resort, isOn: isSelected, symbol: isSelected ? "checkmark.circle.fill" : "circle", symbolSize: 25)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(resort.rawValue)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// One resort as a large row, outlined in gold when it's the one
private struct ResortChoice: View {
    let resort: ParkGroup
    var detail: String?
    let isOn: Bool
    let symbol: String
    var symbolSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: resort.systemImage)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(isOn ? WaitsPalette.onGold : Theme.accentText)
                .frame(width: 54, height: 54)
                .background(isOn ? Theme.gold : Theme.accentText.opacity(0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(resort.rawValue).type(21, .bold, .serif).multilineTextAlignment(.leading)
                if let detail { Text(detail).type(15, .semibold).foregroundStyle(Theme.accentText) }
            }
            Spacer(minLength: 4)
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .bold))
                .foregroundStyle(isOn ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.tertiary))
        }
        .padding(2)
        .frame(minHeight: 60)
        .cardStyle()
        .overlay {
            if isOn { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.gold, lineWidth: 3) }
        }
        .contentShape(Rectangle())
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

    /// Epic Universe is a little closer to SeaWorld than to the rest of Universal
    private static func places(of resort: ParkGroup) -> [CLLocation] {
        let center = CLLocation(latitude: resort.defaultCoordinate.latitude, longitude: resort.defaultCoordinate.longitude)
        switch resort {
        case .disney, .seaworld: return [center]
        case .universal:         return [center, CLLocation(latitude: 28.4435, longitude: -81.4477)]
        }
    }

    static func suggested(last: ParkGroup, location: CLLocationCoordinate2D?) -> ParkGroup {
        guard let location else { return last }
        let here = CLLocation(latitude: location.latitude, longitude: location.longitude)
        let nearest = ParkGroup.allCases
            .map { resort in (resort: resort, distance: places(of: resort).map { here.distance(from: $0) }.min() ?? .infinity) }
            .min { $0.distance < $1.distance }
        guard let nearest, nearest.distance <= nearbyMeters else { return last }
        return nearest.resort
    }
}

private struct LaunchResortView: View {
    let appState: AppState
    let isLoading: Bool
    let onDone: () -> Void

    @State private var suggested: ParkGroup = .disney
    @State private var isNearby = false

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Spacer(minLength: 0).frame(maxHeight: screen.size.height * 0.16)
                    heading.padding(.bottom, 14)
                    ForEach(ParkGroup.allCases) { choice($0) }
                    Spacer(minLength: 24)
                    loading
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, 10)
                .frame(minHeight: screen.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.canvas.ignoresSafeArea())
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

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ThrillTrack").type(20, .bold, .serif).foregroundStyle(Theme.accentText)
            Text("Where are you headed?").type(34, .bold, .serif).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let countdown = TripService.shared.countdownText {
                HStack(spacing: 7) {
                    Image(systemName: "suitcase.fill").foregroundStyle(Theme.accentText).accessibilityHidden(true)
                    Text(countdown.replacingOccurrences(of: " · Day", with: ", day"))
                }
                .type(17)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var loading: some View {
        HStack(spacing: 7) {
            if isLoading {
                ThinkingOrb(size: 14)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.gain).accessibilityHidden(true)
            }
            Text(isLoading ? "Loading wait times" : "Wait times ready")
        }
        .type(15, .semibold)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }

    private func choice(_ resort: ParkGroup) -> some View {
        let highlighted = resort == suggested
        let why = highlighted ? (isNearby ? "You're here" : "Last time") : nil
        return Button {
            if appState.selectedResort != resort { appState.selectedResort = resort }
            onDone()
        } label: {
            ResortChoice(resort: resort, detail: why, isOn: highlighted, symbol: "chevron.right")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resort.rawValue + (highlighted ? (isNearby ? ", you're here" : ", last time") : ""))
    }
}
