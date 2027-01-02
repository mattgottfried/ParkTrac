import MapKit
import SwiftUI

/// The map itself with its pins. Its own view, so opening a ride or a menu doesn't work the pins
/// out again, and a refresh doesn't redraw the controls.
struct RideMap: View {
    let screen: MapScreenState
    let camera: MapCamera?
    let lens: MapLens
    let isSatellite: Bool
    /// What floats over the map
    let top: CGFloat
    let bottom: CGFloat
    let onRecenterWithoutFix: () -> Void
    let onMove: (MKCoordinateRegion) -> Void
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let resort = appState.selectedResort
        let rides = screen.board.contents.all.filter { !screen.mustDoOnly || $0.isMustDo }
        let service = ItineraryService.shared
        let stops = service.active(for: resort) == nil ? [] : (service.live?.stops.compactMap(\.rideId) ?? [])
        // Read only when it's needed, so moving about doesn't redraw the pins otherwise
        let me = stops.isEmpty ? nil : LocationService.shared.userCoordinate
        let places = Dictionary(rides.compactMap { ride in ride.ride.coordinate.map { (ride.id, $0) } }, uniquingKeysWith: { first, _ in first })
        StyledMapUIView(
            resort: resort,
            camera: camera,
            closeUp: screen.openRideId.flatMap { id in
                places[id].map { MapCloseUp(id: id, latitude: $0.latitude, longitude: $0.longitude, bottom: screen.pageHeight) }
            },
            pins: MapPins.build(rides, lens: lens, stops: stops, focusedPark: viewModel.filterPark?.id, selected: screen.openRideId ?? screen.currentId),
            revealed: screen.currentId,
            route: (me.map { [$0] } ?? []) + stops.compactMap { places[$0] },
            routeStartsAtYou: me != nil,
            isSatellite: isSatellite,
            isNight: (NavyPage.shared.palette ?? .of(scheme)) == .night,
            showsWholeResort: viewModel.filterPark == nil,
            top: top, bottom: bottom,
            onSelectRide: { id in
                screen.panel = nil
                // A ride that's closed has no card, so its page opens. With a page open, it turns to this ride.
                let hasCard = screen.board.deck.contains { $0.id == id }
                if hasCard { screen.cardId = id }
                if !hasCard || screen.openRideId != nil { screen.openRideId = id }
            },
            onTapMap: {
                screen.panel = nil
                if screen.openRideId == nil { screen.cardId = nil }
            },
            makeMenu: { id in screen.openRideId == nil ? screen.board.brief(id).map(menu) : nil },
            parkingSpot: ParkingService.shared.placedSpot(for: resort),
            onSelectParking: { DeepLinkRouter.shared.open(.parking) },
            discounts: PocketPlaces.shared.mapPins(resort),
            recenterRequest: screen.recenterCount,
            onRecenterWithoutFix: onRecenterWithoutFix,
            onMove: onMove,
            onDrawing: { screen.showsDrawing = $0 }
        )
        .ignoresSafeArea()
    }

    /// The ride card's long-press menu (`RideMenu`), as UIKit for a map pin.
    private func menu(for brief: RideBrief) -> UIMenu {
        UIMenu(title: brief.name, children: [
            UIAction(title: brief.isMustDo ? "Remove from Must-Do" : "Add to Must-Do",
                     image: UIImage(systemName: brief.isMustDo ? "star.slash" : "star")) { _ in appState.toggleWish(brief.id) },
            UIAction(title: "Add to My Day", image: UIImage(systemName: "calendar.badge.plus")) { _ in screen.rideAction = .addToPlan(brief.ride) },
            UIAction(title: "Set Wait Alert", image: UIImage(systemName: "bell.badge")) { _ in screen.rideAction = .alert(brief.ride) },
            UIAction(title: "Details & Rode It", image: UIImage(systemName: "info.circle")) { _ in screen.openRideId = brief.id },
        ])
    }
}
