import MapKit
import SwiftUI

/// Restaurants and shops that should take the pass discount: on a map where Apple Maps can place
/// them, and in a list that works with no signal.
struct PocketNearbyView: View {
    @AppStorage("pocketNearbyKind") private var kind = ""
    @AppStorage("pocketNearbyAll") private var showsAll = false
    @State private var search = ""
    @State private var camera: MapCameraPosition = .automatic
    @State private var visible: MKCoordinateRegion?
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    private var location: LocationService { .shared }

    private struct Row: Identifiable {
        let place: PocketPlace
        let pin: PocketPin?
        let meters: Double?
        var id: String { place.id }
    }

    private func rows(_ resort: ParkGroup, pins: [PocketPin]) -> [Row] {
        let here = location.userCoordinate
        let byPlace = Dictionary(grouping: pins, by: \.place.id)
        let words = PocketSearch.key(search).split(separator: " ")
        return PocketCatalog.places(resort)
            .filter { place in
                guard (kind.isEmpty || place.category == kind) && (showsAll || place.eligible) else { return false }
                guard !words.isEmpty else { return true }
                let text = " " + PocketSearch.key("\(place.name) \(place.park) \(place.kind)")
                return words.allSatisfy { text.contains(" \($0)") }
            }
            .map { place in
                let found = byPlace[place.id] ?? []
                let nearest = here.flatMap { here in found.min { $0.meters(from: here) < $1.meters(from: here) } } ?? found.first
                return Row(place: place, pin: nearest, meters: here.flatMap { here in nearest?.meters(from: here) })
            }
            // Nearest first, then the rest in the catalog's own order
            .enumerated()
            .sorted { ($0.element.meters ?? .infinity, $0.offset) < ($1.element.meters ?? .infinity, $1.offset) }
            .map(\.element)
    }

    var body: some View {
        let resort = appState.selectedResort
        let places = PocketPlaces.shared
        let pins = places.pins[resort] ?? []
        let rows = rows(resort, pins: pins)
        let shownPins = rows.compactMap(\.pin)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                map(resort, pins: shownPins)
                status(resort, hasPins: !pins.isEmpty)
                filters
                if rows.isEmpty {
                    EmptyStateCard(title: "No places match", detail: "Try another word, or show every place.", symbol: "mappin.slash")
                }
                ForEach(rows) { row in
                    NavigationLink { PocketPlaceView(place: row.place, resort: resort, pin: row.pin) } label: { label(row) }
                        .buttonStyle(.plain)
                }
                Text("Discount marks come from the app's own rules, not a live list. Show your pass and ask before you pay.")
                    .font(.footnote).pocketQuiet()
            }
            .padding(Theme.Space.gutter)
        }
        .searchable(text: $search, prompt: "Restaurants and shops")
        .refreshable { await places.load(resort, parks: viewModel.parksByGroup[resort] ?? [], near: location.userCoordinate, again: true) }
        .navigationTitle("Discounts Near Me")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
        .task(id: "\(resort.rawValue)|\(viewModel.parksByGroup[resort]?.count ?? 0)") {
            if location.authorizationStatus == .authorizedWhenInUse { location.requestAndStart() }
            await places.load(resort, parks: viewModel.parksByGroup[resort] ?? [], near: location.userCoordinate)
        }
    }

    private func map(_ resort: ParkGroup, pins: [PocketPin]) -> some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(pins) { pin in
                Marker(pin.place.name, systemImage: pin.place.category == "Food" ? "fork.knife" : "bag.fill", coordinate: pin.coordinate)
                    .tint(pin.place.eligible ? Theme.accent : Color.gray)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass() }
        .onMapCameraChange { visible = $0.region }
        .onChange(of: resort, initial: true) { _, resort in camera = .region(resort.defaultRegion) }
        .frame(height: 260)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(alignment: .bottom) {
            Button("Search This Area", systemImage: "magnifyingglass") {
                guard let visible else { return }
                Task { await PocketPlaces.shared.search(resort, in: visible) }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 10)
            .disabled(PocketPlaces.shared.status == .loading)
        }
        .accessibilityLabel("Map of \(pins.count) places")
    }

    @ViewBuilder private func status(_ resort: ParkGroup, hasPins: Bool) -> some View {
        switch PocketPlaces.shared.status {
        case .loading:
            HStack(spacing: 10) {
                ThinkingOrb(size: 18)
                Text("Finding places on the map…").font(.footnote).pocketQuiet()
            }
        case .failed:
            HStack {
                Text("Couldn't reach Apple Maps. The list still works.").font(.footnote).pocketQuiet()
                Spacer()
                Button("Try Again") { Task { await PocketPlaces.shared.load(resort, parks: viewModel.parksByGroup[resort] ?? [], again: true) } }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
            }
        case .idle:
            switch location.authorizationStatus {
            case .notDetermined:
                Button("Use My Location to Sort by Distance", systemImage: "location") { location.requestAndStart() }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            case .denied, .restricted:
                Text("Location is off for ThrillTrack, so places aren't sorted by distance. You can turn it on in the Settings app.")
                    .font(.footnote).pocketQuiet()
            default:
                if hasPins {
                    Text("Places Apple Maps could match have a pin. The rest are in the list. For places outside the parks, move the map there and search.")
                        .font(.footnote).pocketQuiet()
                }
            }
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Kind", selection: $kind) {
                Text("All").tag("")
                Text("Food").tag("Food")
                Text("Shops").tag("Merchandise")
            }
            .pickerStyle(.segmented)
            Toggle("Show places without a discount", isOn: $showsAll).font(.subheadline)
            Toggle("Show discounts on the Wait Times map", isOn: Binding(get: { PocketPlaces.shared.showsOnMap },
                                                                          set: { PocketPlaces.shared.showsOnMap = $0 })).font(.subheadline)
        }
    }

    private func label(_ row: Row) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: row.place.category == "Food" ? "fork.knife" : "bag.fill", tint: row.place.eligible ? Theme.accent : .gray, size: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.place.name).font(.subheadline.weight(.semibold))
                Text([row.place.park, row.place.kind].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).pocketQuiet()
                if let meters = row.meters { Text(ParkingDistance.describe(meters: meters)).font(.caption).pocketQuiet() }
                if !row.place.eligible { Text("Discount not expected").font(.caption.weight(.semibold)).pocketQuiet() }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Image(systemName: row.pin == nil ? "mappin.slash" : "chevron.right").font(.footnote.weight(.semibold)).pocketQuiet()
                .accessibilityLabel(row.pin == nil ? "Not on the map" : "")
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .pocketCard(padding: 12)
        .accessibilityElement(children: .combine)
    }
}

/// One restaurant or shop: whose pass works, what it saves, and logging a purchase there.
struct PocketPlaceView: View {
    let place: PocketPlace
    let resort: ParkGroup
    var pin: PocketPin? = nil
    @State private var draft: PocketDraft?

    private var basis: String {
        switch (resort, place.eligible) {
        case (_, false):
            return "This kind of place usually doesn't take the pass discount. Ask before you pay."
        case (.disney, true):
            return place.category == "Food" ? "Table service and character dining usually take it. Some places give a different percent."
                                            : "Shops Disney runs usually take it. Many give 10% or 15% instead of the full rate."
        case (.universal, true):
            return "Places Universal runs usually take it."
        case (.seaworld, true):
            return "SeaWorld lists no exceptions except outside brands, so this is expected, not confirmed."
        }
    }

    var body: some View {
        PocketReader { book in
            let cards = book.passes.filter { $0.resort == resort }
            let entries = book.ledger.purchases.filter { $0.resort == resort.rawValue && $0.place == place.name }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(place.name).font(Theme.display(26)).accessibilityAddTraits(.isHeader)
                        Text([place.park, place.kind, resort.shortName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).pocketQuiet()
                        Label(place.eligible ? "Pass discount expected" : "Discount not expected",
                              systemImage: place.eligible ? "tag.fill" : "tag.slash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(place.eligible ? AnyShapeStyle(Theme.gain) : AnyShapeStyle(.secondary))
                        Text(basis).font(.footnote).pocketQuiet()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pocketCard()

                    if place.eligible {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("With Your Pass").font(.headline)
                            if cards.isEmpty { Text("No \(resort.shortName) pass is set up.").font(.subheadline).pocketQuiet() }
                            ForEach(cards) { card in
                                let percent = PocketMath.percent(card.tier.rates.rate(place.category))
                                LabeledContent("\(card.holderName), \(card.tier.name)", value: percent > 0 ? "\(percent)%" : "None on file")
                                    .font(.subheadline)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pocketCard()
                    }

                    VStack(spacing: 0) {
                        Button { draft = .purchase(.at(place, resort: resort)) } label: { PocketLinkLabel("Log a Purchase Here", symbol: "cart.badge.plus") }
                        Divider()
                        NavigationLink { PocketCalculatorView(place: place, resort: resort) } label: { PocketLinkLabel("Work Out a Discount", symbol: "percent") }
                        if let pin {
                            Divider()
                            Button { directions(pin) } label: { PocketLinkLabel("Walking Directions", symbol: "figure.walk", leavesApp: true) }
                        }
                        if !entries.isEmpty {
                            Divider()
                            NavigationLink {
                                PocketEntriesView(title: place.name, selection: book.selection(PocketEntries(purchases: entries.map(\.ref))))
                            } label: { PocketLinkLabel("Your \(entries.count) \(entries.count == 1 ? "Purchase" : "Purchases") Here", symbol: "list.bullet") }
                        }
                    }
                    .buttonStyle(.plain)
                    .pocketCard(padding: 12)
                }
                .padding(Theme.Space.gutter)
            }
        }
        .navigationTitle(place.category == "Food" ? "Restaurant" : "Shop")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
        .pocketDraftSheet(item: $draft)
    }

    private func directions(_ pin: PocketPin) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
        item.name = place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
