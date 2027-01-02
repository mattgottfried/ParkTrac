import MapKit
import SwiftUI

final class RidePointAnnotation: MKPointAnnotation {
    /// Kept current on every refresh, so tapping a pin opens the ride as it is now
    var pin: MapPin
    init(pin: MapPin) {
        self.pin = pin
        super.init()
        coordinate = pin.coordinate
        title = pin.name
    }
}

/// Where you parked (ParkingService). Tapping it opens the parking sheet.
final class ParkingPointAnnotation: MKPointAnnotation {}

/// Straight lines between planned stops: the first is where to go now. They show the order, not
/// the path you'd walk, which Apple Maps doesn't have inside the parks.
private final class PlanLeg: MKPolyline {
    var isNext = false
}

/// Tells us when it has a size, since a place can't be framed before then
final class SizedMapView: MKMapView {
    var onResize: (() -> Void)?
    private var lastSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize { lastSize = bounds.size; onResize?() }
    }
}

struct StyledMapUIView: UIViewRepresentable {
    /// Where to go, when asked to
    var camera: MapCamera?
    var pins: [MapPin]
    /// From where you are (if known) through the planned stops
    var route: [CLLocationCoordinate2D] = []
    /// The first leg starts where you are
    var routeStartsAtYou = false
    var isSatellite: Bool
    /// What the controls and the list cover
    var top: CGFloat
    var bottom: CGFloat
    var onSelectRide: (String) -> Void
    var makeMenu: (String) -> UIMenu? = { _ in nil }
    /// Today's car spot at this resort, shown as a car pin
    var parkingSpot: ParkingSpot? = nil
    var onSelectParking: () -> Void = {}
    /// Pass discounts, when that filter is on
    var discounts: [PocketPin] = []
    /// Bumped by the "my location" button: center on the blue dot (MapKit's precise fix)
    var recenterRequest: Int = 0
    /// Called when the map has no fix yet, so the caller can fall back to its own location
    var onRecenterWithoutFix: () -> Void = {}
    /// The part you can see, after you move the map yourself
    var onMove: (MKCoordinateRegion) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let map = SizedMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.register(RideAnnotationView.self, forAnnotationViewWithReuseIdentifier: RideAnnotationView.reuseID)
        map.preferredConfiguration = Self.configuration(satellite: isSatellite)
        let coordinator = context.coordinator
        coordinator.isSatellite = isSatellite
        coordinator.lastRecenterRequest = recenterRequest
        map.onResize = { [weak map, weak coordinator] in
            guard let map, let coordinator else { return }
            coordinator.frame(map, animated: false)
            coordinator.resize(map)
        }
        return map
    }

    /// Apple Maps base layer (no API key). Muted standard keeps the wait pins prominent; Apple's
    /// own attraction labels are filtered out so they don't clash with them.
    static func configuration(satellite: Bool) -> MKMapConfiguration {
        let poiFilter = MKPointOfInterestFilter(including: [.restroom])
        if satellite {
            let config = MKHybridMapConfiguration(elevationStyle: .flat)
            config.pointOfInterestFilter = poiFilter
            return config
        }
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = poiFilter
        return config
    }

    func updateUIView(_ map: SizedMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if isSatellite != coordinator.isSatellite {
            coordinator.isSatellite = isSatellite
            map.preferredConfiguration = Self.configuration(satellite: isSatellite)
        }
        if let camera, camera != coordinator.camera {
            coordinator.camera = camera
            coordinator.needsFraming = true
            coordinator.frame(map, animated: coordinator.hasFramed)
        }
        if recenterRequest != coordinator.lastRecenterRequest {
            coordinator.lastRecenterRequest = recenterRequest
            if let fix = map.userLocation.location, CLLocationCoordinate2DIsValid(fix.coordinate) {
                coordinator.show(MapCamera.rect(around: [fix.coordinate], minimumMeters: 400), on: map, animated: true)
            } else {
                DispatchQueue.main.async { onRecenterWithoutFix() }
            }
        }
        coordinator.sync(pins, on: map)
        coordinator.syncRoute(route, startsAtYou: routeStartsAtYou, on: map)
        syncCar(on: map)
        PocketMapPins.sync(map, map.annotations, to: discounts)
    }

    /// Replaces the car pin when the spot moves or is cleared
    private func syncCar(on map: MKMapView) {
        let old = map.annotations.compactMap { $0 as? ParkingPointAnnotation }
        let place = parkingSpot?.coordinate
        let isSame = (old.isEmpty && place == nil) || (old.count == 1 && place.map {
            old[0].coordinate.latitude == $0.latitude && old[0].coordinate.longitude == $0.longitude && old[0].title == parkingSpot?.title
        } == true)
        guard !isSame else { return }
        map.removeAnnotations(old)
        if let place, let spot = parkingSpot {
            let car = ParkingPointAnnotation()
            car.coordinate = place
            car.title = spot.title
            map.addAnnotation(car)
        }
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: StyledMapUIView
        var isSatellite = false
        var lastRecenterRequest = 0
        var camera: MapCamera?
        var needsFraming = false
        var hasFramed = false
        private var isMovedByHand = false
        private var sizes: [String: MapPinSize] = [:]
        private var pins: [MapPin] = []
        /// Map points per screen point when the sizes were worked out
        private var sizedAt = 0.0
        private var routeKey: [Double] = []

        init(_ parent: StyledMapUIView) { self.parent = parent }

        // MARK: Framing

        func frame(_ map: MKMapView, animated: Bool) {
            guard needsFraming, map.bounds.height > 0, let camera else { return }
            needsFraming = false
            hasFramed = true
            show(camera.rect, on: map, animated: animated)
        }

        func show(_ rect: MKMapRect?, on map: MKMapView, animated: Bool) {
            guard let rect, map.bounds.height > 0 else { return }
            let whole = MapCamera.whole(fitting: rect, in: map.bounds.size, top: parent.top, bottom: parent.bottom, side: 36)
            map.setVisibleMapRect(whole, animated: animated && !UIAccessibility.isReduceMotionEnabled)
        }

        // MARK: Ride pins

        func sync(_ new: [MapPin], on map: MKMapView) {
            guard new != pins else { return }
            pins = new
            workOutSizes(on: map)
            let current = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let existing = map.annotations.compactMap { $0 as? RidePointAnnotation }
            let gone = existing.filter { current[$0.pin.id] == nil }
            if !gone.isEmpty { map.removeAnnotations(gone) }
            let known = Set(existing.map(\.pin.id))
            let added = current.values.filter { !known.contains($0.id) }
            if !added.isEmpty { map.addAnnotations(added.map(RidePointAnnotation.init)) }
            for annotation in existing {
                guard let pin = current[annotation.pin.id] else { continue }
                annotation.pin = pin
                draw(annotation, on: map)
            }
        }

        /// Only when zooming has settled: sliding the map doesn't change what overlaps
        func resize(_ map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let scale = map.visibleMapRect.width / map.bounds.width
            guard abs(scale - sizedAt) > sizedAt * 0.04 else { return }
            let before = sizes
            workOutSizes(on: map)
            guard sizes != before else { return }
            for case let annotation as RidePointAnnotation in map.annotations { draw(annotation, on: map) }
        }

        private func workOutSizes(on map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let scale = map.visibleMapRect.width / map.bounds.width
            guard scale > 0, scale.isFinite else { return }
            sizedAt = scale
            sizes = MapPinLayout.sizes(pins.map { pin in
                let place = MKMapPoint(pin.coordinate)
                return MapPinLayout.Item(id: pin.id, point: CGPoint(x: place.x / scale, y: place.y / scale),
                                         wantsFull: pin.badge != .none && !pin.isDimmed, isNext: pin.badge == .next, rank: pin.rank,
                                         chipWidth: RideAnnotationView.chipWidth(pin.text))
            })
        }

        private func draw(_ annotation: RidePointAnnotation, on map: MKMapView) {
            (map.view(for: annotation) as? RideAnnotationView)?.configure(annotation.pin, size: sizes[annotation.pin.id] ?? .dot)
        }

        // MARK: Plan line

        func syncRoute(_ route: [CLLocationCoordinate2D], startsAtYou: Bool, on map: MKMapView) {
            // About 10 m, so the line doesn't flicker as you stand still
            var key: [Double] = [startsAtYou ? 1 : 0]
            for place in route { key += [(place.latitude * 10_000).rounded(), (place.longitude * 10_000).rounded()] }
            guard key != routeKey else { return }
            routeKey = key
            map.removeOverlays(map.overlays)
            for (index, leg) in zip(route, route.dropFirst()).enumerated() {
                let places = [leg.0, leg.1]
                // Another park is a drive, not a walk
                guard MKMapPoint(leg.0).distance(to: MKMapPoint(leg.1)) <= WalkEstimate.maxStraightLineMeters else { continue }
                let line = PlanLeg(coordinates: places, count: 2)
                line.isNext = startsAtYou && index == 0
                map.addOverlay(line, level: .aboveRoads)
            }
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let leg = overlay as? PlanLeg else { return MKOverlayRenderer(overlay: overlay) }
            let line = MKPolylineRenderer(polyline: leg)
            line.strokeColor = UIColor(leg.isNext ? Theme.gold : Color(light: Theme.navy, dark: .white)).withAlphaComponent(leg.isNext ? 1 : 0.6)
            line.lineWidth = leg.isNext ? 5 : 3
            line.lineCap = .round
            if !leg.isNext { line.lineDashPattern = [1, 7] }
            return line
        }

        // MARK: Views and taps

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
            guard let ride = annotation as? RidePointAnnotation else { return PocketMapPins.view(for: annotation, on: map) }
            let view = map.dequeueReusableAnnotationView(withIdentifier: RideAnnotationView.reuseID, for: annotation) as! RideAnnotationView
            view.configure(ride.pin, size: sizes[ride.pin.id] ?? .dot)
            view.onTap = { [weak self, weak ride] in
                if let ride { self?.parent.onSelectRide(ride.pin.id) }
            }
            view.menuProvider = { [weak self, weak ride] in ride.flatMap { self?.parent.makeMenu($0.pin.id) } }
            return view
        }

        func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
            if PocketMapPins.open(annotation, on: map) { return }
            guard annotation is ParkingPointAnnotation else { return }
            map.deselectAnnotation(annotation, animated: false)
            parent.onSelectParking()
        }

        func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
            let gestures = map.subviews.first?.gestureRecognizers ?? []
            if gestures.contains(where: { [.began, .changed, .ended].contains($0.state) }) { isMovedByHand = true }
        }

        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            resize(map)
            guard isMovedByHand else { return }
            isMovedByHand = false
            let clear = MKCoordinateRegion(MapCamera.clear(of: map.visibleMapRect, in: map.bounds.size, top: parent.top, bottom: parent.bottom))
            DispatchQueue.main.async { self.parent.onMove(clear) }
        }
    }
}
