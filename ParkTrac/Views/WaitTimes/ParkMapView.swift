import SwiftUI
import MapKit
import SwiftData

// MARK: - Ride Annotation Model

final class RidePointAnnotation: MKPointAnnotation {
    /// Kept current on every refresh, so tapping a pin opens the ride as it is now
    var ride: DisplayRide
    init(ride: DisplayRide) {
        self.ride = ride
        super.init()
        coordinate = ride.coordinate!
        title = ride.name
    }
}

/// Where you parked (ParkingService). Tapping it opens the parking sheet.
final class ParkingPointAnnotation: MKPointAnnotation {}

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
                       parks: [(id: String, coordinate: CLLocationCoordinate2D)]) -> MapFocus {
        if span >= allParksSpan { return .allParks }
        guard span <= parkSpan else { return .keep }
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

// MARK: - Custom UIKit Annotation View

/// What a ride pin shows (pure, unit tested). A pin is laid out again only when this changes —
/// most waits stay the same from one refresh, or one map move, to the next.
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

    var color: UIColor {
        switch tint {
        case .short:  return .systemGreen
        case .medium: return UIColor(red: 1, green: 0.75, blue: 0, alpha: 1)
        case .long:   return .systemRed
        case .noWait: return .systemBlue
        case .down:   return UIColor(red: 1, green: 0.55, blue: 0, alpha: 1)
        case .closed: return .systemGray
        }
    }
}

final class RideAnnotationView: MKAnnotationView, UIContextMenuInteractionDelegate {
    static let reuseID = "RideAnnotationView"

    private let bubble = UIView()
    private let label  = UILabel()
    private let pointer = UIView()

    var onTap: (() -> Void)?
    /// Long-press menu (same actions as the ride card's context menu), built on demand
    var menuProvider: (() -> UIMenu?)?
    /// What's laid out now (a Dynamic Type change lays it out again)
    private var shown: RidePinContent?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setup()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: RideAnnotationView, _: UITraitCollection) in
            if let shown = view.shown { view.layOut(shown) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        shown = nil
    }

    private func setup() {
        isOpaque = false
        backgroundColor = .clear
        centerOffset = CGPoint(x: 0, y: -22)

        bubble.layer.cornerRadius = 10
        bubble.layer.shadowColor  = UIColor.black.cgColor
        bubble.layer.shadowOpacity = 0.25
        bubble.layer.shadowRadius  = 3
        bubble.layer.shadowOffset  = CGSize(width: 0, height: 2)
        addSubview(bubble)

        label.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        bubble.addSubview(label)

        // Small triangle pointer at bottom
        pointer.backgroundColor = .clear
        addSubview(pointer)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))

        // VoiceOver: the pin is one button; label/value are set in configure()
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "Shows wait predictions and details"
    }

    func configure(ride: DisplayRide) {
        let content = RidePinContent(ride)
        guard content != shown else { return }
        layOut(content)
    }

    private func layOut(_ content: RidePinContent) {
        shown = content
        let color = content.color
        bubble.backgroundColor = color
        label.textColor = .white
        label.text = content.text

        // Size — the number follows Dynamic Type (capped so pins don't swallow the map)
        let font = UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: .systemFont(ofSize: 13, weight: .bold), maximumPointSize: 22)
        label.font = font
        let textWidth = ceil((content.text as NSString).size(withAttributes: [.font: font]).width)
        let bubbleW = max(40, textWidth + 16)
        let bubbleH = max(28, ceil(font.lineHeight) + 10)
        bubble.frame = CGRect(x: 0, y: 0, width: bubbleW, height: bubbleH)
        // Without a path, every pin's shadow is worked out again on each frame the map moves
        bubble.layer.shadowPath = UIBezierPath(roundedRect: bubble.bounds, cornerRadius: 10).cgPath
        label.frame   = bubble.bounds.insetBy(dx: 4, dy: 2)
        centerOffset = CGPoint(x: 0, y: -(bubbleH + 5) / 2 - 5)

        // Pointer triangle (drawn as a rotated square). Reset the transform before
        // setting the frame — frame is undefined while a rotation is applied.
        pointer.transform = .identity
        pointer.frame = CGRect(x: bubbleW/2 - 5, y: bubbleH - 3, width: 10, height: 10)
        pointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
        pointer.backgroundColor = color
        pointer.layer.cornerRadius = 1

        // Size only: MapKit owns where the pin is
        bounds = CGRect(x: 0, y: 0, width: bubbleW, height: bubbleH + 5)
        alpha = content.isOperating ? 1.0 : 0.6

        accessibilityLabel = content.name
        accessibilityValue = content.spokenStatus
    }

    @objc private func tapped() { onTap?() }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard menuProvider != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menuProvider?()
        }
    }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }
}

// MARK: - Styled Map (UIViewRepresentable)

struct StyledMapUIView: UIViewRepresentable {
    @Binding var region: MKCoordinateRegion
    var rides: [DisplayRide]
    var isSatellite: Bool
    var onSelectRide: (DisplayRide) -> Void
    var makeMenu: (DisplayRide) -> UIMenu? = { _ in nil }
    /// Today's car spot at this resort, shown as a car pin
    var parkingSpot: ParkingSpot? = nil
    var onSelectParking: () -> Void = {}
    /// Pass discounts, when that filter is on
    var discounts: [PocketPin] = []
    /// Bumped by the "my location" button: center on the blue dot (MapKit's precise fix)
    var recenterRequest: Int = 0
    /// Called when the map has no fix yet, so the caller can fall back to its own location
    var onRecenterWithoutFix: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = false
        map.register(RideAnnotationView.self, forAnnotationViewWithReuseIdentifier: RideAnnotationView.reuseID)
        map.preferredConfiguration = Self.configuration(satellite: isSatellite)
        context.coordinator.isSatellite = isSatellite
        context.coordinator.lastRecenterRequest = recenterRequest
        return map
    }

    /// Apple Maps base layer (no API key). Muted standard keeps the colored wait pins
    /// prominent; Apple's own attraction labels are filtered out so they don't clash
    /// with the ride pins, but restrooms and food stay visible.
    static func configuration(satellite: Bool) -> MKMapConfiguration {
        let poiFilter = MKPointOfInterestFilter(including: [.restroom, .restaurant, .cafe, .parking])
        if satellite {
            let config = MKHybridMapConfiguration(elevationStyle: .realistic)
            config.pointOfInterestFilter = poiFilter
            return config
        }
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = poiFilter
        return config
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self

        // Satellite toggle
        if isSatellite != context.coordinator.isSatellite {
            context.coordinator.isSatellite = isSatellite
            map.preferredConfiguration = Self.configuration(satellite: isSatellite)
        }

        // "My location" button: center on the blue dot at street level, then write the region
        // back so the sync below doesn't snap it away
        var recentered = false
        if recenterRequest != context.coordinator.lastRecenterRequest {
            context.coordinator.lastRecenterRequest = recenterRequest
            if let fix = map.userLocation.location, CLLocationCoordinate2DIsValid(fix.coordinate) {
                let r = MKCoordinateRegion(center: fix.coordinate,
                                           span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))
                map.setRegion(r, animated: true)
                DispatchQueue.main.async { self.region = r }
                recentered = true
            } else {
                DispatchQueue.main.async { onRecenterWithoutFix() }
            }
        }

        // Region (only if significantly different to avoid fighting user pans)
        if !recentered && !context.coordinator.isUserInteracting {
            let cur = map.region
            let deltaLat = abs(cur.center.latitude  - region.center.latitude)
            let deltaLon = abs(cur.center.longitude - region.center.longitude)
            if deltaLat > 0.001 || deltaLon > 0.001 {
                map.setRegion(region, animated: true)
            }
        }

        // Ride pins: add and remove what changed, refresh the rest
        let annotations = map.annotations
        let existing = annotations.compactMap { $0 as? RidePointAnnotation }
        let current = Dictionary(rides.filter { $0.coordinate != nil }.map { ($0.id, $0) },
                                 uniquingKeysWith: { first, _ in first })
        let existingIds = Set(existing.map(\.ride.id))
        let gone = existing.filter { current[$0.ride.id] == nil }
        if !gone.isEmpty { map.removeAnnotations(gone) }
        let new = current.values.filter { !existingIds.contains($0.id) }
        if !new.isEmpty { map.addAnnotations(new.map { RidePointAnnotation(ride: $0) }) }
        for annotation in existing {
            guard let ride = current[annotation.ride.id] else { continue }
            annotation.ride = ride
            (map.view(for: annotation) as? RideAnnotationView)?.configure(ride: ride)
        }

        // Car pin: replace when the spot moves or is cleared
        let oldCar = annotations.compactMap { $0 as? ParkingPointAnnotation }
        let newCoord = parkingSpot?.coordinate
        let carUnchanged = (oldCar.isEmpty && newCoord == nil) || (oldCar.count == 1 && newCoord.map {
            oldCar[0].coordinate.latitude == $0.latitude && oldCar[0].coordinate.longitude == $0.longitude
                && oldCar[0].title == parkingSpot?.title
        } == true)
        if !carUnchanged {
            map.removeAnnotations(oldCar)
            if let newCoord, let spot = parkingSpot {
                let car = ParkingPointAnnotation()
                car.coordinate = newCoord
                car.title = spot.title
                map.addAnnotation(car)
            }
        }

        PocketMapPins.sync(map, annotations, to: discounts)
    }

    // MARK: Coordinator
    class Coordinator: NSObject, MKMapViewDelegate {
        var parent: StyledMapUIView
        var isSatellite = false
        var isUserInteracting = false
        var lastRecenterRequest = 0

        init(_ parent: StyledMapUIView) { self.parent = parent }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is ParkingPointAnnotation {
                let id = "ParkingPin"
                let view = map.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView
                    ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
                view.annotation = annotation
                view.glyphImage = UIImage(systemName: "car.fill")
                view.markerTintColor = .systemBlue
                view.displayPriority = .required
                view.titleVisibility = .visible
                view.accessibilityLabel = "Your car"
                return view
            }
            guard let ra = annotation as? RidePointAnnotation else { return PocketMapPins.view(for: annotation, on: map) }
            let view = map.dequeueReusableAnnotationView(withIdentifier: RideAnnotationView.reuseID, for: annotation) as! RideAnnotationView
            view.configure(ride: ra.ride)
            view.onTap = { [weak self, weak ra] in
                if let ra { self?.parent.onSelectRide(ra.ride) }
            }
            view.menuProvider = { [weak self, weak ra] in ra.flatMap { self?.parent.makeMenu($0.ride) } }
            return view
        }

        func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
            if PocketMapPins.open(annotation, on: map) { return }
            guard annotation is ParkingPointAnnotation else { return }
            map.deselectAnnotation(annotation, animated: false)
            parent.onSelectParking()
        }

        // Track user pan/zoom so we don't override it
        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
            if let view = map.subviews.first, view.gestureRecognizers?.contains(where: { $0.state == .began || $0.state == .changed }) == true {
                isUserInteracting = true
            }
        }
        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            isUserInteracting = false
            // Write the user's final position back into the binding so the next
            // updateUIView call doesn't see a drift and snap back.
            let r = map.region
            DispatchQueue.main.async { self.parent.region = r }
        }
    }
}

// MARK: - Main Park Map View

struct ParkMapView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhaseValue
    @Environment(\.modelContext) private var modelContext
    @Environment(WaitTimesViewModel.self) private var viewModel
    /// What the panel and this screen share: the open ride, menus and sheets
    @State private var screen = MapScreenState()
    @State private var locationService = LocationService.shared
    @State private var recenterRequest = 0
    @State private var showLocationDenied = false
    @State private var region: MKCoordinateRegion = ParkGroup.disney.defaultRegion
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
    /// "<parkId>-<openingTime>" of the rope-drop activity we last started —
    /// prevents the 60s auto-refresh from restarting it every cycle.
    @State private var lastRopeDropKey: String? = nil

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
        ZStack(alignment: .top) {
            StyledMapUIView(
                region: $region,
                rides: viewModel.ridesWithLocation,
                isSatellite: mapStyleIsHybrid,
                onSelectRide: { screen.selectedRide = $0 },
                makeMenu: { pinMenu(for: $0) },
                parkingSpot: ParkingService.shared.spot(for: appState.selectedResort),
                onSelectParking: { DeepLinkRouter.shared.open(.parking) },
                discounts: PocketPlaces.shared.mapPins(appState.selectedResort),
                recenterRequest: recenterRequest,
                onRecenterWithoutFix: recenterFromLocationService
            )
            .ignoresSafeArea()

            // Top overlay: satellite toggle + park chips
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        mapStyleIsHybrid.toggle()
                    } label: {
                        Image(systemName: mapStyleIsHybrid ? "map" : "globe.americas.fill")
                            .font(.body.weight(.medium))
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel(mapStyleIsHybrid ? "Show standard map" : "Show satellite map")
                    Spacer()
                    // Tip Board: Must-Dos with best time today
                    Button {
                        showTipBoard = true
                    } label: {
                        Image(systemName: "list.star")
                            .font(.body.weight(.medium))
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("Tip Board")
                    // Rest stop: somewhere indoor and seated, no standby line
                    Button {
                        restStopText = restStopSuggestion.map(RestStopSuggestion.text)
                            ?? "No indoor rest spot found right now — check back after the next refresh."
                        showRestStop = true
                    } label: {
                        Image(systemName: "figure.seated.side.air.distribution")
                            .font(.body.weight(.medium))
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("Find a rest stop")
                    // Car locator
                    let parked = ParkingService.shared.spot(for: appState.selectedResort) != nil
                    Button {
                        DeepLinkRouter.shared.open(.parking)
                    } label: {
                        Image(systemName: parked ? "car.fill" : "car")
                            .font(.body.weight(.medium))
                            .foregroundStyle(parked ? Color.blue : Color.primary)
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel(parked ? "Find my car" : "Save parking spot")
                    // Recenter on my location
                    Button {
                        recenterOnMe()
                    } label: {
                        Image(systemName: locationAllowed ? "location.fill" : "location")
                            .font(.body.weight(.medium))
                            .foregroundStyle(locationAllowed ? Color.blue : Color.primary)
                            .padding(8)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("Show my location")
                }
                .padding(.horizontal)

                if viewModel.isLoadingParks {
                    ThinkingOrb(size: 12).padding(.vertical, 4)
                } else if !viewModel.currentParks.isEmpty {
                    HStack(spacing: 8) {
                        // Park: follows the map as you zoom; pick one to fly there
                        Menu {
                            Button {
                                viewModel.filterPark = nil
                                withAnimation { region = viewModel.selectedGroup.defaultRegion }
                            } label: {
                                if viewModel.filterPark == nil { Label("All Parks", systemImage: "checkmark") }
                                else { Text("All Parks") }
                            }
                            ForEach(viewModel.currentParks) { park in
                                Button {
                                    viewModel.filterPark = park
                                    if let coord = park.coordinate {
                                        withAnimation {
                                            region = MKCoordinateRegion(
                                                center: coord,
                                                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015))
                                        }
                                    }
                                } label: {
                                    if viewModel.filterPark?.id == park.id { Label(park.name, systemImage: "checkmark") }
                                    else { Text(park.name) }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(viewModel.filterPark?.name ?? "All Parks")
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                        }
                        .accessibilityLabel("Park: \(viewModel.filterPark?.name ?? "All Parks")")
                        .accessibilityHint("Choose a park. It also changes as you zoom the map.")

                        // Must-Do only
                        Button {
                            screen.mustDoOnly.toggle()
                        } label: {
                            Image(systemName: screen.mustDoOnly ? "star.fill" : "star")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(screen.mustDoOnly ? Color.yellow : Color.primary)
                                .padding(9)
                                .background(.regularMaterial, in: Circle())
                                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                        }
                        .accessibilityLabel(screen.mustDoOnly ? "Showing Must-Dos only" : "Show Must-Dos only")
                        .accessibilityAddTraits(screen.mustDoOnly ? .isSelected : [])

                        PocketMapToggle(resort: appState.selectedResort, parks: viewModel.currentParks)

                        Spacer()
                    }
                    .padding(.horizontal)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                }
            }
            .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            RideListPanel(screen: screen, location: locationService)
        }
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
                region = appState.selectedResort.defaultRegion
            } else {
                autoSelectParkFromRegion()
            }
            // Just refreshed? Then coming back to this tab needn't load everything again
            if resortChanged || viewModel.allRides.isEmpty || viewModel.lastRefreshed.map({ Date.now.timeIntervalSince($0) > 30 }) ?? true {
                await viewModel.loadAllParks()
            }
            viewModel.startAutoRefresh()
            locationService.requestAndStart()
            syncRopeDropActivity()
        }
        .onDisappear {
            // Keep refreshing on other tabs while a Lightning Lane or reopen watch is running
            if !LightningLaneWatchService.shared.hasActiveWatches
                && !ReopenWatchService.shared.watches.contains(where: \.isToday) {
                viewModel.stopAutoRefresh()
            }
            locationService.stop()
        }
        .onChange(of: scenePhaseValue) { _, phase in
            if phase == .background { locationService.stop() }
            else if phase == .active { locationService.requestAndStart() }
        }
        .onChange(of: appState.selectedResort) { _, resort in
            viewModel.selectedGroup = resort
            lastAutoZoomedParkId = nil
            withAnimation { region = resort.defaultRegion }
        }
        .onChange(of: viewModel.selectedGroup) { _, group in
            withAnimation { region = group.defaultRegion }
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
        .onChange(of: region.center.latitude) { _, _ in autoSelectParkFromRegion() }
        .onChange(of: region.center.longitude) { _, _ in autoSelectParkFromRegion() }
        .onChange(of: region.span.latitudeDelta) { _, _ in autoSelectParkFromRegion() }
        .onChange(of: DeepLinkRouter.shared.pendingRideId, initial: true) { _, _ in openPendingRide() }
        .onChange(of: DeepLinkRouter.shared.waitTimesReselectCount) { _, _ in
            // Tab tapped again: back to the whole resort (or the selected park)
            if let coord = viewModel.filterPark?.coordinate {
                withAnimation {
                    region = MKCoordinateRegion(center: coord,
                        span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015))
                }
            } else {
                withAnimation { region = viewModel.selectedGroup.defaultRegion }
            }
        }
        .onChange(of: viewModel.lastRefreshed) { _, _ in
            openPendingRide()
            noteMustDoDowntime()
            NotificationService.shared.checkAlerts(
                rides: viewModel.allRides, context: modelContext, resort: viewModel.selectedGroup,
                parkNames: Dictionary(viewModel.currentParks.map { ($0.id, $0.name) },
                                      uniquingKeysWith: { first, _ in first }))
            WaitTimeRecorder.shared.record(rides: viewModel.allRides, context: modelContext)
            let liveRides = viewModel.allRides
            let mustDos = appState.wishList
            Task { await GoodTimeService.shared.update(rides: liveRides, mustDo: mustDos) }
            // Must-Do down / back-up alerts (server pushes when Instant Alerts is on)
            MustDoDownService.shared.update(rides: viewModel.allRides, mustDo: appState.wishList,
                                            resort: viewModel.selectedGroup, context: modelContext,
                                            parkName: { id in viewModel.currentParks.first { $0.id == id }?.name ?? "" })
            // Community wait history (server) — once per park per day
            let historyParks = viewModel.currentParks.map(\.id)
            let historyZone = viewModel.selectedGroup.timeZone
            Task { await CommunityHistoryService.shared.refreshIfNeeded(parkIds: historyParks, timeZone: historyZone) }
            // Rain plan: hourly rain chance (≤ every 30 min) + the once-a-day heads-up
            let rainResort = viewModel.selectedGroup
            Task { await RainForecastService.shared.refreshIfNeeded(resort: rainResort) }
            // Parky: ride reliability + lightning / storm conditions (client-cached)
            let parkyParks = viewModel.currentParks.map(\.id)
            Task {
                await ParkyStore.shared.refresh(parkIds: parkyParks)
                await ParkyStore.shared.loadPredictions(parkIds: parkyParks, day: .now)
            }
            // Epic Universe watch list (≤ every 15 min, only while dates are watched)
            Task { await EpicAvailabilityService.shared.checkIfDue() }
            // Morning briefing: one consolidated weather/crowd/top-pick notification per trip morning
            Task { await CrowdHistoryService.shared.refreshIfNeeded(resort: rainResort) }
            let currentHour = Calendar.current.component(.hour, from: .now)
            let morningMustDo = viewModel.allRides
                .filter { appState.wishList.contains($0.id) && $0.isOperating }
                .compactMap { ride -> (name: String, wait: Int)? in ride.waitMinutes.map { (name: ride.name, wait: $0) } }
                .min { $0.wait < $1.wait }
            MorningBriefingService.shared.checkAndFire(
                resort: rainResort,
                isWet: RainForecastService.shared.wetHours(for: rainResort).contains(currentHour),
                isHot: HeatForecastService.shared.hotHours(for: rainResort).contains(currentHour),
                crowdLevel: CrowdHistoryService.shared.days(for: rainResort).map { CrowdHistory.level(for: .now, resort: rainResort, data: $0) },
                mustDoPick: morningMustDo,
                trip: TripService.shared.trip)
            // Today's plan re-plans from here and now
            ItineraryService.shared.replan(viewModel: viewModel, resort: viewModel.selectedGroup,
                                           location: locationService.userCoordinate, context: modelContext)
            syncRopeDropActivity()
            // Schedules may have just loaded — (re)arm the "parks close soon" car reminder
            ParkingReminder.refresh(resort: viewModel.selectedGroup,
                                    schedule: viewModel.todaySchedule(forResort: viewModel.selectedGroup))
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

    // MARK: - Rope Drop Live Activity

    /// Starts a park-opening (rope drop) countdown Live Activity for the
    /// currently selected park when its operating opening time is still in the
    /// future. Called from `.task` and every 60s refresh; a per-(park, day)
    /// key guards against restarting the activity on every refresh cycle.
    /// Once the opening passes, the activity is left to go stale naturally.
    private func syncRopeDropActivity() {
        guard let park = viewModel.filterPark ?? viewModel.currentParks.first else { return }
        let schedule = viewModel.todaySchedule(for: park)
        guard let operatingDay = schedule.first(where: { $0.type == "OPERATING" || $0.type == nil }),
              let opening = operatingDay.openingDate,
              opening > .now
        else { return }
        let key = "\(park.id)-\(opening.timeIntervalSince1970)"
        guard key != lastRopeDropKey else { return }
        lastRopeDropKey = key
        LiveActivityManager.startRopeDrop(parkName: park.name, openingTime: opening,
                                          resortRaw: viewModel.selectedGroup.rawValue)
    }

    // MARK: - Zoom-Based Auto-Select

    /// When the user pans/zooms so the map center is over a park and the zoom
    /// is close enough, automatically select that park's chip.
    /// The list (and hours bar) follow the map: zoomed out → all parks, zoomed into a park → that park.
    private func autoSelectParkFromRegion() {
        let parks = viewModel.currentParks.compactMap { park -> (id: String, coordinate: CLLocationCoordinate2D)? in
            park.coordinate.map { (id: park.id, coordinate: $0) }
        }
        switch MapFocus.decide(span: region.span.latitudeDelta, center: region.center, parks: parks) {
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
            recenterRequest += 1
        }
    }

    /// The map has no fix yet — use the location service's (coarser) one if there is one.
    private func recenterFromLocationService() {
        guard let me = locationService.userCoordinate else { return }
        withAnimation {
            region = MKCoordinateRegion(center: me,
                                        span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))
        }
    }

    private func autoZoomIfInsidePark() {
        guard let nearest = locationService.nearestPark(from: viewModel.currentParks) else { return }
        guard nearest.id != lastAutoZoomedParkId else { return }
        lastAutoZoomedParkId = nearest.id
        viewModel.filterPark = nearest
        if let coord = nearest.coordinate {
            withAnimation {
                region = MKCoordinateRegion(center: coord,
                    span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))
            }
        }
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

    /// The ride card's long-press menu (`RideRow`), as UIKit for a map pin.
    private func pinMenu(for ride: DisplayRide) -> UIMenu {
        let isMustDo = appState.wishList.contains(ride.id)
        return UIMenu(title: ride.name, children: [
            UIAction(title: isMustDo ? "Remove from Must-Do" : "Add to Must-Do",
                     image: UIImage(systemName: isMustDo ? "star.slash" : "star")) { _ in
                appState.toggleWish(ride.id)
            },
            UIAction(title: "Add to My Day", image: UIImage(systemName: "calendar.badge.plus")) { _ in
                screen.rideAction = .addToPlan(ride)
            },
            UIAction(title: "Set Wait Alert", image: UIImage(systemName: "bell.badge")) { _ in
                screen.rideAction = .alert(ride)
            },
            UIAction(title: "Details & Rode It", image: UIImage(systemName: "info.circle")) { _ in
                screen.selectedRide = ride
            },
        ])
    }
}
