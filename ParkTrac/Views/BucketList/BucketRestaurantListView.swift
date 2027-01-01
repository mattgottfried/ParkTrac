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
        visitedFilter != .all || categoryFilter != nil || sortOrder != .name
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resortRestaurants = resortRestaurants
        let filtered = filtered(resortRestaurants)
        List {
            BucketListHeader(selectedTab: $selectedTab)

            statsStrip(resortRestaurants)
                .padding(.bottom, 8)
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
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .canvasBackground()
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

    // MARK: - Stats strip

    private func statsStrip(_ restaurants: [BucketRestaurant]) -> some View {
        let counts = VisitedCount.byGroup(restaurants.filter(\.countsTowardList), group: \.category, isVisited: \.isVisited)
        let cards: [(category: String, color: Color)] = [
            ("Table Service", .green), ("Quick Service", .orange), ("Character Dining", .blue),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(cards, id: \.category) { card in
                    let count = counts[card.category] ?? VisitedCount()
                    statCard(label: card.category, visited: count.visited, total: count.total, color: card.color)
                }
            }
            .padding(.horizontal)
        }
    }

    private func statCard(label: String, visited: Int, total: Int, color: Color) -> some View {
        let pct = total > 0 ? Int((Double(visited) / Double(total) * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("\(visited) / \(total)")
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text("\(pct)%")
                .font(.caption2)
                .foregroundStyle(color.opacity(0.8))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct BucketRestaurantRow: View {
    let restaurant: BucketRestaurant

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: restaurant.isVisited ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(restaurant.isVisited ? Color.green : Color.secondary)
                .font(.title3)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(restaurant.name)
                        .font(.subheadline.weight(.medium))
                        .strikethrough(restaurant.isVisited, color: .secondary)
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
        .padding(.vertical, 4)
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
