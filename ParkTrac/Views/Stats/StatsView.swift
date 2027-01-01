import SwiftUI
import SwiftData

struct StatsView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \BucketRestaurant.name) private var allRestaurants: [BucketRestaurant]
    @Query(sort: \HotelStay.hotelName)   private var allHotels: [HotelStay]
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var allRideLogs: [RideLog]
    @Query private var allVisitSavings: [VisitSaving]

    private var resort: String { appState.selectedResort.rawValue }

    // MARK: - Body

    var body: some View {
        let stats = StatsFigures(restaurants: allRestaurants, hotels: allHotels, rideLogs: allRideLogs, resort: resort)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {

                    statsHero(stats)

                    // My Dining log (moved from tab bar) + trip countdown / checklist
                    HStack(spacing: 12) {
                        NavigationLink(destination: MyDiningView()) {
                            linkCard(title: "My Dining Log", detail: "Reservations & meals",
                                     systemImage: "fork.knife", tint: .orange)
                        }
                        NavigationLink(destination: TripPlannerView()) {
                            linkCard(title: "Trip Planner", detail: TripService.shared.countdownText ?? "Dates & checklist",
                                     systemImage: "airplane", tint: Theme.upcoming)
                        }
                    }
                    .buttonStyle(.jelly(ripple: Theme.accent, radius: Theme.Radius.medium + 2))

                    NavigationLink(destination: PocketToolsView()) {
                        linkCard(title: "Passholder Tools", detail: "Wallet, calendar, discounts, search & records",
                                 systemImage: "creditcard.fill", tint: Theme.accent)
                    }
                    .buttonStyle(.jelly(ripple: Theme.accent, radius: Theme.Radius.medium + 2))

                    // Restaurants card
                    statsCard(title: "Restaurants", systemImage: "fork.knife", color: .orange) {
                        BucketProgressView(
                            visited: stats.restaurants.visited,
                            total: stats.restaurants.total,
                            label: "Visited",
                            color: .orange
                        )
                        .padding(.horizontal, -4)
                        categoryRow(stats.restaurantCategories)
                        Divider()
                        if stats.avgMattRestaurant != nil || stats.avgHeatRestaurant != nil {
                            ratingsRow(matt: stats.avgMattRestaurant, heat: stats.avgHeatRestaurant)
                            Divider()
                        }
                        if let top = stats.topRestaurant {
                            topItemRow(label: "Top Rated", name: top.name, rating: top.averageRating)
                        }
                    }

                    // Hotels card
                    statsCard(title: "Hotels", systemImage: "bed.double.fill", color: .purple) {
                        BucketProgressView(
                            visited: stats.hotels.visited,
                            total: stats.hotels.total,
                            label: "Stayed",
                            color: .purple
                        )
                        .padding(.horizontal, -4)
                        if stats.totalNights > 0 {
                            HStack {
                                Label("\(stats.totalNights) total nights", systemImage: "moon.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            Divider()
                        }
                        if stats.avgMattHotel != nil || stats.avgHeatHotel != nil {
                            ratingsRow(matt: stats.avgMattHotel, heat: stats.avgHeatHotel)
                            Divider()
                        }
                        if let top = stats.topHotel {
                            topItemRow(label: "Top Rated", name: top.hotelName, rating: top.averageRating)
                        }
                    }

                    // Rides card
                    if stats.rideCount > 0 {
                        statsCard(title: "Rides", systemImage: "figure.jumprope", color: .teal) {
                            HStack(spacing: 16) {
                                rideStatChip(value: "\(stats.rideCount)", label: "All Time", color: .teal)
                                rideStatChip(value: "\(stats.ridesThisYear)", label: "This Year", color: .blue)
                                rideStatChip(value: "\(stats.visitDays)", label: "Visits", color: .green)
                            }

                            if !stats.topRides.isEmpty {
                                Divider()
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Most Ridden")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    ForEach(stats.topRides, id: \.name) { ride in
                                        HStack {
                                            Text(ride.name).font(.caption).lineLimit(1)
                                            Spacer()
                                            Text("×\(ride.count)")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.teal)
                                        }
                                    }
                                }
                            }

                            Divider()
                            HStack {
                                NavigationLink("Ride Counter") { RideCounterView() }
                                    .font(.caption.weight(.medium))
                                Text("·").foregroundStyle(.secondary)
                                NavigationLink("Visit History") { VisitHistoryView() }
                                    .font(.caption.weight(.medium))
                                Text("·").foregroundStyle(.secondary)
                                NavigationLink("Recaps") { DayRecapListView() }
                                    .font(.caption.weight(.medium))
                                Text("·").foregroundStyle(.secondary)
                                NavigationLink("My Day") { DayPlannerView(embedded: true) }
                                    .font(.caption.weight(.medium))
                                Spacer()
                            }
                            .foregroundStyle(.teal)
                        }
                    }

                    // Wait Accuracy card
                    WaitAccuracyCard()
                        .riseIn()

                    // Weather card
                    WeatherCardView(resort: appState.selectedResort)
                        .riseIn()

                    // Spending card
                    spendingCard

                    // Annual-pass savings
                    passSavingsCard

                    CrowdCalendarCard(resort: appState.selectedResort)
                        .riseIn()

                    // Badges teaser
                    badgesTeaser(stats)
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 8)
                .padding(.bottom, Theme.Space.section)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Stats")
            // Opened by thrilltrack://dining (e.g. the dining Live Activity)
            .navigationDestination(isPresented: Binding(
                get: { DeepLinkRouter.shared.showDining },
                set: { DeepLinkRouter.shared.showDining = $0 }
            )) {
                MyDiningView()
            }
            .navigationBarTitleDisplayMode(.large)
        }
    }

    // MARK: - Sub-views

    /// Navy hero: lifetime rides at this resort, a way into the Ride Counter, and the year at a glance.
    private func statsHero(_ stats: StatsFigures) -> some View {
        HeroCard(
            eyebrow: appState.selectedResort.shortName,
            title: "Your Park Story",
            figure: "\(stats.rideCount)",
            figureCaption: stats.rideCount == 1 ? "ride logged" : "rides logged",
            pills: [
                HeroPill(value: "\(stats.ridesThisYear)", label: "This Year"),
                HeroPill(value: "\(stats.visitDays)", label: "Visits"),
                HeroPill(value: "\(stats.earnedBadgeCount)/\(allBadges.count)", label: "Badges"),
            ]
        ) {
            NavigationLink { RideCounterView() } label: {
                HeroButtonLabel(title: "Ride Counter", systemImage: "figure.jumprope")
            }
            .buttonStyle(.jelly(ripple: .white, radius: 14))
        }
    }

    private func linkCard(title: String, detail: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(symbol: systemImage, tint: tint, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.display(17))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .cardStyle(padding: 14, radius: Theme.Radius.medium + 2)
    }

    private func statsCard<Content: View>(
        title: String,
        systemImage: String,
        color: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: systemImage, tint: color, size: 30)
                Text(title).font(Theme.display(20))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .cardStyle()
        .riseIn()
    }

    private func categoryRow(_ counts: [String: VisitedCount]) -> some View {
        let categories: [(String, Color)] = [
            ("Character Dining", .purple),
            ("Table Service", .green),
            ("Quick Service", .orange),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.0) { name, color in
                    if let count = counts[name] {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("\(count.visited) / \(count.total)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(color)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func ratingsRow(matt: Double?, heat: Double?) -> some View {
        HStack(spacing: 16) {
            if let m = matt { ratingChip(label: appState.raterOneLabel, rating: m) }
            if let h = heat { ratingChip(label: appState.raterTwoLabel, rating: h) }
            Spacer()
        }
    }

    private func ratingChip(label: String, rating: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                StarDisplayView(rating: rating)
                Text(String(format: "%.1f", rating))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func topItemRow(label: String, name: String, rating: Double?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            Spacer()
            if let r = rating { StarDisplayView(rating: r) }
        }
    }

    private func rideStatChip(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(Theme.figure(22))
                .foregroundStyle(color)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
    }

    private var spendingCard: some View {
        statsCard(title: "Spending", systemImage: "dollarsign.circle.fill", color: .green) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Track food, merch & Lightning Lane spending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                NavigationLink("Open") { SpendingView() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
    }

    private var hasAnyPass: Bool {
        appState.disneyPassTier != .none || appState.universalPassTier != .none || appState.seaworldPassTier != .none
    }

    private var visitSavingCount: Int {
        allVisitSavings.filter { $0.resort == resort }.count
    }

    private var passSavingsCard: some View {
        let visitSavingCount = visitSavingCount
        return statsCard(title: "Pass Savings", systemImage: "ticket.fill", color: .mint) {
            VStack(alignment: .leading, spacing: 10) {
                Text(hasAnyPass
                    ? "See if your annual pass has paid for itself yet"
                    : "Set up a pass in Settings to start tracking")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                NavigationLink {
                    PassSavingsView()
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill")
                        Text(visitSavingCount == 0 ? "Log Your First Visit" : "Log a Visit (\(visitSavingCount) so far)")
                            .fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(LinearGradient(colors: [Color.mint, Theme.teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.jelly(ripple: .white, radius: 14))
            }
        }
    }

    private func badgesTeaser(_ stats: StatsFigures) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconBadge(symbol: "trophy.fill", tint: Theme.accent, size: 30)
                Text("Badges").font(Theme.display(20))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink("See All") { BadgesView() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }

            Text("\(stats.earnedBadgeCount) of \(allBadges.count) earned")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !stats.nextBadges.isEmpty {
                Text("Next to earn")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(stats.nextBadges) { badge in
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(Color(.systemFill))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: badge.systemImage)
                                        .font(.title3)
                                        .foregroundStyle(.secondary.opacity(0.5))
                                }
                                Text(badge.title)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 64)
                            }
                            .carousel3D()
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
        .cardStyle()
        .riseIn()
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
    let nextBadges: [BadgeDefinition]

    init(restaurants allRestaurants: [BucketRestaurant], hotels allHotels: [HotelStay],
         rideLogs allRideLogs: [RideLog], resort: String) {
        let here = allRestaurants.filter { $0.resort == resort }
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
        topRides = Dictionary(logs.map { ($0.rideName, 1) }, uniquingKeysWith: +)
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }   // ties: A to Z
            .prefix(5)
            .map { (name: $0.key, count: $0.value) }

        // Each badge checks the whole history, so ask each one once
        let locked = allBadges.filter { !$0.isEarned(allRestaurants, allHotels, allRideLogs) }
        earnedBadgeCount = allBadges.count - locked.count
        nextBadges = Array(locked.prefix(4))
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
