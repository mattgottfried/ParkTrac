import MapKit
import SwiftUI

/// The map itself with its pins. Its own view, so opening a ride or a menu doesn't work the pins
/// out again, and a refresh doesn't redraw the controls.
struct RideMap: View {
    let screen: MapScreenState
    let camera: MapCamera?
    let lens: MapLens
    let isSatellite: Bool
    let recenterRequest: Int
    let onRecenterWithoutFix: () -> Void
    let onMove: (MKCoordinateRegion) -> Void
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    /// The park menu and the switch under it, and a tall pin's height below them
    static let top: CGFloat = 172

    var body: some View {
        let resort = appState.selectedResort
        let rides = viewModel.ridesWithLocation.filter { !screen.mustDoOnly || appState.wishList.contains($0.id) }
        let service = ItineraryService.shared
        let stops = service.active(for: resort) == nil ? [] : (service.live?.stops.compactMap(\.rideId) ?? [])
        // Read only when it's needed, so moving about doesn't redraw the pins otherwise
        let me = lens == .walk || !stops.isEmpty ? LocationService.shared.userCoordinate : nil
        let walks: [String: Int] = lens != .walk ? [:] : me.map { me in
            Dictionary(rides.compactMap { ride in
                ride.coordinate.flatMap { WalkEstimate.minutes(from: me, to: $0) }.map { (ride.id, $0) }
            }, uniquingKeysWith: { first, _ in first })
        } ?? [:]
        let places = Dictionary(viewModel.allRides.compactMap { ride in ride.coordinate.map { (ride.id, $0) } }, uniquingKeysWith: { first, _ in first })
        StyledMapUIView(
            camera: camera,
            pins: MapPins.build(rides: rides, lens: lens, usuals: lens == .usual ? GoodTimeService.shared.usuals.mapValues(\.minutes) : [:],
                                walks: walks, stops: stops, mustDo: appState.wishList, focusedPark: viewModel.filterPark?.id),
            route: (me.map { [$0] } ?? []) + stops.compactMap { places[$0] },
            routeStartsAtYou: me != nil,
            isSatellite: isSatellite,
            top: Self.top, bottom: RideListPanel.collapsedHeight,
            onSelectRide: { id in screen.selectedRide = viewModel.allRides.first { $0.id == id } },
            makeMenu: { id in viewModel.allRides.first { $0.id == id }.map(menu) },
            parkingSpot: ParkingService.shared.spot(for: resort),
            onSelectParking: { DeepLinkRouter.shared.open(.parking) },
            discounts: PocketPlaces.shared.mapPins(resort),
            recenterRequest: recenterRequest,
            onRecenterWithoutFix: onRecenterWithoutFix,
            onMove: onMove
        )
        .ignoresSafeArea()
    }

    /// The ride card's long-press menu (`RideRow`), as UIKit for a map pin.
    private func menu(for ride: DisplayRide) -> UIMenu {
        let isMustDo = appState.wishList.contains(ride.id)
        return UIMenu(title: ride.name, children: [
            UIAction(title: isMustDo ? "Remove from Must-Do" : "Add to Must-Do",
                     image: UIImage(systemName: isMustDo ? "star.slash" : "star")) { _ in appState.toggleWish(ride.id) },
            UIAction(title: "Add to My Day", image: UIImage(systemName: "calendar.badge.plus")) { _ in screen.rideAction = .addToPlan(ride) },
            UIAction(title: "Set Wait Alert", image: UIImage(systemName: "bell.badge")) { _ in screen.rideAction = .alert(ride) },
            UIAction(title: "Details & Rode It", image: UIImage(systemName: "info.circle")) { _ in screen.selectedRide = ride },
        ])
    }
}

/// Wait Now, vs Usual or Walk
struct MapLensSwitch: View {
    @Binding var lens: MapLens

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MapLens.allCases) { option in
                let isSelected = lens == option
                Button { lens = option } label: {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .padding(.horizontal, 15)
                        .frame(minHeight: 36)
                        .background { if isSelected { Capsule().fill(Color(light: Theme.navy, dark: Color(red: 0.20, green: 0.36, blue: 0.62))) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .mapControl()
        .sensoryFeedback(.selection, trigger: lens)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show on the map")
    }
}

extension View {
    /// The white capsule behind everything that floats on the map
    func mapControl() -> some View {
        background(Theme.card.shadow(.drop(color: .black.opacity(0.16), radius: 6, y: 2)), in: Capsule())
    }
}
