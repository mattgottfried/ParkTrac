import SwiftUI
import MapKit
import SwiftData

// MARK: - Map focus (which park the list follows)

/// Zoomed out → all parks; zoomed in near a park → that park; in between → keep what's showing
/// (so the list doesn't flicker while zooming). Pure, unit tested.
/// Bottom panel drag: follows the finger, then snaps open/closed from where it was
/// dropped or how hard it was flicked.
enum PanelDrag {
    /// A drag or flick of at least this many points switches state.
    static let threshold: CGFloat = 60

    static func shouldExpand(wasExpanded: Bool, translation: CGFloat, predicted: CGFloat) -> Bool {
        let move = abs(predicted) > abs(translation) ? predicted : translation
        if move <= -threshold { return true }
        if move >= threshold { return false }
        return wasExpanded
    }

    /// Panel height while dragging (dragging up = negative translation = taller), kept on screen.
    static func height(expanded: Bool, drag: CGFloat, collapsed: CGFloat, full: CGFloat) -> CGFloat {
        let base = expanded ? full : collapsed
        return min(max(base - drag, collapsed * 0.6), full)
    }
}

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
    /// What the panel and this screen share: the open ride, menus and sheets
    @State private var screen = MapScreenState()
    @State private var locationService = LocationService.shared
    @State private var recenterRequest = 0
    @State private var showLocationDenied = false
    @State private var camera: MapCamera?
    /// Until you move the map, it keeps fitting the park as its rides load
    @State private var followsPark = true
    @AppStorage("mapLens") private var lens: MapLens = .wait
    /// The map keeps its place when you come back from another tab
    @State private var hasAppeared = false
    @State private var mapStyleIsHybrid: Bool = false
    @State private var lastAutoZoomedParkId: String? = nil
    @AppStorage("rideSort") private var rideSort: RideSort = .longestWait
    @State private var showTipBoard = false
    /// "Need a break?" suggestion, worked out when the button is tapped
    @State private var restStopText = ""
    @State private var showRestStop = false
    /// Status per ride from the previous refresh, to spot rides that just went DOWN
    @State private var lastStatuses: [String: String] = [:]
    /// Bumped when a Must-Do ride goes DOWN → warning haptic
    @State private var mustDoDownCount = 0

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
            .sheet(isPresented: $showTipBoard) {
                TipBoardView()
            }
            .sheet(isPresented: $screen.showWrapUp) {
                ParkWrapUpSheet(screen: screen, resort: viewModel.selectedGroup)
            }
            .sheet(isPresented: $screen.showParkBingo) {
                ParkBingoScreen(resort: viewModel.selectedGroup)
            }
            .alert("Need a Break?", isPresented: $showRestStop) {
                Button("OK") {}
            } message: {
                Text(restStopText)
            }
            .sheet(item: $screen.rideAction) { action in
                switch action {
                case .addToPlan(let ride):
                    AddPlanItemView(resort: viewModel.selectedGroup.rawValue, prefillRide: ride,
                                    prefillPark: parkName(for: ride))
                case .alert(let ride):
                    SetAlertSheet(ride: ride)
                }
            }
            .sensoryFeedback(.selection, trigger: viewModel.filterPark?.id)
            .sensoryFeedback(.selection, trigger: screen.mustDoOnly)
            .sensoryFeedback(.success, trigger: screen.userRefreshCount)
            .sensoryFeedback(.warning, trigger: mustDoDownCount)
            .sheet(item: $screen.selectedRide) { ride in
                RideDetailSheet(ride: ride, theme: viewModel.selectedGroup.theme, parkGroup: viewModel.selectedGroup,
                                parkName: parkName(for: ride))
            }
    }

    private var map: some View {
        RideMap(screen: screen, camera: camera, lens: lens, isSatellite: mapStyleIsHybrid, recenterRequest: recenterRequest,
                onRecenterWithoutFix: recenterFromLocationService, onMove: mapMoved)
            .overlay(alignment: .top) { controls }
            .overlay(alignment: .bottom) { RideListPanel(screen: screen, location: locationService) }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if viewModel.isLoadingParks {
                    ThinkingOrb(size: 12).frame(width: 44, height: 44).mapControl()
                } else {
                    parkMenu
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { screen.mustDoOnly.toggle() } label: {
                        icon(screen.mustDoOnly ? "star.fill" : "star", isOn: screen.mustDoOnly)
                    }
                    .accessibilityLabel("Must-Dos only")
                    .accessibilityAddTraits(screen.mustDoOnly ? .isSelected : [])
                    layersMenu
                    Button { recenterOnMe() } label: { icon(locationAllowed ? "location.fill" : "location") }
                        .accessibilityLabel("Show my location")
                    moreMenu
                }
                .padding(.horizontal, 4)
                .mapControl()
            }
            MapLensSwitch(lens: $lens)
            if let note = lensNote {
                Text(note).font(.caption.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 6).mapControl()
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func icon(_ name: String, isOn: Bool = false) -> some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(isOn ? Theme.accentText : Color.primary)
            .frame(width: 42, height: 44)
            .contentShape(Rectangle())
    }

    /// Why there are no numbers, when there aren't any
    private var lensNote: String? {
        guard !viewModel.allRides.isEmpty else { return nil }
        switch lens {
        case .wait:  return nil
        case .usual: return GoodTimeService.shared.usuals.isEmpty ? "No usual waits to compare with yet" : nil
        case .walk:
            guard let me = locationService.userCoordinate else { return "Turn on your location to see walks" }
            return locationService.nearestPark(from: viewModel.currentParks) == nil
                && !viewModel.currentParks.compactMap(\.coordinate).contains(where: { WalkEstimate.minutes(from: me, to: $0) != nil })
                ? "Walks show once you're at a park" : nil
        }
    }

    /// Follows the map as you zoom; pick one to go there
    private var parkMenu: some View {
        Menu {
            Picker("Park", selection: Binding(get: { viewModel.filterPark?.id ?? "" }, set: { id in
                focus(viewModel.currentParks.first { $0.id == id })
            })) {
                Text("All Parks").tag("")
                ForEach(viewModel.currentParks) { Text($0.name).tag($0.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(viewModel.filterPark?.name ?? "All Parks").lineLimit(1).minimumScaleFactor(0.8)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .mapControl()
        }
        .accessibilityLabel("Park: \(viewModel.filterPark?.name ?? "All Parks")")
        .accessibilityHint("Choose a park. It also changes as you zoom the map.")
        .accessibilityIdentifier("parkMenu")
    }

    private var layersMenu: some View {
        Menu {
            Toggle("Satellite", systemImage: "globe.americas.fill", isOn: $mapStyleIsHybrid)
            Toggle("Pass Discounts", systemImage: "tag.fill", isOn: Bindable(PocketPlaces.shared).showsOnMap)
        } label: {
            icon("square.3.layers.3d", isOn: mapStyleIsHybrid || PocketPlaces.shared.showsOnMap)
        }
        .accessibilityLabel("Map layers")
        .accessibilityIdentifier("mapLayers")
    }

    private var moreMenu: some View {
        let parked = ParkingService.shared.spot(for: appState.selectedResort) != nil
        return Menu {
            Button("Tip Board", systemImage: "list.star") { showTipBoard = true }
            Button(parked ? "Find My Car" : "Save Parking Spot", systemImage: parked ? "car.fill" : "car") {
                DeepLinkRouter.shared.open(.parking)
            }
            Button("Find a Rest Stop", systemImage: "figure.seated.side.air.distribution") {
                restStopText = restStopSuggestion.map(RestStopSuggestion.text)
                    ?? "No indoor rest spot found right now — check back after the next refresh."
                showRestStop = true
            }
        } label: {
            icon("ellipsis")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("mapMore")
    }

    // MARK: Moving the map

    /// Goes to a park, or the whole resort, and keeps it framed until you move the map
    private func focus(_ park: ParkEntity?) {
        if viewModel.filterPark?.id != park?.id { viewModel.filterPark = park }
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
        return MapCamera.rect(around: viewModel.allRides.compactMap { ride in
            guard park == nil || ride.parkId == park?.id, let place = ride.coordinate else { return nil }
            if let center = centers[ride.parkId], center.distance(to: MKMapPoint(place)) > 2000 { return nil }
            return place
        })
    }

    /// Follows the resort, the settings, where you are, and links to a ride
    private var trackedMap: some View {
        map
        .task {
            mapStyleIsHybrid = appState.defaultMapIsSatellite
            if appState.sortRidesAlphabetically != (rideSort == .name) {
                rideSort = appState.sortRidesAlphabetically ? .name : .longestWait
            }
            viewModel.rideSort = rideSort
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
            screen.expanded = false
            focus(nil)
            // Someone at a park there is taken to it
            lastAutoZoomedParkId = nil
            autoZoomIfInsidePark()
        }
        // Settings' A–Z toggle and the list's sort menu mirror each other
        .onChange(of: appState.sortRidesAlphabetically) { _, val in
            if val != (rideSort == .name) { rideSort = val ? .name : .longestWait }
        }
        .onChange(of: rideSort) { _, sort in
            viewModel.rideSort = sort
            if appState.sortRidesAlphabetically != (sort == .name) {
                appState.sortRidesAlphabetically = (sort == .name)
            }
        }
        .onChange(of: appState.defaultMapIsSatellite)   { _, val in mapStyleIsHybrid = val }
        .onChange(of: locationService.userCoordinate?.latitude) { _, _ in autoZoomIfInsidePark() }
        .onChange(of: viewModel.currentParks) { _, _ in autoZoomIfInsidePark() }
        // A park's rides arrive one park at a time
        .onChange(of: viewModel.allRides.count) { _, _ in if followsPark { fitPark() } }
        .task(id: "\(appState.selectedResort.rawValue)|\(PocketPlaces.shared.showsOnMap)|\(viewModel.currentParks.count)") {
            let places = PocketPlaces.shared
            if places.showsOnMap { await places.load(appState.selectedResort, parks: viewModel.currentParks, near: locationService.userCoordinate) }
        }
        .onChange(of: DeepLinkRouter.shared.pendingRideId, initial: true) { _, _ in openPendingRide() }
        .onChange(of: DeepLinkRouter.shared.waitTimesReselectCount) { _, _ in
            // Tab tapped again: back to the whole park, or the whole resort
            screen.expanded = false
            focus(viewModel.filterPark)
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

    // MARK: - Deep Link

    /// Opens the ride sheet requested by a deep link / notification once the ride is loaded.
    private func openPendingRide() {
        let router = DeepLinkRouter.shared
        guard let id = router.pendingRideId else { return }
        if let ride = viewModel.allRides.first(where: { $0.id == id }) {
            router.pendingRideId = nil
            screen.selectedRide = ride
        } else if viewModel.lastRefreshed != nil && !viewModel.isLoading {
            // Loaded and still not found (e.g. other resort) — drop it rather than pop up later
            router.pendingRideId = nil
        }
    }

    // MARK: - Zoom-Based Auto-Select

    /// The list (and hours bar) follow the map: zoomed out → all parks, zoomed into a park → that park.
    private func mapMoved(_ seen: MKCoordinateRegion) {
        followsPark = false
        let parks = viewModel.currentParks.compactMap { park -> (id: String, coordinate: CLLocationCoordinate2D)? in
            park.coordinate.map { (id: park.id, coordinate: $0) }
        }
        let resortSpan = rideArea(nil).map { MKCoordinateRegion($0).span.latitudeDelta } ?? .infinity
        switch MapFocus.decide(span: seen.span.latitudeDelta, center: seen.center, parks: parks, resortSpan: resortSpan) {
        case .allParks:
            if viewModel.filterPark != nil { viewModel.filterPark = nil }
        case .park(let id):
            if viewModel.filterPark?.id != id {
                viewModel.filterPark = viewModel.currentParks.first { $0.id == id }
            }
        case .keep:
            break
        }
    }

    // MARK: - GPS Auto-Zoom

    private var locationAllowed: Bool {
        locationService.authorizationStatus == .authorizedWhenInUse
            || locationService.authorizationStatus == .authorizedAlways
    }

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
            recenterRequest += 1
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
            .map { (name: $0.name, isOperating: $0.isOperating, waitMinutes: $0.waitMinutes) }
        return RestStopSuggestion.pick(shows: shows, rides: rides, resort: viewModel.selectedGroup)
    }
}
