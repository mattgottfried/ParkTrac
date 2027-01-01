import SwiftUI
import SwiftData

enum BucketTab: String, CaseIterable {
    case restaurants = "Restaurants"
    case hotels = "Hotels"
    case characters = "Characters"
}

/// Shared filter/sort options for the restaurant and hotel checklists
enum BucketVisitedFilter: String, CaseIterable {
    case all = "All"
    case visited = "Visited"
    case notVisited = "Not Visited"
}

enum BucketSortOrder: String, CaseIterable {
    case name = "Name"
    case rating = "Rating"
    case dateVisited = "Date Visited"
}

/// How many of a group are checked off, counted in one pass. Reading a saved record is slow, so
/// the lists read each one as few times as they can (pure, unit tested).
struct VisitedCount: Equatable {
    var visited = 0
    var total = 0

    static func of<T>(_ items: [T], isVisited: (T) -> Bool) -> VisitedCount {
        byGroup(items, group: { _ in "" }, isVisited: isVisited)[""] ?? VisitedCount()
    }

    static func byGroup<T>(_ items: [T], group: (T) -> String, isVisited: (T) -> Bool) -> [String: VisitedCount] {
        var counts: [String: VisitedCount] = [:]
        for item in items {
            counts[group(item), default: VisitedCount()].total += 1
            if isVisited(item) { counts[group(item)]?.visited += 1 }
        }
        return counts
    }
}

extension Array {
    /// Sorted by a value read once per element, instead of twice per comparison.
    func sorted<Key>(byKey key: (Element) -> Key, _ inOrder: (Key, Key) -> Bool) -> [Element] {
        map { (key: key($0), element: $0) }.sorted { inOrder($0.key, $1.key) }.map(\.element)
    }
}

struct BucketListView: View {
    /// Pushed onto another screen's stack
    var embedded = false
    @State private var selectedTab: BucketTab = .restaurants

    var body: some View {
        StackUnlessEmbedded(embedded: embedded) {
            // Each list draws `BucketListHeader` as its first row, so the header scrolls away
            // with the content and the list gets the whole screen.
            Group {
                switch selectedTab {
                case .restaurants:
                    BucketRestaurantListView(selectedTab: $selectedTab)
                case .hotels:
                    HotelListView(selectedTab: $selectedTab)
                case .characters:
                    CharacterMeetListView(selectedTab: $selectedTab)
                }
            }
            .navigationTitle("Bucket List")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// First row of every Bucket List checklist: a compact navy hero (how much of this resort's
/// list is checked off, per category) and the category picker.
struct BucketListHeader: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query private var restaurants: [BucketRestaurant]
    @Query private var hotels: [HotelStay]
    @Query private var characters: [CharacterMeet]

    private var resort: String { appState.selectedResort.rawValue }

    private var hero: some View {
        let resort = resort
        let r = VisitedCount.of(restaurants.filter { $0.resort == resort && $0.countsTowardList }, isVisited: \.isVisited)
        let h = VisitedCount.of(hotels.filter { $0.resort == resort }, isVisited: \.isVisited)
        let c = VisitedCount.of(characters.filter { $0.resort == resort }, isVisited: \.isMet)
        let done = r.visited + h.visited + c.visited
        let total = r.total + h.total + c.total
        let percent = total == 0 ? 0 : Int((Double(done) / Double(total) * 100).rounded())
        return HeroCard(
            eyebrow: appState.selectedResort.shortName,
            title: "\(percent)% checked off",
            pills: [
                HeroPill(value: "\(r.visited)/\(r.total)", label: "Dining"),
                HeroPill(value: "\(h.visited)/\(h.total)", label: "Hotels"),
                HeroPill(value: "\(c.visited)/\(c.total)", label: "Characters"),
            ]
        )
    }

    var body: some View {
        VStack(spacing: 12) {
            hero
            Picker("Category", selection: $selectedTab) {
                ForEach(BucketTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .bucketHeaderRow()
    }
}

extension View {
    /// A full-width list row with no separator or background, for headers and empty states.
    func bucketHeaderRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
