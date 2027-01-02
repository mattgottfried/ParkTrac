import SwiftUI

/// Every restaurant, shop and hotel the app knows at a resort, as one searchable list.
enum PlaceCatalog {
    static func places(resort: String, category: String) -> [PlaceKey] {
        switch category {
        case SpendCategory.food:
            return allFoodPlaces.filter { $0.resort == resort }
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

    /// The order parks go in: the one you're at, the theme parks, then everywhere else by name.
    static func parks(_ places: [PlaceKey], first park: String) -> [String] {
        let known = ["Magic Kingdom", "EPCOT", "Hollywood Studios", "Animal Kingdom", "Disney Springs",
                     "Universal Studios Florida", "Islands of Adventure", "Epic Universe", "CityWalk",
                     "SeaWorld Orlando", "Aquatica Orlando", "Discovery Cove Orlando"]
        func rank(_ name: String) -> Int { name == park ? -1 : known.firstIndex(of: name) ?? known.count }
        return Set(places.map(\.park)).sorted { a, b in
            let (x, y) = (rank(a), rank(b))
            return x != y ? x < y : a.localizedCompare(b) == .orderedAscending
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

/// The place list everyone picks from: a search of the whole resort, then one park at a time.
struct PlaceChoices: View {
    let category: String
    let places: [PlaceKey]
    /// Parks in the order their chips go
    let parks: [String]
    var favorites: [PlaceKey] = []
    /// Stars to keep a place at hand, and using a typed name that isn't listed
    var canKeepAndType = false
    /// The park a typed name goes under, until another park's chip is tapped
    var typedPark = ""
    let resort: String
    let onPick: (PlaceKey) -> Void

    @State private var search = ""
    @State private var chosen: String?
    private static let favoritesChip = "Favorites"

    private var typed: String { search.trimmingCharacters(in: .whitespaces) }
    /// The chosen chip, or the first one
    private var chip: String {
        if let chosen, chosen != Self.favoritesChip || !favorites.isEmpty { return chosen }
        return parks.first ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            searchField
            if typed.isEmpty {
                if parks.count > 1 || !favorites.isEmpty {
                    ChipRow {
                        ForEach(parks, id: \.self) { park in
                            ChoiceChip(title: ParkLine.name(park), isSelected: chip == park) { chosen = park }
                        }
                        if !favorites.isEmpty {
                            ChoiceChip(title: Self.favoritesChip, symbol: "star.fill", isSelected: chip == Self.favoritesChip) { chosen = Self.favoritesChip }
                        }
                    }
                }
                card(chip == Self.favoritesChip ? favorites : inPark(chip), showsPark: chip == Self.favoritesChip)
            } else {
                found
            }
        }
    }

    private func inPark(_ park: String) -> [PlaceKey] {
        // No parks to choose between: the places are the parks
        if parks.isEmpty { return places }
        var rows = places.filter { $0.park == park }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        if category == SpendCategory.food {
            rows.insert(PlaceKey(resort: resort, category: category, park: park, name: DiscountRules.outdoorCart), at: 0)
        }
        return rows
    }

    @ViewBuilder private var found: some View {
        let sections = PlaceCatalog.sections(places, search: typed, first: chip)
        if canKeepAndType, !places.contains(where: { $0.name.caseInsensitiveCompare(typed) == .orderedSame }) {
            Button("Use “\(typed)”") { onPick(PlaceKey(resort: resort, category: category, park: chosen.flatMap { parks.contains($0) ? $0 : nil } ?? typedPark, name: typed)) }
                .buttonStyle(.wideWhite)
        }
        if sections.isEmpty, !canKeepAndType { Text("No place by that name.").type(16).foregroundStyle(.secondary) }
        ForEach(sections, id: \.park) { section in
            PageSection(ParkLine.name(section.park))
            card(section.places, showsPark: false)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.accentText).accessibilityHidden(true)
            TextField(canKeepAndType ? "Search or type a name" : "Search every park and hotel", text: $search).autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).padding(.trailing, -12).accessibilityLabel("Clear search")
            }
        }
        .fieldBox()
    }

    @ViewBuilder private func card(_ rows: [PlaceKey], showsPark: Bool) -> some View {
        if !rows.isEmpty {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(rows) { place in
                    if place.id != rows.first?.id { RowDivider() }
                    PlaceChoiceRow(place: place, showsPark: showsPark, canKeep: canKeepAndType) { onPick(place) }
                }
            }
            .cardStyle()
        }
    }
}

private struct PlaceChoiceRow: View {
    let place: PlaceKey
    let showsPark: Bool
    let canKeep: Bool
    let pick: () -> Void

    private var isCart: Bool { place.name == DiscountRules.outdoorCart }

    private var detail: String {
        // A park with no list of its own is picked as a whole
        if isCart || place.name == place.park { return "Anywhere in the park" }
        let kind = place.category == SpendCategory.food
            ? allFoodPlaces.first { $0.resort == place.resort && $0.name == place.name }?.category ?? "" : ""
        let park = showsPark ? ParkLine.name(place.park) : ""
        return [kind, park].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var body: some View {
        let detail = detail
        HStack(spacing: 8) {
            Button(action: pick) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isCart ? "Outdoor Cart or Quick Grab" : place.name).type(16, .semibold)
                        if !detail.isEmpty { Text(detail).type(13.5).foregroundStyle(.secondary) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    discount
                }
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            if canKeep { star }
        }
    }

    /// Only meals and shopping have a list to go by
    @ViewBuilder private var discount: some View {
        if [SpendCategory.food, SpendCategory.merchandise].contains(place.category), place.name != place.park {
            switch DiscountRules.isEligible(location: place.name, park: place.park, category: place.category, resort: place.resort) {
            case .some(true):
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                    Text("Pass discount")
                }
                .type(13.5, .semibold).foregroundStyle(Theme.gain).fixedSize()
            case .some(false):
                Text("No discount").type(13.5).foregroundStyle(.secondary).fixedSize()
            case .none:
                Text("Not on the discount list").type(13.5).foregroundStyle(.secondary).multilineTextAlignment(.trailing).frame(maxWidth: 100, alignment: .trailing)
            }
        }
    }

    private var star: some View {
        let isFavorite = PassholderPrefs.shared.isFavorite(place)
        return Button { PassholderPrefs.shared.toggleFavorite(place) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -10)
        .accessibilityLabel(isFavorite ? "Remove \(place.name) from Favorites" : "Add \(place.name) to Favorites")
    }
}

/// The places as a page pushed from a purchase form.
struct PlacePicker: View {
    let resort: ParkGroup
    let category: String
    let park: String
    let onPick: (PlaceKey) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var places: [PlaceKey] = []

    private var title: String {
        switch category {
        case SpendCategory.food:        return "Where Are You Eating?"
        case SpendCategory.merchandise: return "Which Shop?"
        case SpendCategory.hotel:       return "Which Hotel?"
        default:                        return "Where?"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tap a place to choose it").type(16).foregroundStyle(.secondary)
                if !places.isEmpty {
                    PlaceChoices(category: category, places: places, parks: PlaceCatalog.parks(places, first: park),
                                 favorites: PassholderPrefs.shared.favorites(resort: resort.rawValue, category: category),
                                 canKeepAndType: true, typedPark: park, resort: resort.rawValue) { place in
                        onPick(place)
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .canvasBackground()
        .pageTitle(title)
        .onAppear { if places.isEmpty { places = PlaceCatalog.places(resort: resort.rawValue, category: category) } }
    }
}
