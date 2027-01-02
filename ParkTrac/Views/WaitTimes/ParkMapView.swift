import SwiftUI
import MapKit
import SwiftData

// MARK: - Map focus (which park the list follows)

/// Zoomed out → all parks; zoomed in near a park → that park; in between → keep what's showing
/// (so the list doesn't flicker while zooming). Pure, unit tested.
enum MapFocus: Equatable {
    case allParks
    case park(String)
    case keep

    static let allParksSpan = 0.05
    static let parkSpan = 0.035
    static let maxParkDistance: CLLocationDistance = 3000

    static func decide(span: Double, center: CLLocationCoordinate2D,
                       parks: [(id: String, coordinate: CLLocationCoordinate2D)],
                       resortSpan: Double = .infinity) -> MapFocus {
        // SeaWorld's parks are next door to each other, so its whole resort fits in a small span
        if span >= min(allParksSpan, resortSpan * 0.95) { return .allParks }
        guard span <= min(parkSpan, resortSpan * 0.65) else { return .keep }
        let here = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let nearest = parks
            .map { (id: $0.id, distance: here.distance(from: CLLocation(latitude: $0.coordinate.latitude,
                                                                          longitude: $0.coordinate.longitude))) }
            .filter { $0.distance <= maxParkDistance }
            .min { $0.distance < $1.distance }
        // Zoomed in somewhere that isn't a park (Disney Springs, CityWalk) → whole resort
        return nearest.map { .park($0.id) } ?? .allParks
    }
}

/// A ride's wait as a pin says it (pure, unit tested). `MapPins` builds the map's pins from it.
struct RidePinContent: Equatable {
    enum Tint { case short, medium, long, noWait, down, closed }

    let text: String
    let tint: Tint
    let isOperating: Bool
    let name: String
    let spokenStatus: String

    init(_ ride: DisplayRide) {
        if ride.status == "DOWN" {
            (text, tint) = ("⚠", .down)
        } else if !ride.isOperating {
            (text, tint) = ("✕", .closed)
        } else if let minutes = ride.waitMinutes {
            (text, tint) = ("\(minutes)", minutes < 30 ? .short : minutes < 60 ? .medium : .long)
        } else {
            (text, tint) = ("—", .noWait)
        }
        isOperating = ride.isOperating
        name = ride.name
        spokenStatus = ride.spokenStatus
    }
}

// MARK: - Main Park Map View

struct ParkMapView: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.tabBarRoom) private var tabBarRoom
    @Environment(\.verticalSizeClass) private var heightClass
    /// What the map, the ride card, the list and the ride page share
    @State private var screen = MapScreenState()
    @State private var locationService = LocationService.shared
    @State private var showLocationDenied = false
    @State private var camera: MapCamera?
    /// Until you move the map, it keeps fitting the park as its rides load
    @State private var followsPark = true
    @AppStorage("mapLens") private var lens: MapLens = .wait
    @AppStorage("rideListSort") private var listSort: RideListSort = .best
    /// The map keeps its place when you come back from another tab
    @State private var hasAppeared = false
    @State private var isSatellite = false
    @State private var lastAutoZoomedParkId: String?
    /// "Need a break?" suggestion, worked out when the button is tapped
    @State private var restStopText = ""
    @State private var showRestStop = false
    /// Status per ride from the previous refresh, to spot rides that just went DOWN
    @State private var lastStatuses: [String: String] = [:]
    /// Bumped when a Must-Do ride goes DOWN → warning haptic
    @State private var mustDoDownCount = 0
    /// What floats over the map, from the screen's own edges
    @State private var top: CGFloat = 130
    @State private var controlsTop: CGFloat = 612
    @State private var height: CGFloat = 956

    /// Day or night, whatever All rides has told the system
    private var palette: WaitsPalette { NavyPage.shared.palette ?? .of(scheme) }

    private var bottom: CGFloat { heightClass == .compact ? 24 : max(0, height - controlsTop) }

    // In three parts: as one expression it takes the compiler too long
    var body: some View {
        trackedMap
            .alert("Location Is Off", isPresented: $showLocationDenied) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow ThrillTrack to use your location in Settings to see where you are on the map.")
            }
            .alert("Need a Break?", isPresented: $showRestStop) {
                Button("OK") {}
            } message: {
                Text(restStopText)
            }
            .sheet(item: $screen.sheet, onDismiss: openAfterSheet) { MapSheetContent(sheet: $0, screen: screen).likeTheMap(palette) }
            .sheet(item: $screen.rideAction) { action in
                Group {
                    switch action {
                    case .addToPlan(let ride):
                        AddPlanItemView(resort: viewModel.selectedGroup.rawValue, prefillRide: ride, prefillPark: parkName(for: ride))
                    case .alert(let ride):
                        SetAlertSheet(ride: ride)
                    }
                }
                .likeTheMap(palette)
            }
            .sheet(isPresented: Binding(get: { screen.openRideId != nil }, set: { if !$0 { screen.openRideId = nil } })) {
                RidePage(screen: screen, palette: palette)
                    .presentationDetents([.height(screen.pageHeight), .large])
                    .presentationDragIndicator(.hidden)
                    .presentationCornerRadius(32)
                    .presentationBackground(palette.card)
                    // The map above the page stays bright, and another pin opens its page
                    .presentationBackgroundInteraction(.enabled(upThrough: .height(screen.pageHeight)))
            }
            .sensoryFeedback(.selection, trigger: viewModel.filterPark?.id)
            .sensoryFeedback(.selection, trigger: screen.mustDoOnly)
            .sensoryFeedback(.success, trigger: screen.userRefreshCount)
            .sensoryFeedback(.warning, trigger: mustDoDownCount)
    }

    /// All rides covers the map: VoiceOver shouldn't find what's behind it
    private var isCovered: Bool { screen.showsList && screen.openRideId == nil }

    private var map: some View {
        RideMap(screen: screen, camera: camera, lens: lens, isSatellite: isSatellite, top: top, bottom: bottom,
                onRecenterWithoutFix: recenterFromLocationService, onMove: mapMoved)
            .accessibilityHidden(isCovered)
            .overlay(alignment: .top) {
                // The black clock can't be read on a dark photo
                if isSatellite, palette != .night {
                    LinearGradient(stops: [.init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.7), location: 0.6), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 74)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { new in
                height = new
                screen.pageHeight = new * 0.66
            }
            .overlay {
                if screen.panel != nil {
                    Color.clear.contentShape(Rectangle()).ignoresSafeArea()
                        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { screen.panel = nil } }
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .top) {
                MapTop(screen: screen, lens: lens, isBehindPage: screen.openRideId != nil)
                    .accessibilityHidden(isCovered)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY.rounded() } action: { top = $0 }
            }
            .overlay(alignment: .bottomLeading) {
                controls
                    .accessibilityHidden(isCovered)
                    .opacity(screen.openRideId == nil ? 1 : 0)
                    .animation(.easeInOut(duration: 0.25), value: screen.openRideId == nil)
            }
            .overlay {
                if screen.showsList {
                    RideListPage(screen: screen)
                    .onNavy()
                    // A ride's page is about where it is, so the map shows behind it
                    .opacity(screen.openRideId == nil ? 1 : 0)
                    .allowsHitTesting(screen.openRideId == nil)
                    .animation(.easeInOut(duration: 0.25), value: screen.openRideId == nil)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .background { RideBoardFeed(screen: screen) }
            // Searching All rides would push the controls up, and the map would shrink the park to fit above them
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            MapControls(screen: screen, lens: lens, onLocate: recenterOnMe)
                .overlay(alignment: .topTrailing) {
                    ZStack {
                        if let panel = screen.panel, panel != .parks {
                            MapMenu(screen: screen, lens: $lens, isSatellite: $isSatellite, onRest: suggestRest)
                                .padding(.trailing, 12)
                                .transition(.scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                }
            RideDeck(screen: screen)
            ParkBar(screen: screen)
                .overlay(alignment: .top) {
                    ZStack {
                        if screen.panel == .parks {
                            ParkList(screen: screen).transition(.scale(scale: 0.95, anchor: .bottom).combined(with: .opacity))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                }
        }
        .onNavy()
        // On its side the map needs the room beside them
        .frame(maxWidth: heightClass == .compact ? 440 : 560)
        .padding(.bottom, tabBarRoom)
        .modifier(SwipeUpForRides(screen: screen))
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY.rounded() } action: { controlsTop = $0 }
    }

    // MARK: Moving the map

    /// Goes to a park, or the whole resort, and keeps it framed until you move the map
    private func focus(_ park: ParkEntity?) {
        if viewModel.filterPark?.id != park?.id { viewModel.filterPark = park }
        screen.cardId = nil
        followsPark = true
        fitPark()
    }

    private func fitPark() {
        let park = viewModel.filterPark
        let rect = rideArea(park) ?? park?.coordinate.flatMap { MapCamera.rect(around: [$0], minimumMeters: 1000) }
            ?? MKMapRect(appState.selectedResort.defaultRegion)
        go(to: rect)
    }

    private func go(to rect: MKMapRect) { camera = MapCamera(id: (camera?.id ?? 0) + 1, rect: rect) }

    /// Around a park's rides, or every park's. A ride listed far from its park is left out.
    private func rideArea(_ park: ParkEntity?) -> MKMapRect? {
        let centers = Dictionary(viewModel.currentParks.compactMap { p in p.coordinate.map { (p.id, MKMapPoint($0)) } }, uniquingKeysWith: { first, _ in first })
        return MapCamera.rect(around: viewModel.listedRides.compactMap { ride in
            guard park == nil || ride.parkId == park?.id, let place = ride.coordinate else { return nil }
            if let center = centers[ride.parkId], center.distance(to: MKMapPoint(place)) > 2000 { return nil }
            return place
        })
    }

    /// Follows the resort, the settings, where you are, and links to a ride
    private var trackedMap: some View {
        map
        .task {
            isSatellite = appState.defaultMapIsSatellite
            if appState.sortRidesAlphabetically != (listSort == .name) { listSort = appState.sortRidesAlphabetically ? .name : .best }
            viewModel.rideSort = listSort == .name ? .name : .longestWait
            let resortChanged = viewModel.selectedGroup != appState.selectedResort
            viewModel.selectedGroup = appState.selectedResort
            if resortChanged || !hasAppeared {
                hasAppeared = true
                focus(nil)
            }
            // Loading and refreshing are `LiveUpdates`' job. The map is where location is asked for.
            locationService.requestAndStart()
            // Parks were probably loaded before the map opened
            autoZoomIfInsidePark()
        }
        .onChange(of: appState.selectedResort) { _, resort in
            viewModel.selectedGroup = resort
            screen.panel = nil
            screen.openRideId = nil
            focus(nil)
            // Someone at a park there is taken to it
            lastAutoZoomedParkId = nil
            autoZoomIfInsidePark()
        }
        // Settings' A–Z toggle and the list's order mirror each other
        .onChange(of: appState.sortRidesAlphabetically) { _, isOn in
            if isOn != (listSort == .name) { listSort = isOn ? .name : .best }
        }
        .onChange(of: listSort) { _, sort in
            viewModel.rideSort = sort == .name ? .name : .longestWait
            if appState.sortRidesAlphabetically != (sort == .name) { appState.sortRidesAlphabetically = sort == .name }
        }
        .onChange(of: appState.defaultMapIsSatellite) { _, isOn in isSatellite = isOn }
        .onChange(of: locationService.userCoordinate?.latitude) { _, _ in autoZoomIfInsidePark() }
        .onChange(of: viewModel.currentParks) { _, _ in autoZoomIfInsidePark() }
        // A park's rides arrive one park at a time
        .onChange(of: viewModel.allRides.count) { _, _ in if followsPark { fitPark() } }
        .onChange(of: screen.parkRequests) { _, _ in focus(viewModel.currentParks.first { $0.id == screen.wantedPark }) }
        .task(id: "\(appState.selectedResort.rawValue)|\(PocketPlaces.shared.showsOnMap)|\(viewModel.currentParks.count)") {
            let places = PocketPlaces.shared
            if places.showsOnMap { await places.load(appState.selectedResort, parks: viewModel.currentParks, near: locationService.userCoordinate) }
        }
        .onChange(of: DeepLinkRouter.shared.pendingRideId, initial: true) { _, _ in openPendingRide() }
        // A white clock over All rides, once it has covered the map
        .task(id: screen.showsList && screen.openRideId == nil && screen.rideAction == nil && screen.sheet == nil) {
            guard screen.showsList, screen.openRideId == nil, screen.rideAction == nil, screen.sheet == nil else { NavyPage.shared.palette = nil; return }
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled { NavyPage.shared.palette = .of(scheme) }
        }
        // A page left open would cover the tab a link opened
        .onChange(of: DeepLinkRouter.shared.tab) { _, tab in if tab != .parks { screen.openRideId = nil } }
        .onChange(of: DeepLinkRouter.shared.waitTimesReselectCount) { _, _ in
            // Tab tapped again: back to the map, with the whole park or the whole resort on it
            screen.panel = nil
            if screen.showsList { withAnimation(.snappy(duration: 0.3)) { screen.showsList = false } } else { focus(viewModel.filterPark) }
        }
        .onChange(of: viewModel.lastRefreshed) { _, _ in
            openPendingRide()
            noteMustDoDowntime()
        }
    }

    private func parkName(for ride: DisplayRide) -> String {
        viewModel.currentParks.first(where: { $0.id == ride.parkId })?.name ?? ""
    }

    // MARK: - Must-Do downtime

    /// Warning haptic when a Must-Do ride flips to DOWN between refreshes (first load doesn't count).
    private func noteMustDoDowntime() {
        let wentDown = viewModel.allRides.contains { ride in
            guard ride.status == "DOWN", appState.wishList.contains(ride.id),
                  let previous = lastStatuses[ride.id] else { return false }
            return previous != "DOWN"
        }
        lastStatuses = Dictionary(viewModel.allRides.map { ($0.id, $0.status ?? "") },
                                  uniquingKeysWith: { first, _ in first })
        if wentDown { mustDoDownCount += 1 }
    }

    // MARK: - Ride pages

    /// Opens the ride a link or a notification asked for once it's loaded.
    private func openPendingRide() {
        let router = DeepLinkRouter.shared
        guard let id = router.pendingRideId else { return }
        if let ride = RideCatalog.live(id, in: viewModel.listedRides) {
            router.pendingRideId = nil
            screen.sheet = nil
            screen.openRideId = ride.id
        } else if viewModel.lastRefreshed != nil && !viewModel.isLoading {
            // Loaded and still not found (e.g. other resort) — drop it rather than pop up later
            router.pendingRideId = nil
        }
    }

    private func openAfterSheet() {
        guard let id = screen.openAfterSheet else { return }
        screen.openAfterSheet = nil
        screen.openRideId = id
    }

    // MARK: - Zoom-Based Auto-Select

    /// The cards, the list and the hours follow the map: zoomed out → all parks, zoomed into a park → that park.
    private func mapMoved(_ seen: MKCoordinateRegion) {
        // A ride's page has zoomed in on it; that isn't you going to another park
        guard screen.openRideId == nil else { return }
        followsPark = false
        let parks = viewModel.currentParks.compactMap { park -> (id: String, coordinate: CLLocationCoordinate2D)? in
            park.coordinate.map { (id: park.id, coordinate: $0) }
        }
        let resortSpan = rideArea(nil).map { MKCoordinateRegion($0).span.latitudeDelta } ?? .infinity
        switch MapFocus.decide(span: seen.span.latitudeDelta, center: seen.center, parks: parks, resortSpan: resortSpan) {
        case .allParks:
            if viewModel.filterPark != nil { viewModel.filterPark = nil }
        case .park(let id):
            guard viewModel.filterPark?.id != id else { break }
            // Zooming in on the ride you tapped keeps its card
            if let card = screen.board.brief(screen.cardId), card.ride.parkId != id { screen.cardId = nil }
            viewModel.filterPark = viewModel.currentParks.first { $0.id == id }
        case .keep:
            break
        }
    }

    // MARK: - GPS Auto-Zoom

    /// "My location" button: asks for permission if needed (or opens Settings if it was
    /// denied), otherwise centers the map on the blue dot.
    private func recenterOnMe() {
        switch locationService.authorizationStatus {
        case .denied, .restricted:
            showLocationDenied = true
        case .notDetermined:
            locationService.requestAndStart()
        default:
            followsPark = false
            screen.recenterCount += 1
        }
    }

    /// The map has no fix yet — use the location service's (coarser) one if there is one.
    private func recenterFromLocationService() {
        guard let me = locationService.userCoordinate else { return }
        followsPark = false
        if let rect = MapCamera.rect(around: [me], minimumMeters: 400) { go(to: rect) }
    }

    private func autoZoomIfInsidePark() {
        guard let nearest = locationService.nearestPark(from: viewModel.currentParks) else { return }
        guard nearest.id != lastAutoZoomedParkId else { return }
        lastAutoZoomedParkId = nearest.id
        focus(nearest)
    }

    // MARK: - Rest stop

    private func suggestRest() {
        restStopText = restStopSuggestion.map(RestStopSuggestion.text)
            ?? "No indoor rest spot found right now. Check back after the next refresh."
        showRestStop = true
    }

    /// Somewhere indoor and seated right now — a show starting soon, else the shortest-wait
    /// indoor ride. Uses whichever parks are in scope (the focused park, or the whole resort).
    private var restStopSuggestion: RestStopSuggestion.Kind? {
        let now = Date()
        let shows = viewModel.currentShows.map { show -> (name: String, isOperating: Bool, startsInMinutes: Int?) in
            let minutes = show.nextShowtime.map { Int($0.timeIntervalSince(now) / 60) }
            return (show.name, show.isOperating, minutes)
        }
        let rides = viewModel.allRides
            .filter { viewModel.filterPark == nil || $0.parkId == viewModel.filterPark?.id }
            .map { (name: $0.officialName, isOperating: $0.isOperating, waitMinutes: $0.waitMinutes) }
        return RestStopSuggestion.pick(shows: shows, rides: rides, resort: viewModel.selectedGroup)
    }
}
