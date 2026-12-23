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

struct BucketListView: View {
    @State private var selectedTab: BucketTab = .restaurants

    var body: some View {
        NavigationStack {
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
        let r = restaurants.filter { $0.resort == resort }
        let h = hotels.filter { $0.resort == resort }
        let c = characters.filter { $0.resort == resort }
        let done = r.filter(\.isVisited).count + h.filter(\.isVisited).count + c.filter(\.isMet).count
        let total = r.count + h.count + c.count
        let percent = total == 0 ? 0 : Int((Double(done) / Double(total) * 100).rounded())
        return HeroCard(
            eyebrow: appState.selectedResort.shortName,
            title: "\(percent)% checked off",
            pills: [
                HeroPill(value: "\(r.filter(\.isVisited).count)/\(r.count)", label: "Dining"),
                HeroPill(value: "\(h.filter(\.isVisited).count)/\(h.count)", label: "Hotels"),
                HeroPill(value: "\(c.filter(\.isMet).count)/\(c.count)", label: "Characters"),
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
