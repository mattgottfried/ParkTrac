import SwiftUI
import SwiftData

struct VisitHistoryView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var allLogs: [RideLog]
    @Query private var allPurchases: [PurchaseLog]
    /// Years you opened or closed; the newest is open until you close it
    @State private var toggledYears: Set<Int> = []
    @State private var showsNewRides = false

    var body: some View {
        let resort = appState.selectedResort
        let logs = allLogs.filter { $0.resort == resort.rawValue && !UndoDeleteCenter.shared.isHidden($0) }
        let figures = VisitFigures(logs: logs, resort: resort.rawValue)
        LookBackPage(title: "Visit History", spacing: 12) {
            if figures.days.isEmpty {
                LookBackEmpty(symbol: "calendar", title: "No visits yet", detail: "Log rides with Rode It and your visits show here.",
                              button: "Open the Map") { DeepLinkRouter.shared.open(.waitTimes) }
            } else {
                totals(figures)
                tripCard(figures, resort: resort)
                if let newest = figures.years.first {
                    VStack(alignment: .leading, spacing: 9) { year(newest, isNewest: true) }.cardStyle(padding: 14)
                }
                let older = Array(figures.years.dropFirst())
                if !older.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(older, id: \.year) { section in
                            year(section, isNewest: false)
                            if section.year != older.last?.year { RowDivider() }
                        }
                    }
                    .cardStyle(padding: 14)
                }
            }
        }
        .task { await CrowdHistoryService.shared.refreshIfNeeded(resort: resort) }
    }

    // MARK: Totals

    private func totals(_ figures: VisitFigures) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                LookBackFigure(value: "\(figures.days.count)", label: figures.days.count == 1 ? "Visit" : "Visits")
                LookBackFigure(value: String(format: "%.1f", figures.ridesPerVisit), label: "Rides a visit")
                if figures.yearsRunning >= 2 {
                    LookBackFigure(value: "\(figures.yearsRunning)", label: "Years running")
                } else {
                    LookBackFigure(value: "\(figures.rideCount)", label: figures.rideCount == 1 ? "Ride" : "Rides")
                }
            }
            if let visited = figures.mostVisitedPark, let ridden = figures.mostRiddenPark {
                RowDivider()
                if visited.name == ridden.name {
                    LookBackFact(symbol: "star.fill", text: "Favorite park: \(visited.name), \(LookBackWords.count(visited.count, "visit")), \(LookBackWords.count(ridden.count, "ride"))")
                } else {
                    LookBackFact(symbol: "star.fill", text: "Most visits: \(visited.name), \(LookBackWords.count(visited.count, "visit"))")
                    LookBackFact(symbol: "map.fill", text: "Most rides: \(ridden.name), \(LookBackWords.count(ridden.count, "ride"))")
                }
            }
        }
        .cardStyle(padding: 14)
    }

    // MARK: This trip

    @ViewBuilder private func tripCard(_ figures: VisitFigures, resort: ParkGroup) -> some View {
        let trips = figures.trips
        if let comparison = figures.comparison, let trip = trips.last, trips.count >= 2, trip.dayCount > 0 {
            let lastTotal = trips[trips.count - 2].totalRides
            VStack(alignment: .leading, spacing: 10) {
                CardTitle("This trip so far")
                LookBackCount(value: "\(comparison.currentRides)",
                              word: "\(comparison.currentRides == 1 ? "ride" : "rides") in \(LookBackWords.count(trip.dayCount, "day"))", size: 32)
                if TripRecord.hasBeatLastTrip(currentRides: trip.totalRides, previousTripTotalRides: lastTotal) {
                    LookBackFact(symbol: "trophy.fill", text: "Already past last trip's total of \(lastTotal)")
                } else {
                    let isAhead = comparison.rideDifference >= 0
                    LookBackFact(symbol: isAhead ? "arrow.up.right" : "arrow.down.right",
                                 text: "\(LookBackWords.count(comparison.priorRidesByThisPoint, "ride")) by this point last trip",
                                 tint: isAhead ? Theme.gain : Theme.accentText)
                }
                if let best = TripHighlight.bestDay(trip: trip) {
                    LookBackFact(symbol: "calendar", text: "Best day: \(LookBackWords.long(best.date)), \(LookBackWords.count(best.rideCount, "ride"))")
                }
                if let spend = spendComparison(trips, resort: resort) {
                    let isLess = spend.perDayDifference <= 0
                    LookBackFact(symbol: isLess ? "arrow.down.right" : "arrow.up.right",
                                 text: "Spending \(money(spend.currentPerDay, resort)) a day, last trip \(money(spend.previousPerDay, resort))",
                                 tint: isLess ? Theme.gain : Theme.accentText)
                }
                if let quietest = quietestTrip(trips, resort: resort) {
                    LookBackFact(symbol: "leaf.fill",
                                 text: quietest.tripsCompared == 1 ? "Quieter than your last trip" : "Your quietest trip yet, out of \(quietest.tripsCompared + 1)",
                                 tint: Theme.gain)
                }
                newRides(comparison.newRideNames)
            }
            .cardStyle(padding: 14)
        }
    }

    @ViewBuilder private func newRides(_ names: [String]) -> some View {
        if let first = names.first {
            if names.count == 1 {
                LookBackFact(symbol: "sparkles", text: "New this trip: \(first)")
            } else {
                Button { withAnimation(.snappy) { showsNewRides.toggle() } } label: {
                    LookBackFact(symbol: "sparkles", text: showsNewRides ? "New this trip: \(names.joined(separator: ", "))"
                                                                        : "New this trip: \(first) and \(names.count - 1) more")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10).contentShape(Rectangle()).padding(.vertical, -10)
                }
                .buttonStyle(.plain)
                .accessibilityHint(showsNewRides ? "Shows fewer" : "Shows every name")
            }
        }
    }

    private func spendComparison(_ trips: [VisitTrip], resort: ParkGroup) -> SpendComparison? {
        let purchases = allPurchases
            .filter { $0.resort == resort.rawValue }
            .map { (amount: $0.amount, date: $0.date) }
        return SpendPaceComparer.compare(trips: trips, purchases: purchases)
    }

    /// Whether this trip is the quietest one yet, vs. every past trip.
    private func quietestTrip(_ trips: [VisitTrip], resort: ParkGroup) -> QuietestTripResult? {
        guard let data = CrowdHistoryService.shared.days(for: resort) else { return nil }
        return QuietestTrip.compare(trips: trips) { CrowdHistory.level(for: $0, resort: resort, data: data) }
    }

    private func money(_ amount: Double, _ resort: ParkGroup) -> String { amount.formatted(.currency(code: resort.currencyCode)) }

    // MARK: Years

    @ViewBuilder private func year(_ section: VisitFigures.Year, isNewest: Bool) -> some View {
        let isOpen = isNewest != toggledYears.contains(section.year)
        Button {
            withAnimation(.snappy) { toggledYears.formSymmetricDifference([section.year]) }
        } label: {
            HStack {
                Text(String(section.year)).type(20, .bold, .serif)
                Spacer()
                Text(LookBackWords.count(section.visits.count, "visit")).type(15).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 16)
            }
            .frame(minHeight: 32)
            .padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isOpen ? "Open" : "Closed")
        if isOpen {
            ForEach(section.visits) { visit in
                NavigationLink { VisitDayDetailView(visit: visit) } label: {
                    LookBackDayRow(title: title(visit.id), parks: visit.parks.joined(separator: ", "), count: LookBackWords.count(visit.totalRides, "ride"))
                }
                .buttonStyle(.plain)
                if visit.id != section.visits.last?.id { RowDivider() }
            }
        }
    }

    /// The year is already the heading above it
    private func title(_ date: Date) -> String {
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? LookBackWords.day(date) : LookBackWords.long(date)
    }
}

/// Every figure on Visit History, worked out together once per redraw
private struct VisitFigures {
    struct Year {
        let year: Int
        let visits: [VisitDay]
    }

    /// Newest first
    let days: [VisitDay]
    let years: [Year]
    let rideCount: Int
    let ridesPerVisit: Double
    let mostVisitedPark: (name: String, count: Int)?
    let mostRiddenPark: (name: String, count: Int)?
    let yearsRunning: Int
    /// Inferred from the dates logged: no explicit trip boundary exists. Oldest first.
    let trips: [VisitTrip]
    let comparison: TripComparison?

    init(logs: [RideLog], resort: String) {
        let calendar = Calendar.current
        days = Dictionary(grouping: logs) { calendar.startOfDay(for: $0.riddenAt) }
            .map { VisitDay(id: $0.key, resort: resort, entries: $0.value) }
            .sorted { $0.id > $1.id }
        years = Dictionary(grouping: days) { calendar.component(.year, from: $0.id) }
            .map { Year(year: $0.key, visits: $0.value) }
            .sorted { $0.year > $1.year }
        rideCount = logs.count
        ridesPerVisit = days.isEmpty ? 0 : Double(logs.count) / Double(days.count)
        mostVisitedPark = MostRiddenRide.pick(counts: Dictionary(days.flatMap(\.parks).map { ($0, 1) }, uniquingKeysWith: +))
        mostRiddenPark = MostRiddenRide.pick(counts: Dictionary(logs.map { ($0.parkName, 1) }, uniquingKeysWith: +))
        yearsRunning = AnnualStreak.count(years: Set(years.map(\.year)))
        trips = VisitTripGrouper.group(days)
        comparison = VisitTripGrouper.compareLatestToPrevious(trips)
    }
}

// MARK: - One day

struct VisitDayDetailView: View {
    let visit: VisitDay

    @Environment(\.modelContext) private var context
    @State private var fullScreenPhoto: UIImage?
    @State private var showsRecap = false

    private var resort: ParkGroup? { ParkGroup(rawValue: visit.resort) }

    private var entriesByPark: [(park: String, logs: [RideLog])] {
        // Deleted IDs stay hidden for the session, so this snapshot never touches a deleted model
        let logs = visit.entries.filter { !UndoDeleteCenter.shared.isHidden($0) }
        return Dictionary(grouping: logs, by: \.parkName)
            .map { (park: $0.key, logs: $0.value.sorted { $0.riddenAt < $1.riddenAt }) }
            .sorted { $0.park < $1.park }
    }

    var body: some View {
        let parks = entriesByPark
        List {
            Section { figures(parks) }
            if parks.isEmpty {
                Section {
                    CardRow(symbol: "ticket", title: "No rides left", detail: "Every ride from this visit has been removed.") { EmptyView() }
                }
            }
            ForEach(parks, id: \.park) { group in
                Section {
                    CardTitle(group.park).listRowSeparator(.hidden)
                    ForEach(group.logs) { log in
                        VisitRideRow(time: LookBackWords.time(log.riddenAt), name: log.rideName, notes: log.notes,
                                     wait: log.waitMinutes, photo: log.photoData) { fullScreenPhoto = $0 }
                            .swipeActions { Button("Delete", role: .destructive) { delete(log) } }
                    }
                }
            }
            if resort != nil {
                Section {
                    Button { showsRecap = true } label: {
                        CardRow(symbol: "sparkles", title: "Recap of this day", detail: "Time in line, spending, and a card to share")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .cardList()
        .pageTitle(visit.id.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))
        .navigationDestination(isPresented: $showsRecap) {
            if let resort { DayRecapView(date: visit.id, resort: resort) }
        }
        .task { if let resort { await HistoricalWeatherService.shared.fetchIfNeeded(for: visit.id, resort: resort) } }
        .fullScreenCover(item: Binding(
            get: { fullScreenPhoto.map { IdentifiableImage(image: $0) } },
            set: { fullScreenPhoto = $0?.image }
        )) { wrapped in
            ZStack {
                Color.black.ignoresSafeArea()
                Image(uiImage: wrapped.image)
                    .resizable()
                    .scaledToFit()
            }
            .onTapGesture { fullScreenPhoto = nil }
            .accessibilityAction(.escape) { fullScreenPhoto = nil }
        }
    }

    private func figures(_ parks: [(park: String, logs: [RideLog])]) -> some View {
        let rides = parks.reduce(0) { $0 + $1.logs.count }
        let weather = resort.flatMap { HistoricalWeatherService.shared.day(for: visit.id, resort: $0) }
        return HStack(alignment: .bottom) {
            LookBackFigure(value: "\(rides)", label: rides == 1 ? "Ride" : "Rides")
            LookBackFigure(value: "\(parks.count)", label: parks.count == 1 ? "Park" : "Parks")
            if let weather {
                let info = HistoricalWeather.describe(weather.weatherCode)
                LookBackFigure(value: "\(Int(weather.highF.rounded()))°", label: "High, \(info.text.lowercased())", symbol: info.icon)
            }
        }
        .padding(.vertical, 4)
    }

    private func delete(_ log: RideLog) {
        UndoDeleteCenter.shared.delete([log], message: "Deleted \u{201C}\(log.rideName)\u{201D}", in: context)
    }
}

private struct VisitRideRow: View {
    let time: String
    let name: String
    let notes: String
    let wait: Int?
    let photo: Data?
    let open: (UIImage) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 68

    var body: some View {
        HStack(spacing: 10) {
            Text(time).type(14, .medium).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: timeWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).type(16, .semibold).fixedSize(horizontal: false, vertical: true)
                if !notes.isEmpty { Text(notes).type(13.5).foregroundStyle(.secondary) }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            if let photo, let image = UIImage(data: photo) {
                Button { open(image) } label: {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(2).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo from \(name)")
            }
            if let wait { Text("\(wait) min").type(15, .bold, .rounded).monospacedDigit().fixedSize().accessibilityLabel("\(wait) minute wait") }
        }
        .frame(minHeight: 36)
    }
}

private struct IdentifiableImage: Identifiable {
    let id = UUID()
    let image: UIImage
}
