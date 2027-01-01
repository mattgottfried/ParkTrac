import SwiftUI

/// Every restaurant, shop and hotel the app knows at a resort, as one searchable list.
enum PlaceCatalog {
    static func places(resort: String, category: String) -> [PlaceKey] {
        switch category {
        case SpendCategory.food:
            return allSeedRestaurants.filter { $0.resort == resort }
                .map { PlaceKey(resort: resort, category: category, park: $0.park, name: $0.name) }
        case SpendCategory.merchandise:
            return PlaceDirectory.shops(resort: resort).flatMap { park, names in
                names.map { PlaceKey(resort: resort, category: category, park: park, name: $0) }
            }
        case SpendCategory.hotel:
            return allSeedHotels.filter { $0.resort == resort }
                .map { PlaceKey(resort: resort, category: category, park: $0.tier, name: $0.name) }
        default:
            return []
        }
    }

    /// Grouped by park, the one you're at first.
    static func sections(_ places: [PlaceKey], search: String, first park: String) -> [(park: String, places: [PlaceKey])] {
        let words = search.split(separator: " ")
        let matches = places.filter { place in
            words.allSatisfy { place.name.localizedCaseInsensitiveContains($0) || place.park.localizedCaseInsensitiveContains($0) }
        }
        return Dictionary(grouping: matches, by: \.park)
            .map { (park: $0.key, places: $0.value.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }) }
            .sorted { a, b in
                let aFirst = a.park == park, bFirst = b.park == park
                return aFirst != bFirst ? aFirst : a.park.localizedCompare(b.park) == .orderedAscending
            }
    }
}

struct PlacePicker: View {
    let resort: ParkGroup
    let category: String
    let park: String
    let onPick: (PlaceKey) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var places: [PlaceKey] = []
    private let prefs = PassholderPrefs.shared

    private var typed: String { search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let sections = PlaceCatalog.sections(places, search: typed, first: park)
        let favorites = typed.isEmpty ? prefs.favorites(resort: resort.rawValue, category: category) : []
        List {
            if !typed.isEmpty, !places.contains(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) {
                Section {
                    Button("Use “\(typed)”") { pick(PlaceKey(resort: resort.rawValue, category: category, park: park, name: typed)) }
                }
            }
            if category == SpendCategory.food, typed.isEmpty {
                Section {
                    row(PlaceKey(resort: resort.rawValue, category: category, park: park, name: DiscountRules.outdoorCart), showPark: false)
                }
            }
            if !favorites.isEmpty {
                Section("Favorites") { ForEach(favorites) { row($0, showPark: true) } }
            }
            ForEach(sections, id: \.park) { section in
                Section(section.park) { ForEach(section.places) { row($0, showPark: false) } }
            }
        }
        .canvasBackground()
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search or type a name")
        .navigationTitle(category == SpendCategory.merchandise ? "Shop" : category == SpendCategory.hotel ? "Hotel" : "Place")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if places.isEmpty { places = PlaceCatalog.places(resort: resort.rawValue, category: category) } }
    }

    private func row(_ place: PlaceKey, showPark: Bool) -> some View {
        HStack {
            Button { pick(place) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).foregroundStyle(.primary)
                    if showPark, !place.park.isEmpty { Text(place.park).font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            let isFavorite = prefs.isFavorite(place)
            Button { prefs.toggleFavorite(place) } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? Theme.accent : .secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(isFavorite ? "Remove \(place.name) from Favorites" : "Add \(place.name) to Favorites")
        }
        .buttonStyle(.borderless)
    }

    private func pick(_ place: PlaceKey) {
        onPick(place)
        dismiss()
    }
}
