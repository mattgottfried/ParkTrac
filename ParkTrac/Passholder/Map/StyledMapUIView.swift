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
    let compass = MapCompassButton()
    /// What the bar at the top covers
    var covered: CGFloat = 0 { didSet { if covered != oldValue { setNeedsLayout() } } }
    private var lastSize = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        compass.center = CGPoint(x: bounds.width - 12 - MapCompassButton.side / 2, y: covered + 10 + MapCompassButton.side / 2)
        if bounds.size != lastSize { lastSize = bounds.size; onResize?() }
    }
}

struct StyledMapUIView: UIViewRepresentable {
    var resort: ParkGroup
    /// Where to go, when asked to
    var camera: MapCamera?
    /// The ride whose page is open
    var closeUp: MapCloseUp? = nil
    var pins: [MapPin]
    /// A ride you picked: the map slides over if it's out of sight
    var revealed: String? = nil
    /// From where you are (if known) through the planned stops
    var route: [CLLocationCoordinate2D] = []
    /// The first leg starts where you are
    var routeStartsAtYou = false
    var isSatellite: Bool
    var isNight = false
    /// Looking at every park at once: their names show instead of their lands'
    var showsWholeResort = false
    /// What floats over the map
    var top: CGFloat
    var bottom: CGFloat
    var onSelectRide: (String) -> Void
    /// The map itself, not a pin
    var onTapMap: () -> Void = {}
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
    /// Whether one of our drawings shows. Their source asks for its name wherever they do.
    var onDrawing: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SizedMapView {
        let map = SizedMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.tintColor = .systemBlue   // the location dot, which would be gold otherwise
        map.showsCompass = false
        map.isRotateEnabled = true
        map.isPitchEnabled = false
        map.register(RideAnnotationView.self, forAnnotationViewWithReuseIdentifier: RideAnnotationView.reuseID)
        map.register(ParkLabelView.self, forAnnotationViewWithReuseIdentifier: ParkLabelView.reuseID)
        map.preferredConfiguration = Self.configuration(satellite: isSatellite)
        let coordinator = context.coordinator
        coordinator.isSatellite = isSatellite
        coordinator.lastRecenterRequest = recenterRequest
        map.onResize = { [weak map, weak coordinator] in
            guard let map, let coordinator else { return }
            coordinator.frame(map, animated: false)
            coordinator.resize(map)
        }
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.mapTapped))
        tap.delegate = coordinator
        tap.cancelsTouchesInView = false
        map.addGestureRecognizer(tap)
        map.addSubview(map.compass)
        map.compass.addAction(UIAction { [weak map] _ in
            guard let map, let camera = map.camera.copy() as? MKMapCamera else { return }
            camera.heading = 0
            map.setCamera(camera, animated: !UIAccessibility.isReduceMotionEnabled)
        }, for: .touchUpInside)
        map.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak coordinator] (map: SizedMapView, _: UITraitCollection) in
            coordinator?.recolor(map)
        }
        Task { @MainActor [weak map, weak coordinator] in
            let arts = await ParkArt.all.value
            await Task.detached(priority: .userInitiated) { _ = LotMap.drawn(at: .disney) }.value
            guard let map, let coordinator else { return }
            coordinator.arts = arts
            coordinator.syncArt(on: map)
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
            coordinator.syncArt(on: map)
        }
        map.covered = top
        let style: UIUserInterfaceStyle = isNight ? .dark : .light
        if map.overrideUserInterfaceStyle != style { map.overrideUserInterfaceStyle = style }
        coordinator.show(resort, isWhole: showsWholeResort, on: map)
        if let camera, camera != coordinator.camera {
            coordinator.camera = camera
            coordinator.needsFraming = true
            coordinator.frame(map, animated: coordinator.hasFramed)
        }
        coordinator.reframeIfCovered(map)
        if recenterRequest != coordinator.lastRecenterRequest {
            coordinator.lastRecenterRequest = recenterRequest
            coordinator.framed = nil
            if let fix = map.userLocation.location, CLLocationCoordinate2DIsValid(fix.coordinate) {
                coordinator.show(MapCamera.rect(around: [fix.coordinate], minimumMeters: 400), on: map, animated: true)
            } else {
                DispatchQueue.main.async { onRecenterWithoutFix() }
            }
        }
        coordinator.syncCloseUp(closeUp, on: map)
        coordinator.sync(pins, on: map)
        coordinator.reveal(revealed, on: map)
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

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: StyledMapUIView
        var isSatellite = false
        var lastRecenterRequest = 0
        var camera: MapCamera?
        var needsFraming = false
        var hasFramed = false
        /// What covered the map when a park was framed, until the map moves
        var framed: (top: CGFloat, bottom: CGFloat)?
        private var isMovedByHand = false
        private var spots: [String: MapPinLayout.Place] = [:]
        private var pins: [MapPin] = []
        /// Map points per screen point when the sizes were worked out
        private var sizedAt = 0.0
        private var routeKey: [Double] = []
        /// Every drawn park, once they're read
        var arts: [ParkArt] = []
        private var resort: ParkGroup?
        private var showsWhole = false
        /// The ones at this resort
        private var near: [ParkArt] = []
        private var showsDrawing: Bool?
        private var closeUp: MapCloseUp?
        /// Where the map was before a ride's page opened
        private var before: MKMapCamera?
        private var revealed: String?
        /// A ride's card was up, so what covers the map is about to shrink
        private var hadCard = false
        /// What covered the map when that ride was brought into sight
        private var revealedOver: CGFloat = 0
        private var nameOffsets: [String: CGPoint] = [:]
        private var heading = 0.0
        private var isZoomLimited = false

        init(_ parent: StyledMapUIView) { self.parent = parent }

        // MARK: Tapping the map

        @objc func mapTapped() { parent.onTapMap() }

        /// Pins and the compass have taps of their own
        func gestureRecognizer(_ tap: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let here = view, !(here is MKMapView) {
                if here is MKAnnotationView || here is UIControl { return false }
                view = here.superview
            }
            return true
        }
        func gestureRecognizer(_ tap: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        /// Tapping twice zooms in
        func gestureRecognizer(_ tap: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }

        // MARK: Framing

        func frame(_ map: MKMapView, animated: Bool) {
            guard needsFraming, map.bounds.height > 0, let camera else { return }
            needsFraming = false
            hasFramed = true
            framed = (parent.top, parent.bottom)
            hadCard = false
            show(camera.rect, on: map, animated: animated)
        }

        /// The cards and buttons take their places after the map does
        func reframeIfCovered(_ map: MKMapView) {
            // A ride's card comes and goes over the map; the park stays where it is
            if parent.revealed != nil { hadCard = true; return }
            // Closed, but what's below hasn't shrunk back yet
            if hadCard, let framed, abs(framed.bottom - parent.bottom) > 30 { return }
            hadCard = false
            guard let framed, max(abs(framed.top - parent.top), abs(framed.bottom - parent.bottom)) > 30 else { return }
            needsFraming = true
            frame(map, animated: false)
        }

        func show(_ rect: MKMapRect?, on map: MKMapView, animated: Bool) {
            guard let rect, map.bounds.height > 0 else { return }
            let whole = MapCamera.whole(fitting: rect, in: map.bounds.size, top: parent.top + 26, bottom: parent.bottom + (showsWhole ? 66 : 18), side: 36)
            map.setVisibleMapRect(whole, animated: animated && !UIAccessibility.isReduceMotionEnabled)
        }

        // MARK: One ride

        /// Flies in to a ride when its page opens, and back when it closes
        func syncCloseUp(_ new: MapCloseUp?, on map: MKMapView) {
            guard new != closeUp, map.bounds.height > 0 else { return }
            let isOpening = closeUp == nil
            closeUp = new
            let animated = !UIAccessibility.isReduceMotionEnabled
            guard let new else {
                if let before { map.setCamera(before, animated: animated) }
                before = nil
                return
            }
            if isOpening { before = map.camera.copy() as? MKMapCamera }
            framed = nil
            let scale = Self.scale(of: map)
            guard scale > 0, scale.isFinite, let camera = map.camera.copy() as? MKMapCamera else { return }
            // 1.3 m for each screen point
            let target = 1.3 * MKMapPointsPerMeterAtLatitude(new.latitude)
            let ride = MKMapPoint(CLLocationCoordinate2D(latitude: new.latitude, longitude: new.longitude))
            // The pin stands on the ride, so the ride goes a little under the middle of the strip
            let strip = map.bounds.height - new.bottom - map.safeAreaInsets.bottom
            let down = (map.bounds.midY - strip * 0.62) * target, heading = camera.heading * .pi / 180
            camera.centerCoordinate = MKMapPoint(x: ride.x - down * sin(heading), y: ride.y + down * cos(heading)).coordinate
            camera.centerCoordinateDistance *= target / scale
            map.setCamera(camera, animated: animated)
        }

        /// Slides the map so the ride you tapped isn't under its card
        func reveal(_ id: String?, on map: MKMapView) {
            // Again once its card has come up
            guard id != revealed || parent.bottom > revealedOver + 20 else { return }
            revealed = id
            revealedOver = parent.bottom
            guard closeUp == nil, let id, let pin = pins.first(where: { $0.id == id }), map.bounds.height > parent.top + parent.bottom + 120 else { return }
            let at = map.convert(pin.coordinate, toPointTo: map)
            let clear = CGRect(x: 30, y: parent.top + 24, width: map.bounds.width - 60, height: map.bounds.height - parent.top - parent.bottom - 48)
            guard !clear.contains(at) else { return }
            framed = nil
            let middle = CGPoint(x: map.bounds.midX + at.x - clear.midX, y: map.bounds.midY + at.y - clear.midY)
            map.setCenter(map.convert(middle, toCoordinateFrom: map), animated: !UIAccessibility.isReduceMotionEnabled)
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
            // The names move out of the way of the new pins
            if let map = map as? SizedMapView { placeLabels(on: map, hasSettled: true) }
        }

        /// Only when zooming has settled: sliding the map doesn't change what overlaps
        func resize(_ map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let scale = Self.scale(of: map)
            // Turning the map changes which pins are side by side, too
            let turned = abs((map.camera.heading - heading + 540).truncatingRemainder(dividingBy: 360) - 180)
            guard abs(scale - sizedAt) > sizedAt * 0.04 || turned > 8 else { return }
            let before = spots
            workOutSizes(on: map)
            guard spots != before else { return }
            for case let annotation as RidePointAnnotation in map.annotations { draw(annotation, on: map) }
        }

        /// What you can see, as if the map weren't turned
        static func upright(_ map: MKMapView) -> MKMapRect {
            guard map.camera.heading != 0 else { return map.visibleMapRect }
            let scale = scale(of: map), middle = MKMapPoint(map.centerCoordinate)
            let size = MKMapSize(width: map.bounds.width * scale, height: map.bounds.height * scale)
            return MKMapRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width, height: size.height)
        }

        /// Map points per screen point. `visibleMapRect` can't say: it grows when the map is turned.
        static func scale(of map: MKMapView) -> Double {
            let y = map.bounds.midY, x = map.bounds.midX
            let a = MKMapPoint(map.convert(CGPoint(x: x - 50, y: y), toCoordinateFrom: map))
            let b = MKMapPoint(map.convert(CGPoint(x: x + 50, y: y), toCoordinateFrom: map))
            return hypot(b.x - a.x, b.y - a.y) / 100
        }

        private func workOutSizes(on map: MKMapView) {
            guard map.bounds.width > 0 else { return }
            let scale = Self.scale(of: map)
            guard scale > 0, scale.isFinite else { return }
            sizedAt = scale
            heading = map.camera.heading
            let turn = CGAffineTransform(rotationAngle: -heading * .pi / 180)
            func onScreen(_ place: MKMapPoint) -> CGPoint { CGPoint(x: place.x / scale, y: place.y / scale).applying(turn) }
            spots = MapPinLayout.places(pins.map { pin in
                MapPinLayout.Item(id: pin.id, point: onScreen(MKMapPoint(pin.coordinate)), isSelected: pin.isSelected,
                                  wantsChip: !pin.text.isEmpty && !pin.isDimmed, rank: pin.rank, chipWidth: RideAnnotationView.chipWidth(pin.label))
            }, landmarks: isSatellite ? [] : near.filter { $0.isBackdrop == showsWhole }.flatMap { art in
                let size = art.unit.width / scale
                return art.landmarks.compactMap { spot -> CGRect? in
                    guard ParkLandmarks.show(at: size, isBackdrop: art.isBackdrop), let box = Self.box(of: spot, size: size, isBackdrop: art.isBackdrop, at: onScreen(art.mapPoint(spot.x, spot.y))) else { return nil }
                    return box
                }
            })
        }

        private func draw(_ annotation: RidePointAnnotation, on map: MKMapView) {
            (map.view(for: annotation) as? RideAnnotationView)?.configure(annotation.pin, spots[annotation.pin.id] ?? .init(size: .dot))
        }

        // MARK: Plan line

        func syncRoute(_ route: [CLLocationCoordinate2D], startsAtYou: Bool, on map: MKMapView) {
            // About 10 m, so the line doesn't flicker as you stand still
            var key: [Double] = [startsAtYou ? 1 : 0]
            for place in route { key += [(place.latitude * 10_000).rounded(), (place.longitude * 10_000).rounded()] }
            guard key != routeKey else { return }
            routeKey = key
            map.removeOverlays(map.overlays.filter { $0 is PlanLeg })
            for (index, leg) in zip(route, route.dropFirst()).enumerated() {
                let places = [leg.0, leg.1]
                // Another park is a drive, not a walk
                guard MKMapPoint(leg.0).distance(to: MKMapPoint(leg.1)) <= WalkEstimate.maxStraightLineMeters else { continue }
                let line = PlanLeg(coordinates: places, count: 2)
                line.isNext = startsAtYou && index == 0
                map.addOverlay(line, level: .aboveLabels)
            }
        }

        // MARK: Drawn parks

        func show(_ new: ParkGroup, isWhole: Bool, on map: SizedMapView) {
            let turned = isWhole != showsWhole
            showsWhole = isWhole
            if new != resort {
                resort = new
                syncArt(on: map)
            } else if turned {
                workOutSizes(on: map)
                for case let annotation as RidePointAnnotation in map.annotations { draw(annotation, on: map) }
                placeLabels(on: map, hasSettled: true)
            }
        }

        /// Our drawing of a park covers Apple's map there, except on satellite. Only this resort's:
        /// the resorts are never mixed.
        func syncArt(on map: SizedMapView) {
            let wanted = isSatellite ? [] : arts.filter { $0.resort == resort }
            guard wanted.map(\.key) != near.map(\.key) else { return }
            near = wanted
            map.removeOverlays(map.overlays.filter { $0 is ParkArtOverlay || $0 is LotOverlay })
            map.removeAnnotations(map.annotations.filter { $0 is ParkLabelAnnotation })
            // What's around the parks goes underneath them
            for art in wanted.sorted(by: { !$0.isBackdrop && $1.isBackdrop }) {
                map.insertOverlay(ParkArtOverlay(art), at: 0, level: .aboveLabels)
                map.addAnnotations(ParkLabelAnnotation.all(in: art))
            }
            // The parking lots on top of both, under the plan's line
            for lot in wanted.first.map({ LotMap.drawn(at: $0.resort) }) ?? [] {
                map.insertOverlay(LotOverlay(lot), at: wanted.count, level: .aboveLabels)
                map.addAnnotations(lot.sections.map { ParkLabelAnnotation($0, in: lot) })
            }
            workOutSizes(on: map)
            for case let annotation as RidePointAnnotation in map.annotations { draw(annotation, on: map) }
            placeLabels(on: map, hasSettled: true)
        }

        private static func side(of spot: ParkArt.Spot, size: Double, isBackdrop: Bool) -> CGFloat {
            80 * spot.size * ParkLandmarks.scale(at: size, isBackdrop: isBackdrop)
        }

        /// The part of a landmark that shouldn't be covered
        private static func box(of spot: ParkArt.Spot, size: Double, isBackdrop: Bool, at: CGPoint) -> CGRect? {
            let side = side(of: spot, size: size, isBackdrop: isBackdrop)
            return CGRect(x: at.x - side * 0.16, y: at.y - side * 0.38, width: side * 0.32, height: side * 0.4)
        }

        /// Closer than about 150 m across, a drawing has nothing more to show
        private func limitZoom(_ isLimited: Bool, on map: MKMapView) {
            guard isLimited != isZoomLimited else { return }
            isZoomLimited = isLimited
            map.cameraZoomRange = isLimited ? MKMapView.CameraZoomRange(minCenterCoordinateDistance: 500) : MKMapView.CameraZoomRange()
        }

        func recolor(_ map: SizedMapView) {
            let isNight = map.traitCollection.userInterfaceStyle == .dark
            for overlay in map.overlays {
                let renderer = map.renderer(for: overlay)
                (renderer as? ParkArtRenderer)?.isNight = isNight
                (renderer as? LotRenderer)?.isNight = isNight
            }
        }

        /// Names, landmarks and restrooms, each time the map moves
        private func placeLabels(on map: SizedMapView, hasSettled: Bool) {
            let near = near.filter { $0.mapRect.intersects(map.visibleMapRect) }
            if showsDrawing != !near.isEmpty {
                showsDrawing = !near.isEmpty
                DispatchQueue.main.async { self.parent.onDrawing(!near.isEmpty) }
            }
            limitZoom(near.contains { $0.mapRect.contains(MKMapPoint(map.centerCoordinate)) }, on: map)
            guard !near.isEmpty, map.bounds.width > 0 else { return }
            let scale = Self.scale(of: map)
            guard scale > 0, scale.isFinite else { return }
            let parks = Dictionary(near.map { ($0.key, $0.unit.width / scale) }, uniquingKeysWith: { first, _ in first })
            var obstacles: [ParkNameLayout.Obstacle] = []
            var names: [(ParkLabelView, ParkNameLayout.Name)] = [], sections: [(ParkLabelView, ParkNameLayout.Name)] = []
            let perMeter = MKMapPointsPerMeterAtLatitude(map.centerCoordinate.latitude) / scale, heading = map.camera.heading
            // A name half under the buttons can't be read: it moves out or hides
            let width = map.bounds.width, height = map.bounds.height
            obstacles.append(.init(rect: CGRect(x: 0, y: height - parent.bottom, width: width, height: parent.bottom), weight: 1.6))
            obstacles.append(.init(rect: CGRect(x: 0, y: 0, width: width, height: max(parent.top - 24, 0)), weight: 1.6))
            // The map's credit, on the right
            obstacles.append(.init(rect: CGRect(x: width * 0.55, y: 0, width: width * 0.45, height: parent.top + 4), weight: 1.6))
            if let me = map.userLocation.location {
                let at = map.convert(me.coordinate, toPointTo: map)
                obstacles.append(.init(rect: CGRect(x: at.x - 13, y: at.y - 13, width: 26, height: 26), weight: 1.6))
            }
            for annotation in map.annotations {
                if let ride = annotation as? RidePointAnnotation {
                    let at = map.convert(ride.coordinate, toPointTo: map)
                    guard map.bounds.insetBy(dx: -60, dy: -60).contains(at) else { continue }
                    let spot = spots[ride.pin.id] ?? .init(size: .dot), rect: CGRect
                    switch spot.size {
                    case .chip:
                        let width = RideAnnotationView.chipWidth(ride.pin.label)
                        rect = CGRect(x: at.x + spot.offset.x - width / 2, y: at.y + spot.offset.y - 14, width: width, height: 28)
                    case .dot:
                        rect = CGRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16)
                    }
                    obstacles.append(.init(rect: rect, weight: 1))
                } else if annotation is ParkingPointAnnotation {
                    // Your car, with its section and row written under it
                    let at = map.convert(annotation.coordinate, toPointTo: map)
                    obstacles.append(.init(rect: CGRect(x: at.x - 46, y: at.y - 50, width: 92, height: 72), weight: 1.4))
                } else if let label = annotation as? ParkLabelAnnotation, let section = label.section, let view = map.view(for: label) as? ParkLabelView {
                    guard perMeter > LotNames.namesFrom else { view.alpha = 0; continue }
                    view.show(rows: perMeter > LotNames.rowsFrom)
                    sections.append((view, .init(id: label.id, center: map.convert(label.coordinate, toPointTo: map), size: view.nameSize) {
                        LotNames.isOnItsSection(section, movedBy: $0, perMeter: perMeter, heading: heading)
                    }))
                } else if let label = annotation as? ParkLabelAnnotation, let view = map.view(for: label) as? ParkLabelView {
                    // Screen points in one drawing unit; 1.17 is the whole park on the screen
                    guard let size = parks[label.park], label.isBackdrop == showsWhole else { view.alpha = 0; continue }
                    switch label.kind {
                    case .landmark:
                        let isShown = ParkLandmarks.show(at: size, isBackdrop: label.isBackdrop)
                        view.show(landmark: isShown)
                        view.resize(side: Self.side(of: label.spot, size: size, isBackdrop: label.isBackdrop), hasSettled: hasSettled)
                        if isShown, let box = Self.box(of: label.spot, size: size, isBackdrop: label.isBackdrop, at: map.convert(label.coordinate, toPointTo: map)) {
                            obstacles.append(.init(rect: box, weight: 0.8))
                        }
                    case .restroom:
                        view.alpha = size > 2.4 ? 1 : 0
                    case .name:
                        guard size > 0.6 || label.isBackdrop else { view.alpha = 0; continue }
                        names.append((view, .init(id: label.id, center: map.convert(label.coordinate, toPointTo: map), size: view.nameSize)))
                    }
                }
            }
            // The parks' names first: parking makes room for them
            names += sections
            let places = ParkNameLayout.places(names.map(\.1), around: obstacles, width: map.bounds.width, previous: nameOffsets)
            for (view, name) in names {
                guard let place = places[name.id] else { continue }
                nameOffsets[name.id] = CGPoint(x: place.offset.x, y: place.offset.y)
                view.placeName(place, animated: true)
            }
        }

        func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let art = overlay as? ParkArtOverlay { return ParkArtRenderer(art, isNight: map.traitCollection.userInterfaceStyle == .dark) }
            if let lot = overlay as? LotOverlay { return LotRenderer(lot, isNight: map.traitCollection.userInterfaceStyle == .dark) }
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
            if annotation is ParkLabelAnnotation { return map.dequeueReusableAnnotationView(withIdentifier: ParkLabelView.reuseID, for: annotation) }
            guard let ride = annotation as? RidePointAnnotation else { return PocketMapPins.view(for: annotation, on: map) }
            let view = map.dequeueReusableAnnotationView(withIdentifier: RideAnnotationView.reuseID, for: annotation) as! RideAnnotationView
            view.configure(ride.pin, spots[ride.pin.id] ?? .init(size: .dot))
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

        func mapViewDidChangeVisibleRegion(_ map: MKMapView) {
            guard let map = map as? SizedMapView else { return }
            map.compass.point(north: map.camera.heading)
            placeLabels(on: map, hasSettled: false)
        }

        func mapView(_ map: MKMapView, didAdd views: [MKAnnotationView]) {
            // Saving where you parked adds your car without moving the map: the names still make room
            guard let map = map as? SizedMapView, views.contains(where: { $0 is ParkLabelView || $0.annotation is ParkingPointAnnotation }) else { return }
            placeLabels(on: map, hasSettled: true)
        }

        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            resize(map)
            if let map = map as? SizedMapView { placeLabels(on: map, hasSettled: true) }
            guard isMovedByHand else { return }
            isMovedByHand = false
            framed = nil
            let clear = MKCoordinateRegion(MapCamera.clear(of: Self.upright(map), in: map.bounds.size, top: parent.top, bottom: parent.bottom))
            DispatchQueue.main.async { self.parent.onMove(clear) }
        }
    }
}
