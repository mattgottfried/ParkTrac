import SwiftUI
import SwiftData

struct BucketRestaurantListView: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query(sort: \BucketRestaurant.name) private var allRestaurants: [BucketRestaurant]
    @State private var isSearching = false
    @State private var searchText: String = ""
    @State private var selectedRestaurant: BucketRestaurant?
    @State private var visitedFilter: BucketVisitedFilter = .all
    @State private var categoryFilter: String?
    @State private var sortOrder: BucketSortOrder = .name
    @State private var showAddSheet = false
    /// The meal being rated
    @State private var rating: MealReminder.Ask?
    /// nil = everywhere; "park", "hotel", or the name of the park you're standing in
    @State private var place: String?
    @Environment(WaitTimesViewModel.self) private var waitTimesVM

    static let categories = ["Quick Service", "Table Service", "Character Dining", "Signature Dining", "Dinner Show"]

    private var resortRestaurants: [BucketRestaurant] {
        allRestaurants.filter { $0.resort == appState.selectedResort.rawValue }
    }

    private func filtered(_ restaurants: [BucketRestaurant]) -> [BucketRestaurant] {
        let matches = restaurants
            .filter {
                searchText.isEmpty
                    || $0.name.localizedCaseInsensitiveContains(searchText)
                    || $0.park.localizedCaseInsensitiveContains(searchText)
            }
            .filter {
                switch visitedFilter {
                case .all: return true
                case .visited: return $0.isVisited
                case .notVisited: return !$0.isVisited && $0.countsTowardList
                }
            }
            .filter { categoryFilter == nil || $0.category == categoryFilter }
            .filter { place == nil || BucketPlace.of($0.park).rawValue == place || $0.park == place }

        switch sortOrder {
        case .name:
            return matches.sorted(byKey: \.name) { $0.localizedCompare($1) == .orderedAscending }
        case .rating:
            return matches.sorted(byKey: { $0.averageRating ?? -1 }, >)
        case .dateVisited:
            return matches.sorted(byKey: { $0.visitDate ?? .distantPast }, >)
        }
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resortRestaurants = resortRestaurants
        let filtered = filtered(resortRestaurants)
        List {
            Section {
                BucketListTop(tab: $selectedTab, resort: appState.selectedResort, showsCard: !isSearching).onPage()
                if searchText.isEmpty {
                    MealReminderCard(resort: appState.selectedResort, restaurants: resortRestaurants, open: $rating)
                        .id(appState.selectedResort)
                        .onPage()
                }
                quickFilters.onPage()
                if filtered.isEmpty { nothing(isListEmpty: resortRestaurants.isEmpty).onPage() }
            }
            if !filtered.isEmpty {
                Section {
                    ForEach(filtered) { restaurant in
                        Button { selectedRestaurant = restaurant } label: { BucketRestaurantRow(restaurant: restaurant) }
                            .bucketListRow()
                    }
                }
            }
        }
        .bucketList()
        .modifier(MealLink(resort: appState.selectedResort, restaurants: resortRestaurants, open: $rating))
        .safeAreaInset(edge: .top, spacing: 0) {
            if isSearching { BucketSearchField(text: $searchText, prompt: "Search restaurants or parks") }
        }
        .pageTitle("Bucket List") {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isSearching.toggle() }
                if !isSearching { searchText = "" }
            } label: { RoundButtonLabel("magnifyingglass", isOn: isSearching) }
                .buttonStyle(.plain)
                .accessibilityLabel(isSearching ? "Close search" : "Search")
            filterMenu
            Button { showAddSheet = true } label: { RoundButtonLabel("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add restaurant")
        }
        .onChange(of: appState.selectedResort) { _, _ in
            // A park is only at its own resort
            if place != BucketPlace.park.rawValue, place != BucketPlace.hotel.rawValue { place = nil }
        }
        .sheet(item: $selectedRestaurant) { BucketRestaurantDetailView(restaurant: $0) }
        .sheet(isPresented: $showAddSheet) { AddBucketRestaurantSheet(resort: appState.selectedResort) }
    }

    /// Gold when it's holding something back that no chip shows
    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $visitedFilter) {
                ForEach(BucketVisitedFilter.allCases, id: \.self) { Text($0.title("Tried")).tag($0) }
            }
            Picker("Category", selection: $categoryFilter) {
                Text("All Categories").tag(String?.none)
                ForEach(Self.categories, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            Picker("Sort By", selection: $sortOrder) {
                ForEach(BucketSortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            RoundButtonLabel("line.3.horizontal.decrease", isOn: categoryFilter != nil || sortOrder != .name)
        }
        .accessibilityLabel("Filter and sort")
    }

    @ViewBuilder
    private func nothing(isListEmpty: Bool) -> some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText).frame(maxWidth: .infinity, minHeight: 280)
        } else if isListEmpty {
            // Nothing at this resort yet
            BucketEmptyNote(title: "No Restaurants Yet", symbol: "fork.knife",
                            text: "Add the places you want to try at \(appState.selectedResort.shortName).",
                            button: "Add Restaurant", isGold: true) { showAddSheet = true }
        } else {
            BucketEmptyNote(title: "No Matches", symbol: "line.3.horizontal.decrease.circle",
                            text: "No restaurants match the current filters.", button: "Clear Filters") {
                visitedFilter = .all
                categoryFilter = nil
                place = nil
            }
        }
    }

    // MARK: - Quick filters

    private var quickFilters: some View {
        // Restaurants have no exact location saved, so "near" is the park you're in. One already
        // chosen stays after you leave, or there'd be no way to see what's filtering the list.
        let here = PassPark.nearest(to: LocationService.shared.userCoordinate, in: waitTimesVM.parksByGroup[appState.selectedResort] ?? [],
                                    resort: appState.selectedResort)?.name
        let chosen = place.flatMap { BucketPlace(rawValue: $0) == nil ? $0 : nil }
        return ChipRow {
            ChoiceChip(title: "Not Tried", isSelected: visitedFilter == .notVisited) { visitedFilter = visitedFilter == .notVisited ? .all : .notVisited }
            if let park = chosen ?? here {
                ChoiceChip(title: BucketPlace.shortName(park), symbol: "location.fill", isSelected: place == park) { place = place == park ? nil : park }
            }
            ChoiceChip(title: "In the Parks", isSelected: place == "park") { place = place == "park" ? nil : "park" }
            ChoiceChip(title: "At Hotels", isSelected: place == "hotel") { place = place == "hotel" ? nil : "hotel" }
            ChoiceChip(title: "Tried", isSelected: visitedFilter == .visited) { visitedFilter = visitedFilter == .visited ? .all : .visited }
        }
    }
}

private struct BucketRestaurantRow: View {
    let restaurant: BucketRestaurant

    var body: some View {
        let isTried = restaurant.isVisited
        BucketRow(isDone: isTried, state: isTried ? "Tried" : "Not tried", title: restaurant.name,
                  detail: BucketText.joined([restaurant.park, restaurant.category, isTried ? restaurant.visitDate.map(BucketText.day) : nil]),
                  rating: restaurant.averageRating,
                  warning: restaurant.isClosed ? "Closed for good" : nil,
                  remark: restaurant.countsTowardList ? nil : "Not counted")
    }
}

// MARK: - Add Custom Restaurant

private struct AddBucketRestaurantSheet: View {
    let resort: ParkGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var saveFailure: SaveFailure?
    @State private var isAskingToClose = false
    @State private var name = ""
    @State private var place: BucketPlacePick?
    @State private var typedPlace = ""
    @State private var category = "Table Service"

    private var places: [String] {
        switch resort {
        case .disney:    return BucketPlace.mainParks(at: resort) + ["Disney Springs"]
        case .universal: return BucketPlace.mainParks(at: resort) + ["CityWalk"]
        case .seaworld:  return BucketPlace.mainParks(at: resort)
        }
    }

    private var hasChanges: Bool { !BucketText.trimmed(name).isEmpty || !BucketText.trimmed(typedPlace).isEmpty }

    var body: some View {
        SheetPage(title: "Add a Restaurant", subtitle: BucketText.addingTo(resort),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            TextField("Name", text: $name).fieldBox()
            CardTitle("Where is it?")
            BucketPlaceChips(places: places, pick: $place, typed: $typedPlace)
            CardTitle("What kind?")
            WrappingRow {
                ForEach(BucketRestaurantListView.categories, id: \.self) { kind in
                    ChoiceChip(title: Self.shortCategory(kind), isSelected: category == kind) { category = kind }
                }
            }
        } footer: {
            Button("Add to Bucket List", action: save).buttonStyle(.wideGold).disabled(BucketText.trimmed(name).isEmpty)
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .presentationDetents([.fraction(0.8), .large])
    }

    /// Only the chip is shorter: "Character Dining" is what's saved
    private static func shortCategory(_ category: String) -> String {
        category.hasSuffix(" Dining") ? String(category.dropLast(7)) : category
    }

    private func save() {
        let restaurant = BucketRestaurant(
            name: BucketText.trimmed(name),
            park: place?.name(typed: typedPlace) ?? "",
            resort: resort.rawValue,
            category: category
        )
        do {
            try context.insertAndSave(restaurant)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your restaurant", error) { save() }
        }
    }
}

/// Where something new is: one of the parks, or a place you type
enum BucketPlacePick: Equatable {
    case listed(String), typed

    /// The full name to save
    func name(typed text: String) -> String {
        switch self {
        case .listed(let name): return name
        case .typed:            return BucketPlace.known(text)
        }
    }
}

struct BucketPlaceChips: View {
    let places: [String]
    @Binding var pick: BucketPlacePick?
    @Binding var typed: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WrappingRow {
                ForEach(places, id: \.self) { place in
                    chip(BucketPlace.shortName(place), .listed(place))
                }
                chip("Somewhere Else", .typed)
            }
            if pick == .typed { TextField("Where is it?", text: $typed).fieldBox() }
        }
    }

    private func chip(_ title: String, _ value: BucketPlacePick) -> some View {
        ChoiceChip(title: title, isSelected: pick == value) { pick = pick == value ? nil : value }
    }
}
