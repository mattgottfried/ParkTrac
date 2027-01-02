import SwiftUI
import SwiftData

struct BucketRestaurantListView: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query(sort: \BucketRestaurant.name) private var allRestaurants: [BucketRestaurant]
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

    private var hasActiveFilters: Bool {
        visitedFilter != .all || categoryFilter != nil || place != nil || sortOrder != .name
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resortRestaurants = resortRestaurants
        let filtered = filtered(resortRestaurants)
        List {
            BucketListHeader(selectedTab: $selectedTab)

            if searchText.isEmpty {
                MealReminderCard(resort: appState.selectedResort, restaurants: resortRestaurants, open: $rating)
                    .id(appState.selectedResort)
                    .bucketHeaderRow()
            }

            quickFilters.padding(.bottom, 8)
                .bucketHeaderRow()

            if !searchText.isEmpty && filtered.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, minHeight: 280)
                    .bucketHeaderRow()
            } else if resortRestaurants.isEmpty {
                // Nothing at this resort yet
                ContentUnavailableView {
                    Label("No Restaurants Yet", systemImage: "fork.knife")
                } description: {
                    Text("Add the places you want to try at \(appState.selectedResort.shortName).")
                } actions: {
                    Button("Add Restaurant") { showAddSheet = true }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
                .bucketHeaderRow()
            } else if filtered.isEmpty {
                ContentUnavailableView {
                    Label("No Matches", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No restaurants match the current filters.")
                } actions: {
                    Button("Clear Filters") {
                        visitedFilter = .all
                        categoryFilter = nil
                        place = nil
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
                .bucketHeaderRow()
            } else {
                ForEach(filtered) { restaurant in
                    BucketRestaurantRow(restaurant: restaurant)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedRestaurant = restaurant }
                        .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.gutter, bottom: 4, trailing: Theme.Space.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)   // no gap when there's no meal to ask about
        .canvasBackground()
        .modifier(MealLink(resort: appState.selectedResort, restaurants: resortRestaurants, open: $rating))
        .searchable(text: $searchText, prompt: "Search restaurants or parks")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Show", selection: $visitedFilter) {
                        ForEach(BucketVisitedFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Category", selection: $categoryFilter) {
                        Text("All Categories").tag(String?.none)
                        ForEach(Self.categories, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(BucketSortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: hasActiveFilters
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Filter and sort")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add restaurant")
            }
        }
        .sheet(item: $selectedRestaurant) { BucketRestaurantDetailView(restaurant: $0) }
        .sheet(isPresented: $showAddSheet) {
            AddBucketRestaurantSheet(resort: appState.selectedResort.rawValue)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Quick filters

    private var quickFilters: some View {
        // Restaurants have no exact location saved, so "near" is the park you're in
        let here = PassPark.nearest(to: LocationService.shared.userCoordinate, in: waitTimesVM.parksByGroup[appState.selectedResort] ?? [],
                                    resort: appState.selectedResort)
        return ChipRow {
            ChoiceChip(title: "Not Tried", isSelected: visitedFilter == .notVisited) { visitedFilter = visitedFilter == .notVisited ? .all : .notVisited }
            if let here {
                ChoiceChip(title: here.name, symbol: "location.fill", isSelected: place == here.name) { place = place == here.name ? nil : here.name }
            }
            ChoiceChip(title: "In the Parks", isSelected: place == "park") { place = place == "park" ? nil : "park" }
            ChoiceChip(title: "At Hotels", isSelected: place == "hotel") { place = place == "hotel" ? nil : "hotel" }
            ChoiceChip(title: "Tried", isSelected: visitedFilter == .visited) { visitedFilter = visitedFilter == .visited ? .all : .visited }
        }
        .padding(.horizontal, Theme.Space.gutter)
    }
}

private struct BucketRestaurantRow: View {
    let restaurant: BucketRestaurant

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: restaurant.isVisited ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(restaurant.isVisited ? Theme.gain : Color.secondary)
                .font(.title2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(restaurant.name)
                        .font(.headline)
                    if restaurant.isClosed {
                        Text("CLOSED")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.red.opacity(0.15), in: Capsule())
                            .foregroundStyle(.red)
                    }
                    if !restaurant.countsTowardList {
                        Text("Not counted")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    Text(restaurant.park)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(restaurant.category)
                        .font(.caption)
                        .foregroundStyle(categoryColor(restaurant.category))
                }
                if restaurant.isVisited, let date = restaurant.visitDate {
                    Text(date, style: .date)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if restaurant.isVisited, let avg = restaurant.averageRating {
                StarDisplayView(rating: avg)
            }
        }
        .padding(14)
        .background(Theme.card.shadow(.drop(color: .black.opacity(0.05), radius: 5, y: 2)),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func categoryColor(_ category: String) -> Color {
        switch category {
        case "Character Dining": return .blue
        case "Table Service":    return .green
        default:                 return .gray
        }
    }
}

// MARK: - Add Custom Restaurant

private struct AddBucketRestaurantSheet: View {
    let resort: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var saveFailure: SaveFailure?
    @State private var name = ""
    @State private var park = ""
    @State private var category = "Table Service"

    var body: some View {
        NavigationStack {
            Form {
                Section("Restaurant") {
                    TextField("Name", text: $name)
                    TextField("Park or location", text: $park)
                }
                Section {
                    Picker("Category", selection: $category) {
                        ForEach(BucketRestaurantListView.categories, id: \.self) { Text($0) }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("Category")
                } footer: {
                    Text("Added to your \(resort) bucket list.")
                }
            }
            .navigationTitle("Add Restaurant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .saveFailureAlert($saveFailure)
        }
    }

    private func save() {
        let restaurant = BucketRestaurant(
            name: name.trimmingCharacters(in: .whitespaces),
            park: park.trimmingCharacters(in: .whitespaces),
            resort: resort,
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
