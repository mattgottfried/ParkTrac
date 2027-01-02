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
            .onChange(of: DeepLinkRouter.shared.rateMeal, initial: true) { _, meal in if meal != nil { selectedTab = .restaurants } }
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
        switch selectedTab {
        case .restaurants:
            let mine = restaurants.filter { $0.resort == resort && $0.countsTowardList }
            let places = VisitedCount.byGroup(mine, group: { BucketPlace.of($0.park).rawValue }, isVisited: \.isVisited)
            let parks = places[BucketPlace.park.rawValue] ?? VisitedCount()
            let hotels = places[BucketPlace.hotel.rawValue] ?? VisitedCount()
            let year = Calendar.current.component(.year, from: .now)
            let recent = mine.filter { $0.isVisited && $0.visitDate.map { Calendar.current.component(.year, from: $0) == year } ?? false }.count
            return BucketHero(title: "Restaurants Tried", count: VisitedCount.of(mine, isVisited: \.isVisited), tiles: [
                HeroPill(value: "\(parks.visited)/\(parks.total)", label: "In the parks"),
                HeroPill(value: "\(hotels.visited)/\(hotels.total)", label: "At hotels"),
                HeroPill(value: "\(recent)", label: "This year"),
            ])
        case .hotels:
            return BucketHero(title: "Hotels Stayed At", count: VisitedCount.of(hotels.filter { $0.resort == resort }, isVisited: \.isVisited))
        case .characters:
            return BucketHero(title: "Characters Met", count: VisitedCount.of(characters.filter { $0.resort == resort }, isVisited: \.isMet))
        }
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

/// Where a restaurant is. Parks and the shopping districts are known; everything else is a hotel.
enum BucketPlace: String {
    case park, hotel, other

    static func of(_ place: String) -> BucketPlace {
        if parks.contains(place) { return .park }
        return others.contains(place) || place.isEmpty ? .other : .hotel
    }

    private static let parks = Set(ParkGroup.allCases.flatMap { PassPark.parks(at: $0).map(\.name) })
    private static let others: Set<String> = ["Disney Springs", "CityWalk", "BoardWalk", "ESPN Wide World of Sports"]
}

/// How many you've done, out of how many there are
private struct BucketHero: View {
    let title: String
    let count: VisitedCount
    var tiles: [HeroPill] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.gold)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(count.visited)").font(Theme.figure(48)).monospacedDigit().contentTransition(.numericText())
                Text("of \(count.total)").font(.title3.weight(.medium)).opacity(0.72)
            }
            RecoveryBar(recovered: count.total == 0 ? 0 : Double(count.visited) / Double(count.total),
                        track: .white.opacity(0.16), fill: Theme.gold, spokenLabel: "Done so far")
            if !tiles.isEmpty {
                HStack(spacing: 8) {
                    ForEach(tiles) { tile in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tile.value).font(Theme.figure(17)).monospacedDigit()
                            Text(tile.label).font(.caption).opacity(0.72)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HeroBackground())
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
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
