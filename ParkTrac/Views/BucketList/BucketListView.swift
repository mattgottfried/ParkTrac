import SwiftUI
import SwiftData

enum BucketTab: String, CaseIterable {
    case restaurants = "Restaurants"
    case hotels = "Hotels"
    case characters = "Characters"
}

/// Shared filter/sort options for the checklists
enum BucketVisitedFilter: CaseIterable {
    case all, visited, notVisited

    /// "Not Tried", with the list's own word
    func title(_ done: String) -> String {
        switch self {
        case .all:        return "All"
        case .visited:    return done
        case .notVisited: return "Not \(done)"
        }
    }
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

/// Each list brings its own title row (the buttons differ) and scrolls its navy card away.
struct BucketListView: View {
    /// Pushed onto another screen's stack
    var embedded = false
    @State private var selectedTab: BucketTab = .restaurants

    var body: some View {
        StackUnlessEmbedded(embedded: embedded) {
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
            .onChange(of: DeepLinkRouter.shared.rateMeal, initial: true) { _, meal in if meal != nil { selectedTab = .restaurants } }
        }
    }
}

/// Where a restaurant is. Parks and the shopping districts are known; everything else is a hotel.
enum BucketPlace: String {
    case park, hotel, other

    static func of(_ place: String) -> BucketPlace {
        if parks.contains(place) { return .park }
        return others.contains(place) || place.isEmpty ? .other : .hotel
    }

    private static let parks = Set(ParkGroup.allCases.flatMap { PassPark.parks(at: $0).map(\.name) })
    private static let others: Set<String> = ["Disney Springs", "CityWalk", "BoardWalk", "ESPN Wide World of Sports"]

    /// "Universal Studios" for a chip or a column. Only for showing: records keep the full name.
    static func shortName(_ park: String) -> String {
        for ending in [" Florida", " Orlando"] where park.hasSuffix(ending) { return String(park.dropLast(ending.count)) }
        return park
    }

    /// The parks offered when adding something; anywhere else is typed
    static func mainParks(at resort: ParkGroup) -> [String] {
        let parks = PassPark.parks(at: resort).map(\.name)
        return resort == .disney ? parks.filter { $0 != "Blizzard Beach" && $0 != "Typhoon Lagoon" } : parks
    }

    /// A typed place under the name the list already knows it by, so "epcot" counts as a park
    static func known(_ typed: String) -> String {
        let name = BucketText.trimmed(typed)
        return parks.union(others).first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }
}
