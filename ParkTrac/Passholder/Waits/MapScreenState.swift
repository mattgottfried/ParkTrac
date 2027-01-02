import SwiftUI

/// What the map, the ride card, the list and the ride page share. They set it; `ParkMapView` shows
/// the sheets.
@Observable
final class MapScreenState {
    /// A menu open over the map
    enum Panel: Equatable { case parks, layers, more, style }

    let board = RideBoard()
    /// The ride page that's open
    var openRideId: String?
    /// The ride whose pin you tapped. nil is just the map.
    var cardId: String?
    var panel: Panel?
    /// All rides covers the map
    var showsList = false
    var rideAction: RideMenuAction?
    var sheet: MapSheet?
    /// A ride picked in a sheet: its page opens once the sheet has closed
    var openAfterSheet: String?
    var mustDoOnly = false
    /// Bumped by "show my location"
    var recenterCount = 0
    /// Bumped by the park list: go to `wantedPark`, or the whole resort
    private(set) var parkRequests = 0
    private(set) var wantedPark: String?
    /// One of our drawn maps is showing
    var showsDrawing = false
    /// How much of the screen an open ride page covers
    var pageHeight: CGFloat = 690
    /// Rides logged from the card a moment ago
    var justLogged: Set<String> = []
    /// Bumped only when the user taps to refresh, so the success haptic doesn't fire on the 60s auto-refresh.
    var userRefreshCount = 0

    /// The ride whose card is showing and whose pin is gold
    var currentId: String? {
        if let cardId, board.deck.contains(where: { $0.id == cardId }) { return cardId }
        return nil
    }

    func showList() {
        panel = nil
        withAnimation(.snappy(duration: 0.3)) { showsList = true }
    }

    func go(toPark id: String?) {
        wantedPark = id
        parkRequests += 1
        panel = nil
    }

    func noteLogged(_ id: String) {
        justLogged.insert(id)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.justLogged.remove(id)
        }
    }
}

/// Everything else the map opens
enum MapSheet: String, Identifiable {
    case tipBoard, shows, wrapUp, bingo, passPrices, hours
    var id: String { rawValue }
}

/// Sheets opened from a ride card's or map pin's long-press menu.
enum RideMenuAction: Identifiable {
    case addToPlan(DisplayRide)
    case alert(DisplayRide)

    var id: String {
        switch self {
        case .addToPlan(let ride): return "plan-\(ride.id)"
        case .alert(let ride):     return "alert-\(ride.id)"
        }
    }
}
