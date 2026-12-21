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
    @Environment(AppState.self) private var appState
    @State private var selectedTab: BucketTab = .restaurants
    @Query private var restaurants: [BucketRestaurant]
    @Query private var hotels: [HotelStay]
    @Query private var characters: [CharacterMeet]

    private var resort: String { appState.selectedResort.rawValue }

    /// Navy hero: how much of this resort's bucket list is checked off, per category.
    private var bucketHero: some View {
        let r = restaurants.filter { $0.resort == resort }
        let h = hotels.filter { $0.resort == resort }
        let c = characters.filter { $0.resort == resort }
        let done = r.filter(\.isVisited).count + h.filter(\.isVisited).count + c.filter(\.isMet).count
        let total = r.count + h.count + c.count
        let percent = total == 0 ? 0 : Int((Double(done) / Double(total) * 100).rounded())
        return HeroCard(
            eyebrow: appState.selectedResort.shortName,
            title: "Bucket List",
            figure: "\(percent)%",
            figureCaption: "checked off",
            pills: [
                HeroPill(value: "\(r.filter(\.isVisited).count)/\(r.count)", label: "Dining"),
                HeroPill(value: "\(h.filter(\.isVisited).count)/\(h.count)", label: "Hotels"),
                HeroPill(value: "\(c.filter(\.isMet).count)/\(c.count)", label: "Characters"),
            ]
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                bucketHero
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.top, 4)

                Picker("Category", selection: $selectedTab) {
                    ForEach(BucketTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, 12)

                switch selectedTab {
                case .restaurants:
                    BucketRestaurantListView()
                case .hotels:
                    HotelListView()
                case .characters:
                    CharacterMeetListView()
                }
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Bucket List")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
