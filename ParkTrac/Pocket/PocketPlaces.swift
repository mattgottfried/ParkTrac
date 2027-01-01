import MapKit
import SwiftUI

// Discounts Near Me. The app knows which restaurants and shops take the pass discount but not where
// they are, and Apple Maps knows where things are but not the discount. A pin needs both. Positions
// live in memory only, and a place the map can't name stays in the list without a pin.

struct PocketPin: Identifiable, Equatable {
    let place: PocketPlace
    let resort: ParkGroup
    let latitude: Double
    let longitude: Double

    var id: String { "\(place.id)|\(latitude)|\(longitude)" }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    func meters(from here: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: here.latitude, longitude: here.longitude).distance(from: CLLocation(latitude: latitude, longitude: longitude))
    }

    /// Adds newly found pins, leaving out the same place found twice by overlapping searches
    static func merge(_ old: [PocketPin], _ new: [PocketPin]) -> [PocketPin] {
        new.reduce(into: old) { pins, pin in
            let isKnown = pins.contains { PocketMatcher.key($0.place.name) == PocketMatcher.key(pin.place.name) && $0.meters(from: pin.coordinate) < 60 }
            if !isKnown { pins.append(pin) }
        }
    }
}

@MainActor
@Observable
final class PocketPlaces {
    static let shared = PocketPlaces()

    enum Status: Equatable { case idle, loading, failed }

    private(set) var pins: [ParkGroup: [PocketPin]] = [:]
    private(set) var status = Status.idle
    /// The filter on the Wait Times map
    var showsOnMap: Bool { didSet { UserDefaults.standard.set(showsOnMap, forKey: Self.mapKey) } }

    @ObservationIgnored private var loadedParks: Set<String> = []
    private static let mapKey = "pocketMapDiscounts"
    private static let kinds: [MKPointOfInterestCategory] = [.restaurant, .cafe, .bakery, .brewery, .winery, .nightlife, .foodMarket, .store]

    private init() { showsOnMap = UserDefaults.standard.bool(forKey: Self.mapKey) }

    /// Pins for the Wait Times map: nothing unless the filter's on, and only expected discounts
    func mapPins(_ resort: ParkGroup) -> [PocketPin] {
        showsOnMap ? (pins[resort] ?? []).filter(\.place.eligible) : []
    }

    /// Looks around each park once per launch, and around you when you're at the resort. Parks that
    /// fail are tried again next time.
    func load(_ resort: ParkGroup, parks: [ParkEntity], near here: CLLocationCoordinate2D? = nil, again: Bool = false) async {
        guard status != .loading else { return }
        if again { loadedParks.subtract(parks.map(\.id)) }
        var searches = parks.compactMap { park -> (center: CLLocationCoordinate2D, radius: Double, park: ParkEntity?)? in
            guard !loadedParks.contains(park.id), let center = park.coordinate, CLLocationCoordinate2DIsValid(center) else { return nil }
            return (center, 750, park)
        }
        if let here, parks.contains(where: { park in park.coordinate.map { Self.meters($0, here) < 8000 } ?? false }) {
            searches.append((here, 350, nil))
        }
        guard !searches.isEmpty else { return }
        status = .loading
        var failed = false
        for search in searches {
            guard !Task.isCancelled else { break }
            do {
                try await look(resort, center: search.center, radius: search.radius, park: search.park)
                if let park = search.park { loadedParks.insert(park.id) }
            } catch {
                failed = true
            }
        }
        status = failed && (pins[resort] ?? []).isEmpty ? .failed : .idle
    }

    /// The area on screen, for places outside the parks (Disney Springs, CityWalk)
    func search(_ resort: ParkGroup, in region: MKCoordinateRegion) async {
        guard status != .loading else { return }
        status = .loading
        let edge = CLLocationCoordinate2D(latitude: region.center.latitude + region.span.latitudeDelta / 2, longitude: region.center.longitude)
        let radius = min(1500, max(100, Self.meters(region.center, edge)))
        do {
            try await look(resort, center: region.center, radius: radius, park: nil)
            status = .idle
        } catch {
            status = .failed
        }
    }

    private func look(_ resort: ParkGroup, center: CLLocationCoordinate2D, radius: Double, park: ParkEntity?) async throws {
        let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: Self.kinds)
        let items: [MKMapItem]
        do {
            items = try await MKLocalSearch(request: request).start().mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            // Nothing there isn't a failure
            return
        }
        // Inside a park, match only that park's places: several have a Starbucks
        let all = PocketCatalog.places(resort)
        let name = park.flatMap { PocketRecords.park(in: $0.name) }
        let inPark = all.filter { name != nil && PocketRecords.park(in: $0.park) == name }
        let places = inPark.isEmpty ? all : inPark
        let found = items.compactMap { item -> PocketPin? in
            guard let mapName = item.name, let place = PocketMatcher.match(mapName, in: places) else { return nil }
            let coordinate = item.placemark.coordinate
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return PocketPin(place: place, resort: resort, latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
        pins[resort] = PocketPin.merge(pins[resort] ?? [], found)
    }

    private static func meters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

// MARK: - On the Wait Times map

final class PocketPinAnnotation: MKPointAnnotation {
    let pin: PocketPin
    init(pin: PocketPin) {
        self.pin = pin
        super.init()
        coordinate = pin.coordinate
        title = pin.place.name
        subtitle = pin.place.category == "Food" ? "Food discount" : "Shop discount"
    }
}

/// The map's three hooks: keep the pins current, draw one, open one.
enum PocketMapPins {
    static func sync(_ map: MKMapView, _ annotations: [MKAnnotation], to pins: [PocketPin]) {
        let existing = annotations.compactMap { $0 as? PocketPinAnnotation }
        guard !(existing.isEmpty && pins.isEmpty) else { return }
        let wanted = Set(pins.map(\.id)), shown = Set(existing.map(\.pin.id))
        let gone = existing.filter { !wanted.contains($0.pin.id) }
        if !gone.isEmpty { map.removeAnnotations(gone) }
        let new = pins.filter { !shown.contains($0.id) }
        if !new.isEmpty { map.addAnnotations(new.map(PocketPinAnnotation.init)) }
    }

    /// nil = not one of ours
    static func view(for annotation: MKAnnotation, on map: MKMapView) -> MKAnnotationView? {
        guard let annotation = annotation as? PocketPinAnnotation else { return nil }
        let id = "PocketPin"
        let view = map.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: id)
        view.annotation = annotation
        view.glyphImage = UIImage(systemName: annotation.pin.place.category == "Food" ? "fork.knife" : "bag.fill")
        view.markerTintColor = UIColor(Theme.accent)
        // Gives way to the waits when they're close together
        view.displayPriority = .defaultLow
        view.titleVisibility = .adaptive
        view.accessibilityLabel = "\(annotation.pin.place.name), pass discount expected"
        return view
    }

    @MainActor static func open(_ annotation: MKAnnotation, on map: MKMapView) -> Bool {
        guard let annotation = annotation as? PocketPinAnnotation else { return false }
        map.deselectAnnotation(annotation, animated: false)
        PocketRouter.shared.open(annotation.pin)
        return true
    }
}

/// Turns the discount pins on and off. Sits beside the map's other filters.
struct PocketMapToggle: View {
    let resort: ParkGroup
    let parks: [ParkEntity]

    var body: some View {
        let places = PocketPlaces.shared
        Button {
            places.showsOnMap.toggle()
        } label: {
            Image(systemName: places.showsOnMap ? "tag.fill" : "tag")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(places.showsOnMap ? Theme.accent : Color.primary)
                .padding(9)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        }
        .accessibilityLabel("Pass discounts on the map")
        .accessibilityValue(places.showsOnMap ? "On" : "Off")
        .accessibilityAddTraits(places.showsOnMap ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: places.showsOnMap)
        .task(id: "\(resort.rawValue)|\(places.showsOnMap)|\(parks.count)") {
            if places.showsOnMap { await places.load(resort, parks: parks, near: LocationService.shared.userCoordinate) }
        }
    }
}
