import SwiftUI
import SwiftData
import CoreMotion

// MARK: - Recap (pure, unit tested)

/// One park day at a glance: rides, time in line vs posted, the best-timed ride, money spent
/// and steps. Built from Rode It! logs and purchases, so any past day can be recapped.
struct DayRecap: Equatable {
    struct Ride: Equatable {
        let name: String
        let posted: Int?
        let actual: Int?
        let at: Date
    }

    let date: Date
    let resortName: String
    let rides: [Ride]
    let spent: Double
    let currencyCode: String
    var steps: Int? = nil
    var distanceMeters: Double? = nil
    /// Parks visited, in order
    var parks: [String] = []
    /// What the day added to your passes (`SavingsBook.day`)
    var value = SavingsSummary()

    /// The same day with every money figure left out, for sharing
    var withoutMoney: DayRecap {
        var copy = DayRecap(date: date, resortName: resortName, rides: rides, spent: 0, currencyCode: currencyCode,
                            steps: steps, distanceMeters: distanceMeters)
        copy.parks = parks
        return copy
    }

    var rideCount: Int { rides.count }
    var uniqueRides: Int { Set(rides.map(\.name)).count }

    /// Today's spend divided by rides ridden — a fun stat, not a precise one (spend includes
    /// food/merch/tickets, not just per-ride costs).
    var costPerRide: Double? {
        guard spent > 0, rideCount > 0 else { return nil }
        return spent / Double(rideCount)
    }

    /// Minutes spent in line: timed waits where you timed them, else the posted wait
    var minutesInLine: Int { rides.reduce(0) { $0 + ($1.actual ?? $1.posted ?? 0) } }

    /// Posted − actual over the rides you timed (positive = you beat the signs)
    var beatPostedBy: Int? {
        let pairs = rides.compactMap { r -> Int? in
            guard let p = r.posted, let a = r.actual else { return nil }
            return p - a
        }
        return pairs.isEmpty ? nil : pairs.reduce(0, +)
    }

    /// The ride that beat its posted wait by the most, else the shortest posted wait
    var bestRide: (name: String, text: String)? {
        let wins = rides.compactMap { r -> (name: String, saved: Int, posted: Int, actual: Int)? in
            guard let p = r.posted, let a = r.actual, p > a else { return nil }
            return (name: r.name, saved: p - a, posted: p, actual: a)
        }
        if let best = wins.max(by: { $0.saved < $1.saved }) {
            return (name: best.name, text: "Waited \(best.actual) min, posted \(best.posted)")
        }
        let posted = rides.compactMap { r -> (name: String, wait: Int)? in r.posted.map { (name: r.name, wait: $0) } }
        if let shortest = posted.min(by: { $0.wait < $1.wait }) {
            return (name: shortest.name, text: "Only \(shortest.wait) min posted")
        }
        return nil
    }

    /// Ridden more than once
    var mostRidden: (name: String, count: Int)? {
        let counts = Dictionary(rides.map { ($0.name, 1) }, uniquingKeysWith: +)
        guard let top = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
              top.value > 1 else { return nil }
        return (name: top.key, count: top.value)
    }

    static func == (lhs: DayRecap, rhs: DayRecap) -> Bool {
        lhs.date == rhs.date && lhs.resortName == rhs.resortName && lhs.rides == rhs.rides
            && lhs.spent == rhs.spent && lhs.steps == rhs.steps && lhs.distanceMeters == rhs.distanceMeters
            && lhs.parks == rhs.parks && lhs.value == rhs.value
    }
}

enum DayRecapBuilder {
    struct LogRow {
        let name: String
        let posted: Int?
        let actual: Int?
        let at: Date
        let resort: String
    }

    struct Purchase {
        let amount: Double
        let date: Date
        let resort: String
    }

    static func make(date: Date, resort: ParkGroup, logs: [LogRow], purchases: [Purchase],
                     calendar: Calendar = .current) -> DayRecap {
        let rides = logs
            .filter { $0.resort == resort.rawValue && calendar.isDate($0.at, inSameDayAs: date) }
            .sorted { $0.at < $1.at }
            .map { DayRecap.Ride(name: $0.name, posted: $0.posted, actual: $0.actual, at: $0.at) }
        let spent = purchases
            .filter { $0.resort == resort.rawValue && calendar.isDate($0.date, inSameDayAs: date) }
            .map(\.amount)
            .reduce(0, +)
        return DayRecap(date: calendar.startOfDay(for: date), resortName: resort.rawValue, rides: rides,
                        spent: spent, currencyCode: resort.currencyCode)
    }

    /// Days with at least one ride logged at the resort, newest first
    static func days(logs: [LogRow], resort: ParkGroup, calendar: Calendar = .current) -> [Date] {
        let days = Set(logs.filter { $0.resort == resort.rawValue }.map { calendar.startOfDay(for: $0.at) })
        return days.sorted(by: >)
    }
}

extension RideLog {
    var recapRow: DayRecapBuilder.LogRow {
        DayRecapBuilder.LogRow(name: officialName, posted: waitMinutes, actual: actualWaitMinutes, at: riddenAt, resort: resort)
    }
}

// MARK: - Year in Review (pure)

/// One calendar year across every trip logged at a resort — a bigger, once-a-year sibling of
/// `DayRecap`. Trip count reuses `VisitTripGrouper` (gaps between visit days infer trips);
/// top ride reuses `MostRiddenRide`.
struct YearRecap {
    let year: Int
    let resortName: String
    let rideCount: Int
    let uniqueRides: Int
    let daysVisited: Int
    let tripCount: Int
    let topRide: (name: String, count: Int)?
    let spent: Double
    let currencyCode: String
}

enum YearRecapBuilder {
    static func make(year: Int, resort: ParkGroup, logs: [DayRecapBuilder.LogRow],
                     purchases: [DayRecapBuilder.Purchase], calendar: Calendar = .current) -> YearRecap {
        let yearLogs = logs.filter { $0.resort == resort.rawValue && calendar.component(.year, from: $0.at) == year }
        let dayKeys = Set(yearLogs.map { calendar.startOfDay(for: $0.at) })
        let visitDays = dayKeys.map { VisitDay(id: $0, resort: resort.rawValue, entries: []) }
        let trips = VisitTripGrouper.group(visitDays)
        let spent = purchases
            .filter { $0.resort == resort.rawValue && calendar.component(.year, from: $0.date) == year }
            .map(\.amount).reduce(0, +)
        return YearRecap(
            year: year, resortName: resort.rawValue,
            rideCount: yearLogs.count,
            uniqueRides: Set(yearLogs.map(\.name)).count,
            daysVisited: dayKeys.count,
            tripCount: trips.count,
            topRide: MostRiddenRide.pick(counts: Dictionary(yearLogs.map { ($0.name, 1) }, uniquingKeysWith: +)),
            spent: spent, currencyCode: resort.currencyCode)
    }

    /// Years with at least one ride logged at the resort, newest first.
    static func years(logs: [DayRecapBuilder.LogRow], resort: ParkGroup, calendar: Calendar = .current) -> [Int] {
        Set(logs.filter { $0.resort == resort.rawValue }.map { calendar.component(.year, from: $0.at) }).sorted(by: >)
    }
}

// MARK: - Steps (Core Motion — the phone keeps about a week)

enum StepCounter {
    private static let pedometer = CMPedometer()

    static func steps(on date: Date, calendar: Calendar = .current) async -> (steps: Int, meters: Double?)? {
        guard CMPedometer.isStepCountingAvailable() else { return nil }
        let start = calendar.startOfDay(for: date)
        guard Date.now.timeIntervalSince(start) < 7 * 86_400,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let end = min(dayEnd, Date.now)
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: end) { data, _ in
                guard let data else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: (steps: data.numberOfSteps.intValue, meters: data.distance?.doubleValue))
            }
        }
    }
}

// MARK: - Recap screen

struct DayRecapView: View {
    let date: Date
    let resort: ParkGroup

    @Query private var logs: [RideLog]
    @Query private var purchases: [PurchaseLog]
    @State private var steps: (steps: Int, meters: Double?)?
    @State private var shareImage: Image?
    /// Shared with the pass year recap: leave it off and no amounts are shown or shared
    @AppStorage("recapIncludesMoney") private var includesMoney = true

    /// Only this day's records are read, not a lifetime of them
    init(date: Date, resort: ParkGroup) {
        self.date = date
        self.resort = resort
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        _logs = Query(filter: #Predicate<RideLog> { $0.riddenAt >= start && $0.riddenAt < end }, sort: \.riddenAt)
        _purchases = Query(filter: #Predicate<PurchaseLog> { $0.date >= start && $0.date < end })
    }

    private var recap: DayRecap {
        let shown = logs.filter { !UndoDeleteCenter.shared.isHidden($0) }
        var r = DayRecapBuilder.make(
            date: date, resort: resort, logs: shown.map(\.recapRow),
            purchases: purchases.map { DayRecapBuilder.Purchase(amount: $0.amount, date: $0.date, resort: $0.resort) })
        r.steps = steps?.steps
        r.distanceMeters = steps?.meters
        let book = SavingsStore.shared.book
        var seen = Set<String>()
        r.parks = book.visits
            .filter { $0.resort == resort.rawValue && !$0.park.isEmpty && Calendar.current.isDate($0.date, inSameDayAs: date) }
            .sorted { $0.date < $1.date }
            .map(\.park).filter { seen.insert($0).inserted }
        if r.parks.isEmpty {
            // No visit logged: the parks you rode in
            r.parks = shown.filter { $0.resort == resort.rawValue && !$0.parkName.isEmpty }.map(\.parkName).filter { seen.insert($0).inserted }
        }
        r.value = book.day(date, resorts: [resort.rawValue])
        return includesMoney ? r : r.withoutMoney
    }

    var body: some View {
        let recap = recap
        LookBackPage(title: Calendar.current.isDateInToday(date) ? "Today's Recap" : "Day Recap", spacing: 11) {
            RecapCard(recap: recap)

            HStack(spacing: 10) {
                if let shareImage {
                    ShareLink(item: shareImage, preview: SharePreview("My ThrillTrack day", image: shareImage)) { Text("Share Card") }
                        .buttonStyle(.wideGold)
                }
                ShareLink(item: summaryText(recap)) { Text("Share Text") }
                    .buttonStyle(.wideWhite)
            }

            Toggle("Include Money", isOn: $includesMoney)
                .type(17)
                .tint(Theme.gain)
                .padding(.horizontal, 16)

            if !recap.rides.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    CardTitle("Rides")
                    ForEach(Array(recap.rides.enumerated()), id: \.offset) { _, ride in
                        RecapRideRow(time: LookBackWords.time(ride.at), name: ride.name, wait: waitText(ride))
                    }
                }
                .cardStyle(padding: 14)
            }
        }
        .task {
            steps = await StepCounter.steps(on: date)
            renderShareImage()
        }
        .onChange(of: logs.count) { _, _ in renderShareImage() }
        .onChange(of: includesMoney) { _, _ in renderShareImage() }
        .onChange(of: SavingsStore.shared.book) { _, _ in renderShareImage() }
    }

    private func waitText(_ ride: DayRecap.Ride) -> String {
        switch (ride.posted, ride.actual) {
        case let (p?, a?): return "\(a) min, posted \(p)"
        case let (p?, nil): return "posted \(p)"
        case let (nil, a?): return "\(a) min"
        case (nil, nil): return ""
        }
    }

    private func summaryText(_ recap: DayRecap) -> String {
        var text = DaySummary.text(date: date, resort: resort.rawValue,
                                   rides: recap.rides.map { DaySummary.Ride(name: $0.name, postedWait: $0.posted, actualWait: $0.actual) },
                                   planDone: 0, planTotal: 0, spent: recap.spent, currencyCode: recap.currencyCode)
        if !recap.parks.isEmpty { text += "\nParks: \(NameList.format(recap.parks))" }
        if recap.value.totalValue > 0 { text += "\nPass value: \(Money.text(recap.value.totalValue))" }
        return text
    }

    @MainActor
    private func renderShareImage() {
        let renderer = ImageRenderer(content: RecapCard(recap: recap, isShared: true).frame(width: 380).padding(12)
            .background(Color.black))
        renderer.scale = 3
        if let ui = renderer.uiImage { shareImage = Image(uiImage: ui) }
    }
}

private struct RecapRideRow: View {
    let time: String
    let name: String
    let wait: String
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 68

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(time).type(14).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: timeWidth, alignment: .leading)
            Text(name).type(15, .medium).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(wait).type(14).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The shareable card
struct RecapCard: View {
    let recap: DayRecap
    /// Signed with the app's name when it's sent to someone
    var isShared = false

    var body: some View {
        HeroPanel(spacing: 9) {
            LookBackEyebrow(recap.date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
            Text(recap.parks.isEmpty ? recap.resortName : NameList.format(recap.parks))
                .type(28, .bold, .serif).fixedSize(horizontal: false, vertical: true)
            HStack {
                HeroStat("\(recap.rideCount)", recap.rideCount == 1 ? "Ride" : "Rides")
                HeroStat(hours(recap.minutesInLine), "In line")
                if let steps = recap.steps {
                    HeroStat(steps.formatted(.number.notation(.compactName)), "Steps")
                } else if recap.spent > 0 {
                    HeroStat(recap.spent.formatted(.currency(code: recap.currencyCode).precision(.fractionLength(0))), "Spent")
                }
            }
            .padding(.vertical, 2)

            if let best = recap.bestRide {
                line("star.fill", "Best timing: \(best.name), \(best.text.prefix(1).lowercased() + best.text.dropFirst())")
            }
            if let beat = recap.beatPostedBy {
                line(beat >= 0 ? "arrow.down.circle.fill" : "arrow.up.circle.fill",
                     beat >= 0 ? "Beat the posted waits by \(beat) min" : "Waited \(-beat) min longer than posted")
            }
            if let text = repeatAndWalk { line(recap.mostRidden == nil ? "figure.walk" : "repeat", text) }
            if let text = spentText { line("creditcard.fill", text) }
            if let text = valueText { line("ticket.fill", text) }
            if recap.rides.isEmpty && recap.parks.isEmpty {
                line("info.circle", "Log rides with Rode It and they show up here")
            }
            if isShared {
                Text("ThrillTrack").type(13, .bold).opacity(0.7).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).type(14).foregroundStyle(Theme.gold).frame(width: 20).accessibilityHidden(true)
            Text(text).type(15, .medium).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Rode Living with the Land twice, walked 7.9 mi"
    private var repeatAndWalk: String? {
        let ridden = recap.mostRidden.map { "Rode \($0.name) \($0.count == 2 ? "twice" : "\($0.count) times")" }
        let walked = recap.distanceMeters.flatMap { meters -> String? in
            guard meters > 0 else { return nil }
            return Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        }
        switch (ridden, walked) {
        case let (ridden?, walked?): return "\(ridden), walked \(walked)"
        case let (ridden?, nil):     return ridden
        case let (nil, walked?):     return "Walked \(walked)"
        case (nil, nil):             return nil
        }
    }

    private var spentText: String? {
        guard recap.spent > 0 else { return nil }
        let spent = "Spent \(recap.spent.formatted(.currency(code: recap.currencyCode)))"
        guard let perRide = recap.costPerRide else { return spent }
        return "\(spent), or \(perRide.formatted(.currency(code: recap.currencyCode))) a ride"
    }

    private var valueText: String? {
        guard recap.value.totalValue > 0 else { return nil }
        let total = "\(Money.text(recap.value.totalValue)) of pass value"
        guard recap.value.confirmedDiscounts > 0 else { return total }
        return "\(total), \(Money.text(recap.value.confirmedDiscounts)) of it in discounts"
    }

    /// 95 → "1h 35m", 40 → "40m"
    private func hours(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

// MARK: - Year in review

struct YearRecapView: View {
    let year: Int
    let resort: ParkGroup

    @Query private var logs: [RideLog]
    @Query private var purchases: [PurchaseLog]

    private var recap: YearRecap {
        YearRecapBuilder.make(year: year, resort: resort, logs: logs.filter { !UndoDeleteCenter.shared.isHidden($0) }.map(\.recapRow),
                              purchases: purchases.map { DayRecapBuilder.Purchase(amount: $0.amount, date: $0.date, resort: $0.resort) })
    }

    var body: some View {
        let recap = recap
        LookBackPage(title: "\(String(year)) in Review") {
            HeroPanel(spacing: 12) {
                LookBackEyebrow(recap.resortName)
                LookBackCount(value: "\(recap.rideCount)", word: recap.rideCount == 1 ? "ride" : "rides", size: 56, wordSize: 22)
                HStack {
                    HeroStat("\(recap.daysVisited)", recap.daysVisited == 1 ? "Day" : "Days")
                    HeroStat("\(recap.tripCount)", recap.tripCount == 1 ? "Trip" : "Trips")
                    HeroStat("\(recap.uniqueRides)", recap.uniqueRides == 1 ? "Different ride" : "Different rides")
                }
                if recap.rideCount == 0 { Text("No rides logged this year yet").type(15, .medium) }
            }
            if recap.topRide != nil || recap.spent > 0 {
                VStack(alignment: .leading, spacing: 14) {
                    if let top = recap.topRide {
                        CardRow(symbol: "trophy.fill", title: top.name, detail: "Your top ride of \(String(year))") {
                            figure(LookBackWords.count(top.count, "time"))
                        }
                    }
                    if recap.topRide != nil && recap.spent > 0 { RowDivider(inset: 48) }
                    if recap.spent > 0 {
                        CardRow(symbol: "creditcard.fill", title: "Spent", detail: "Everything you logged in \(String(year))") {
                            figure(recap.spent.formatted(.currency(code: recap.currencyCode)))
                        }
                    }
                }
                .cardStyle()
            }
            ShareLink(item: summaryText(recap)) { Text("Share Text") }
                .buttonStyle(.wideGold)
        }
    }

    private func figure(_ text: String) -> some View {
        Text(text).type(17, .bold, .rounded).monospacedDigit().fixedSize()
    }

    private func summaryText(_ recap: YearRecap) -> String {
        var lines = ["\(recap.resortName), \(String(recap.year)) in Review",
                     "\(LookBackWords.count(recap.rideCount, "ride")) in \(LookBackWords.count(recap.daysVisited, "day"))"]
        if recap.tripCount > 0 { lines.append(LookBackWords.count(recap.tripCount, "trip")) }
        if let top = recap.topRide { lines.append("Top ride: \(top.name), \(LookBackWords.count(top.count, "time"))") }
        if recap.spent > 0 {
            lines.append("Spent \(recap.spent.formatted(.currency(code: recap.currencyCode)))")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Every recap

struct DayRecapListView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var logs: [RideLog]

    var body: some View {
        let resort = appState.selectedResort
        let list = RecapDays(logs: logs, resort: resort)
        LookBackPage(title: "Recaps") {
            if list.days.isEmpty {
                LookBackEmpty(symbol: "sparkles", title: "No park days yet", detail: "Log a visit or a ride and the day gets a recap here.",
                              button: "Log a Visit") { DeepLinkRouter.shared.open(.log(.visit)) }
            }
            if !list.years.isEmpty {
                PageSection("Year in review")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                    ForEach(list.years, id: \.year) { item in
                        NavigationLink { YearRecapView(year: item.year, resort: resort) } label: { tile(item.year, rides: item.rides) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if !list.days.isEmpty {
                PageSection("Days")
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(list.days, id: \.date) { day in
                        NavigationLink { DayRecapView(date: day.date, resort: resort) } label: {
                            LookBackDayRow(title: LookBackWords.day(day.date), parks: day.parks, count: LookBackWords.count(day.rides, "ride"))
                        }
                        .buttonStyle(.plain)
                        if day.date != list.days.last?.date { RowDivider() }
                    }
                }
                .cardStyle()
            }
        }
    }

    private func tile(_ year: Int, rides: Int) -> some View {
        let isThisYear = year == Calendar.current.component(.year, from: .now)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(year)).type(22, .bold, .serif)
                Text(LookBackWords.count(rides, "ride") + (isThisYear ? " so far" : "")).type(13.5).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            RowChevron()
        }
        .cardStyle(padding: 14, radius: 18)
        .accessibilityElement(children: .combine)
    }
}

/// Every day and year with something to look back on, newest first, worked out once per redraw
private struct RecapDays {
    struct Day {
        let date: Date
        let parks: String
        let rides: Int
    }

    let days: [Day]
    let years: [(year: Int, rides: Int)]

    @MainActor init(logs: [RideLog], resort: ParkGroup) {
        let calendar = Calendar.current
        var rides: [Date: Int] = [:], parks: [Date: [String]] = [:], visited: [Date: [String]] = [:]
        for log in logs where log.resort == resort.rawValue && !UndoDeleteCenter.shared.isHidden(log) {
            let day = calendar.startOfDay(for: log.riddenAt), park = log.parkName
            rides[day, default: 0] += 1
            if !park.isEmpty, !parks[day, default: []].contains(park) { parks[day, default: []].append(park) }
        }
        // A day you logged a visit counts even if you logged no rides
        for visit in SavingsStore.shared.book.visits where visit.resort == resort.rawValue {
            let day = calendar.startOfDay(for: visit.date)
            var names = visited[day] ?? []
            if !visit.park.isEmpty, !names.contains(visit.park) { names.append(visit.park) }
            visited[day] = names
        }
        days = Set(rides.keys).union(visited.keys).sorted(by: >).map { day in
            let names = visited[day].flatMap { $0.isEmpty ? nil : $0 } ?? (parks[day] ?? []).reversed()
            return Day(date: day, parks: names.joined(separator: ", "), rides: rides[day] ?? 0)
        }
        var byYear: [Int: Int] = [:]
        for (day, count) in rides { byYear[calendar.component(.year, from: day), default: 0] += count }
        years = byYear.sorted { $0.key > $1.key }.map { (year: $0.key, rides: $0.value) }
    }
}
