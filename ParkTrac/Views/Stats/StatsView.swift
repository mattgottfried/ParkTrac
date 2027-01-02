import SwiftUI
import SwiftData

struct StatsView: View {
    /// Pushed onto another screen's stack
    var embedded = false
    @Environment(AppState.self) private var appState
    @Query(sort: \BucketRestaurant.name) private var allRestaurants: [BucketRestaurant]
    @Query(sort: \HotelStay.hotelName)   private var allHotels: [HotelStay]
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var allRideLogs: [RideLog]
    @Query private var allVisitSavings: [VisitSaving]

    var body: some View {
        let resort = appState.selectedResort
        let stats = StatsFigures(restaurants: allRestaurants, hotels: allHotels,
                                 rideLogs: allRideLogs.filter { !UndoDeleteCenter.shared.isHidden($0) }, resort: resort.rawValue)
        StackUnlessEmbedded(embedded: embedded) {
            LookBackPage(title: "Stats", spacing: 12) {
                hero(stats)
                if !stats.topRides.isEmpty { mostRidden(stats) }
                WaitAccuracyCard()
                restaurants(stats)
                hotels(stats)
                WeatherCardView(resort: resort)
                links(stats, resort: resort)
            }
        }
    }

    // MARK: Cards

    private func hero(_ stats: StatsFigures) -> some View {
        HeroPanel(spacing: 8) {
            LookBackEyebrow("Your park story")
            LookBackCount(value: "\(stats.rideCount)", word: stats.rideCount == 1 ? "ride logged" : "rides logged")
            HStack {
                HeroStat("\(stats.ridesThisYear)", "This year")
                HeroStat("\(stats.visitDays)", stats.visitDays == 1 ? "Visit" : "Visits")
                HeroStat("\(stats.earnedBadgeCount) of \(allBadges.count)", "Badges")
            }
        }
    }

    private func mostRidden(_ stats: StatsFigures) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            CardTitle(title: "Most ridden") { NavigationLink("Ride Counter") { RideCounterView() } }
            ForEach(stats.topRides, id: \.name) { ride in
                HStack(alignment: .firstTextBaseline) {
                    Text(ride.name).type(16).lineLimit(2)
                    Spacer(minLength: 8)
                    Text("\(ride.count)").type(17, .bold, .rounded).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .cardStyle(padding: 14)
    }

    private func restaurants(_ stats: StatsFigures) -> some View {
        NavigationLink { RestaurantKindsPage(counts: stats.restaurantCategories) } label: {
            ProgressCard(title: "Restaurants", count: stats.restaurants,
                         top: stats.topRestaurant.map { topRated($0.name, $0.averageRating) },
                         note: ratings(stats.avgMattRestaurant, stats.avgHeatRestaurant))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows each kind of restaurant")
    }

    private func hotels(_ stats: StatsFigures) -> some View {
        let nights = stats.totalNights > 0 ? LookBackWords.count(stats.totalNights, "night") : nil
        let notes = [nights, ratings(stats.avgMattHotel, stats.avgHeatHotel)].compactMap { $0 }
        return ProgressCard(title: "Hotels", count: stats.hotels,
                            top: stats.topHotel.map { topRated($0.hotelName, $0.averageRating) },
                            note: notes.isEmpty ? nil : notes.joined(separator: ". "))
    }

    private func topRated(_ name: String, _ rating: Double?) -> String {
        "Top rated: \(name)" + (rating.map { ", \(Self.oneDecimal($0))" } ?? "")
    }

    /// "Average rating, Matt 3.7 and Heather 3.9"
    private func ratings(_ one: Double?, _ two: Double?) -> String? {
        let parts = [one.map { "\(appState.raterOneLabel) \(Self.oneDecimal($0))" }, two.map { "\(appState.raterTwoLabel) \(Self.oneDecimal($0))" }].compactMap { $0 }
        return parts.isEmpty ? nil : "Average rating, " + parts.joined(separator: " and ")
    }

    private static func oneDecimal(_ number: Double) -> String { String(format: "%.1f", number) }

    // MARK: Links

    private func links(_ stats: StatsFigures, resort: ParkGroup) -> some View {
        let visits = allVisitSavings.filter { $0.resort == resort.rawValue }.count
        return VStack(alignment: .leading, spacing: 4) {
            CardTitle("More")
            LinkRows {
                NavigationLink { VisitHistoryView() } label: { LinkLine("Visit History", "calendar") }
                NavigationLink { DayRecapListView() } label: { LinkLine("Recaps", "sparkles") }
                NavigationLink { BadgesView() } label: { LinkLine("Badges", "trophy.fill", detail: "\(stats.earnedBadgeCount) of \(allBadges.count) earned") }
                NavigationLink { CrowdCalendarView(resort: resort) } label: { LinkLine("Crowd Calendar", "person.3.fill") }
                NavigationLink { MyDiningView() } label: { LinkLine("My Dining", "fork.knife") }
            }
            LinkRows {
                NavigationLink { TripPlannerView() } label: { LinkLine("Trip Planner", "airplane", detail: TripService.shared.countdownText) }
                NavigationLink { DayPlannerView(embedded: true) } label: { LinkLine("My Day", "checklist") }
                NavigationLink { SpendingView() } label: { LinkLine("Spending", "creditcard.fill") }
                NavigationLink { PassSavingsView() } label: { LinkLine("Pass Savings", "ticket.fill", detail: passDetail(resort)) }
                Button { DeepLinkRouter.shared.open(.log(.visit)) } label: {
                    LinkLine("Log a Visit", "plus.circle.fill", detail: visits == 0 ? nil : "\(visits) so far")
                }
                NavigationLink { PocketToolsView() } label: { LinkLine("Passholder Tools", "wallet.pass.fill", isLast: true) }
            }
        }
        .buttonStyle(.plain)
        .cardStyle(padding: 14)
    }

    private func passDetail(_ resort: ParkGroup) -> String {
        let hasPass: Bool
        switch resort {
        case .disney:    hasPass = appState.disneyPassTier != .none
        case .universal: hasPass = appState.universalPassTier != .none
        case .seaworld:  hasPass = appState.seaworldPassTier != .none
        }
        return hasPass ? "See if your pass has paid for itself" : "Add a pass to start tracking"
    }
}

/// Groups links so neither half is too long for one view builder
private struct LinkRows<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 0) { content } }
}

private struct LinkLine: View {
    let title: String
    let symbol: String
    var detail: String?
    var isLast: Bool

    init(_ title: String, _ symbol: String, detail: String? = nil, isLast: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.isLast = isLast
    }

    var body: some View {
        VStack(spacing: 0) {
            CardRow(symbol: symbol, title: title, detail: detail ?? "").padding(.vertical, 7)
            if !isLast { RowDivider(inset: 48) }
        }
        .contentShape(Rectangle())
    }
}

/// A count, its bar, and the best of them
private struct ProgressCard: View {
    let title: String
    let count: VisitedCount
    let top: String?
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).type(20, .bold, .serif)
                Spacer()
                Text("\(count.visited) of \(count.total)").type(16, .bold, .rounded).monospacedDigit()
            }
            ThinBar(fraction: count.total > 0 ? Double(count.visited) / Double(count.total) : 0)
            if let top { Text(top).type(16).lineLimit(2) }
            if let note { Text(note).type(13.5).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.leading)
        .cardStyle(padding: 14)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Restaurants tried, by kind
private struct RestaurantKindsPage: View {
    let counts: [String: VisitedCount]
    private static let kinds = ["Character Dining", "Table Service", "Quick Service"]

    var body: some View {
        let shown = Self.kinds.filter { counts[$0] != nil }
        LookBackPage(title: "Restaurants") {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title: "Tried so far") { Button("Open Bucket List") { DeepLinkRouter.shared.open(.bucketList) } }
                ForEach(shown, id: \.self) { kind in
                    let count = counts[kind] ?? VisitedCount(visited: 0, total: 0)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(kind).type(16)
                            Spacer()
                            Text("\(count.visited) of \(count.total)").type(16, .bold, .rounded).monospacedDigit()
                        }
                        ThinBar(fraction: count.total > 0 ? Double(count.visited) / Double(count.total) : 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .cardStyle()
        }
    }
}

// MARK: - Figures

/// The numbers on the Stats screen for one resort, worked out together once per redraw. Reading a
/// saved record is slow, and finding each number where it's shown read them all a dozen times over.
private struct StatsFigures {
    let restaurants: VisitedCount
    let restaurantCategories: [String: VisitedCount]
    let avgMattRestaurant: Double?
    let avgHeatRestaurant: Double?
    let topRestaurant: BucketRestaurant?

    let hotels: VisitedCount
    let totalNights: Int
    let avgMattHotel: Double?
    let avgHeatHotel: Double?
    let topHotel: HotelStay?

    let rideCount: Int
    let ridesThisYear: Int
    let visitDays: Int
    let topRides: [(name: String, count: Int)]

    let earnedBadgeCount: Int

    init(restaurants allRestaurants: [BucketRestaurant], hotels allHotels: [HotelStay],
         rideLogs allRideLogs: [RideLog], resort: String) {
        let counted = allRestaurants.filter(\.countsTowardList)
        let here = counted.filter { $0.resort == resort }
        let visited = here.filter(\.isVisited)
        restaurants = VisitedCount(visited: visited.count, total: here.count)
        restaurantCategories = VisitedCount.byGroup(here, group: \.category, isVisited: \.isVisited)
        avgMattRestaurant = Self.average(visited.map(\.mattRating))
        avgHeatRestaurant = Self.average(visited.map(\.wifeRating))
        topRestaurant = Self.top(visited, by: \.averageRating)

        let hotelsHere = allHotels.filter { $0.resort == resort }
        let stayed = hotelsHere.filter(\.isVisited)
        hotels = VisitedCount(visited: stayed.count, total: hotelsHere.count)
        totalNights = stayed.compactMap(\.nightsStayed).reduce(0, +)
        avgMattHotel = Self.average(stayed.map { Double($0.mattRating) })
        avgHeatHotel = Self.average(stayed.map { Double($0.wifeRating) })
        topHotel = Self.top(stayed, by: \.averageRating)

        let calendar = Calendar.current
        let logs = allRideLogs.filter { $0.resort == resort }
        let dates = logs.map(\.riddenAt)
        let startOfYear = calendar.dateInterval(of: .year, for: .now)?.start ?? .now
        rideCount = logs.count
        ridesThisYear = dates.filter { $0 >= startOfYear }.count
        visitDays = Set(dates.map { calendar.startOfDay(for: $0) }).count
        topRides = Dictionary(logs.map { ($0.officialName, 1) }, uniquingKeysWith: +)
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }   // ties: A to Z
            .prefix(3)
            .map { (name: $0.key, count: $0.value) }

        // Each badge checks the whole history, so ask each one once
        earnedBadgeCount = allBadges.filter { $0.isEarned(counted, allHotels, allRideLogs) }.count
    }

    /// Average of the ratings given; 0 means not rated.
    private static func average(_ ratings: [Double]) -> Double? {
        let rated = ratings.filter { $0 > 0 }
        return rated.isEmpty ? nil : rated.reduce(0, +) / Double(rated.count)
    }

    private static func top<T>(_ items: [T], by rating: (T) -> Double?) -> T? {
        items.compactMap { item in rating(item).map { (item: item, rating: $0) } }
            .filter { $0.rating > 0 }
            .max { $0.rating < $1.rating }?.item
    }
}
