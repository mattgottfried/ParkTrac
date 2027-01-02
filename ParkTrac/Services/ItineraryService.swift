import Foundation
import CoreLocation
import SwiftData

// MARK: - Interests

/// Genie-style interests: fill open time with rides the party likes.
enum Interest: String, CaseIterable, Codable, Identifiable {
    case thrill, coasters, gentle, darkRides, water, simulators, shows

    var id: String { rawValue }

    var label: String {
        switch self {
        case .thrill:     return "Thrill Rides"
        case .coasters:   return "Coasters"
        case .gentle:     return "Slow & Gentle"
        case .darkRides:  return "Dark Rides"
        case .water:      return "Water Rides"
        case .simulators: return "Simulators"
        case .shows:      return "Shows"
        }
    }

    var systemImage: String {
        switch self {
        case .thrill:     return "flame.fill"
        case .coasters:   return "bolt.fill"
        case .gentle:     return "leaf.fill"
        case .darkRides:  return "moon.fill"
        case .water:      return "drop.fill"
        case .simulators: return "gamecontroller.fill"
        case .shows:      return "theatermasks.fill"
        }
    }

    /// Does a ride fit this interest? (Shows are matched separately.)
    func matches(_ info: RideInfo?) -> Bool {
        guard let info else { return false }
        switch self {
        case .thrill:     return info.thrill == .thrilling || info.thrill == .extreme
        case .coasters:   return info.type == .coaster
        case .gentle:     return info.thrill == .family
        case .darkRides:  return info.type == .darkRide
        case .water:      return info.type == .water
        case .simulators: return info.type == .simulator
        case .shows:      return info.type == .showOrLive
        }
    }

    /// Loose words Apple Intelligence may return → interests
    static func from(_ words: [String]) -> [Interest] {
        var result: [Interest] = []
        for word in words.map({ $0.lowercased() }) {
            let match: Interest?
            if word.contains("coaster") { match = .coasters }
            else if word.contains("thrill") || word.contains("intense") { match = .thrill }
            else if word.contains("gentle") || word.contains("slow") || word.contains("family") || word.contains("calm") { match = .gentle }
            else if word.contains("dark") { match = .darkRides }
            else if word.contains("water") || word.contains("wet") { match = .water }
            else if word.contains("simulat") { match = .simulators }
            else if word.contains("show") || word.contains("parade") { match = .shows }
            else { match = nil }
            if let match, !result.contains(match) { result.append(match) }
        }
        return result
    }
}

// MARK: - Today's plan (what the guest chose)

/// The plan the guest started from the Smart Planner. Synced through iCloud so both phones
/// follow the same day; what's live (times, next stop) is recomputed on each phone.
struct DayItinerary: Codable, Equatable {
    struct Pick: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var parkId: String
    }

    struct Extra: Codable, Equatable {
        var title: String
        var kind: String       // "dining" | "break"
        var start: Date
        var minutes: Int
    }

    var day: Date
    var resortRaw: String
    var rides: [Pick]
    var shows: [Pick]
    var interests: [Interest]
    var notes: String
    /// Ride ids in Apple Intelligence's order (empty = ThrillTrack orders them)
    var aiOrder: [String]
    var aiSummary: String?
    /// Meals / breaks Apple Intelligence read from the notes
    var extras: [Extra]
    var doneIds: [String] = []
    var skippedIds: [String] = []

    var resort: ParkGroup { ParkGroup(rawValue: resortRaw) ?? .disney }

    func isToday(now: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: now)
    }

    /// The ids a ride was picked under, which may be former ones, so "2 of 5 done" counts it once
    func pickedIds(for rideId: String) -> [String] {
        let picked = rides.map(\.id).filter { RideCatalog.isSame($0, rideId) }
        return picked.isEmpty ? [rideId] : picked
    }

    /// Picked rides still to do, in plan order (Apple Intelligence's when it gave one)
    var remainingRides: [Pick] {
        // Ticked off under today's feed id, picked under a former one: still the same ride
        let finished = RideCatalog.withAllIds(Set(doneIds + skippedIds))
        let open = rides.filter { !finished.contains($0.id) }
        guard !aiOrder.isEmpty else { return open }
        let rank = Dictionary(aiOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return open.sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }
}

// MARK: - Plans for future days (pure)

/// Plans saved for a future day wait in a list; on the day, the first one due becomes the
/// live plan (unless a plan is already running today). Past ones are dropped.
enum ItineraryStore {
    /// Adds `plan`, replacing any plan for the same day and resort; soonest first.
    static func saving(_ plan: DayItinerary, into list: [DayItinerary],
                       calendar: Calendar = .current) -> [DayItinerary] {
        (list.filter { !(calendar.isDate($0.day, inSameDayAs: plan.day) && $0.resortRaw == plan.resortRaw) } + [plan])
            .sorted { $0.day < $1.day }
    }

    static func promote(current: DayItinerary?, upcoming: [DayItinerary], now: Date = .now,
                        calendar: Calendar = .current) -> (current: DayItinerary?, upcoming: [DayItinerary]) {
        let today = calendar.startOfDay(for: now)
        var rest = upcoming.filter { calendar.startOfDay(for: $0.day) >= today }
        guard let due = rest.first(where: { calendar.isDate($0.day, inSameDayAs: now) }) else {
            return (current: current, upcoming: rest)
        }
        if let current, current.isToday(now: now, calendar: calendar) {
            return (current: current, upcoming: rest)
        }
        rest.removeAll { $0 == due }
        return (current: due, upcoming: rest)
    }
}

/// "Today" / "Tomorrow" / "Sat, Oct 10", and moving a time of day onto another day.
enum FutureDay {
    static func title(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(day, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// The same clock time on `day` (today's 8:30 PM fireworks → 8:30 PM that day)
    static func moving(_ time: Date, to day: Date, calendar: Calendar = .current) -> Date? {
        let c = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day)
    }

    /// The park's close for the plan: the latest published closing after the start. When the
    /// day's hours aren't published (or look wrong), a future day assumes 9 PM; today plans to
    /// the end of the day as before (nil).
    static func closeTime(closings: [Date], day: Date, start: Date, now: Date = .now,
                          calendar: Calendar = .current) -> Date? {
        if let close = closings.filter({ $0 > start }).max() { return close }
        guard !calendar.isDate(day, inSameDayAs: now) else { return nil }
        return calendar.date(bySettingHour: 21, minute: 0, second: 0, of: day)
    }

    /// Noon on `day` — a safe instant for looking the day up in another time zone
    static func noon(_ day: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }
}

// MARK: - Tip Board (pure)

enum TipBoard {
    struct Row: Equatable, Identifiable {
        let id: String
        let name: String
        let waitNow: Int?
        let isOperating: Bool
        /// Usual wait at this time (GoodTimeToRide)
        let usualNow: Int?
        /// Lowest expected wait for the rest of today, and when
        let bestHour: Int?
        let bestWait: Int?
        let isMustDo: Bool

        /// "Good time now" when the wait is well below usual, or it's at today's low
        var isGoodNow: Bool {
            guard isOperating, let waitNow else { return false }
            if let usualNow, GoodTimeToRide.deal(rideId: id, wait: waitNow, isOperating: true,
                                                   usual: .init(minutes: usualNow, basis: .usualAtThisTime)) != nil {
                return true
            }
            if let bestWait { return waitNow <= bestWait + 5 }
            return false
        }
    }

    /// Best remaining hour today from a ride's hourly profile (current hour onward)
    static func best(profile: [Int: Int], fromHour: Int, untilHour: Int) -> (hour: Int, wait: Int)? {
        guard fromHour <= untilHour else { return nil }
        return (fromHour...untilHour)
            .compactMap { h -> (hour: Int, wait: Int)? in profile[h].map { (hour: h, wait: $0) } }
            .min { $0.wait < $1.wait || ($0.wait == $1.wait && $0.hour < $1.hour) }
    }
}

// MARK: - Lightning Lane value (pure)
// "Worth it today?" — how much standby time your picks' Lightning Lane returns would save
// right now, and what any paid Individual Lightning Lane (Single Pass) returns actually cost.
// Deliberately doesn't guess at a Multi Pass day-price (there's no live price for the bundle,
// only for Single Pass) or render a yes/no verdict — just the real numbers, so the guest judges.

enum LightningLaneValue {
    struct RideSaving: Equatable {
        let name: String
        let minutesSaved: Int
        /// Paid Individual Lightning Lane price; nil when it's a Multi Pass return (no per-ride price)
        let cost: Double?
    }

    struct Summary: Equatable {
        let rides: [RideSaving]
        var totalMinutesSaved: Int { rides.reduce(0) { $0 + $1.minutesSaved } }
        var totalCost: Double { rides.compactMap(\.cost).reduce(0, +) }
        var hasPaidRides: Bool { rides.contains { $0.cost != nil } }
        var isEmpty: Bool { rides.isEmpty }
    }

    /// Once you're called back for a Lightning Lane return the line is short, not zero — this
    /// is what gets subtracted from the standby wait to estimate minutes actually saved.
    static let assumedLLWaitMinutes = 5

    static func summary(rides: [(name: String, standbyWait: Int?, multiPass: LightningLaneInfo?, singlePass: LightningLaneInfo?)]) -> Summary {
        let entries: [RideSaving] = rides.compactMap { r in
            guard let wait = r.standbyWait, wait > assumedLLWaitMinutes else { return nil }
            guard r.multiPass?.isAvailable == true || r.singlePass?.isAvailable == true else { return nil }
            let cost = r.singlePass?.isAvailable == true ? r.singlePass?.amount : nil
            return RideSaving(name: r.name, minutesSaved: wait - assumedLLWaitMinutes, cost: cost)
        }
        return Summary(rides: entries)
    }

    /// The single best Lightning Lane pick right now — most standby minutes saved. Ties prefer
    /// the free Multi Pass option over a paid Single Pass one.
    static func bestPick(_ summary: Summary) -> RideSaving? {
        summary.rides.max { lhs, rhs in
            if lhs.minutesSaved != rhs.minutesSaved { return lhs.minutesSaved < rhs.minutesSaved }
            return lhs.cost != nil && rhs.cost == nil
        }
    }
}

// MARK: - Interest suggestions (pure)

enum InterestSuggestions {
    struct Candidate: Equatable {
        let id: String
        let name: String
        let wait: Int
        let walk: Int
        let info: RideInfo?
    }

    /// Rides that fit the party's interests, aren't already planned or done, and are short right now.
    static func pick(_ candidates: [Candidate], interests: [Interest], excluding: Set<String>,
                     maxWait: Int = 30, limit: Int = 3) -> [Candidate] {
        guard !interests.isEmpty else { return [] }
        return candidates
            .filter { c in !excluding.contains(c.id) && c.wait <= maxWait && interests.contains { $0.matches(c.info) } }
            .sorted { ($0.wait + $0.walk) < ($1.wait + $1.walk) }
            .prefix(limit)
            .map { $0 }
    }
}

extension RideInfo: Equatable {
    static func == (a: RideInfo, b: RideInfo) -> Bool {
        a.heightInches == b.heightInches
            && a.isHeightConfirmed == b.isHeightConfirmed && a.aloneInches == b.aloneInches
            && a.maxInches == b.maxInches && a.indoors == b.indoors
            && a.thrill == b.thrill && a.type == b.type && a.lightningLane == b.lightningLane
    }
}

// MARK: - Plan inputs (shared by the Smart Planner and the live plan)

enum PlanInputs {
    /// Each ride's own expected wait by hour: this phone's history, else live wait × park curve.
    @MainActor
    static func planRides(_ rides: [DisplayRide], parks: [ParkEntity], fallbackParkName: String,
                          resort: ParkGroup? = nil) async -> [PlanRide] {
        let history = await WaitHistoryStore.shared.samples(for: Set(rides.map(\.id)), days: RideProfile.historyDays)
        return rides.map { ride -> PlanRide in
            let park = parks.first { $0.id == ride.parkId }?.name ?? fallbackParkName
            var curve: [Int: Double] = [:]
            for hour in RideProfile.dayHours {
                curve[hour] = CommunityBaselineService.shared.adjustedHourlyAvg(for: park, hour: hour)
            }
            var planRide = PlanRide(id: ride.id, name: ride.name, parkName: park,
                            latitude: ride.coordinate?.latitude, longitude: ride.coordinate?.longitude,
                            waitByHour: RideProfile.waitsByHour(samples: history[ride.id] ?? [],
                                                                currentWait: ride.waitMinutes, parkCurve: curve,
                                                                community: CommunityHistoryService.shared.waitsByHour(
                                                                    rideId: ride.id, parkId: ride.parkId),
                                                                predicted: ParkyStore.shared.predicted(rideId: ride.id, day: .now)))
            if let resort { planRide.isIndoor = RideMetadata.isIndoor(name: RideCatalog.officialName(feedId: ride.id, name: ride.name), resort: resort) }
            planRide.outagesPerDay = ParkyStore.shared.reliability[ride.id]?.outagesPerDay ?? 0
            return planRide
        }
    }

    /// Today's dining reservations at the resort from `after` on
    @MainActor
    static func dining(resort: ParkGroup, after: Date, context: ModelContext, parkName: String) -> [FixedEvent] {
        let all = (try? context.fetch(FetchDescriptor<DiningReservation>())) ?? []
        return all
            .filter { $0.resort == resort.rawValue && !$0.isCompleted && Calendar.current.isDateInToday($0.date)
                && $0.date.addingTimeInterval(75 * 60) > after }
            .map { FixedEvent(title: "Dining: \($0.restaurantName)", kind: "dining", start: $0.date, minutes: 75,
                              parkName: parkName) }
    }
}

// MARK: - Service

/// Today's live plan: re-planned from now after every wait-time refresh.
@Observable
final class ItineraryService {
    static let shared = ItineraryService()

    private static let storageKey = "dayItinerary"
    private static let upcomingKey = "upcomingItineraries"
    private let icloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard

    /// The started plan (any day — check `active(for:)`)
    private(set) var itinerary: DayItinerary?
    /// Plans saved for future days (shared with the other phone); the one due becomes `itinerary`
    private(set) var upcoming: [DayItinerary] = []
    /// Current timed plan from now on
    private(set) var live: DayPlan?
    private(set) var liveUpdatedAt: Date?
    /// Rides that fit the party's interests and are short now
    private(set) var suggestions: [InterestSuggestions.Candidate] = []
    /// Where the guest was at the last re-plan (cards re-plan without a location service)
    private(set) var lastLocation: CLLocationCoordinate2D?

    private init() {
        itinerary = Self.decode(icloud.data(forKey: Self.storageKey) ?? defaults.data(forKey: Self.storageKey))
        upcoming = Self.decodeList(icloud.data(forKey: Self.upcomingKey) ?? defaults.data(forKey: Self.upcomingKey))
        promoteIfDue()
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            // The other phone started a plan or ticked something off
            self.itinerary = Self.decode(self.icloud.data(forKey: Self.storageKey))
            self.upcoming = Self.decodeList(self.icloud.data(forKey: Self.upcomingKey))
        }
    }

    /// Today's plan for this resort, if one is running
    func active(for resort: ParkGroup) -> DayItinerary? {
        guard let itinerary, itinerary.isToday(), itinerary.resort == resort else { return nil }
        return itinerary
    }

    /// The next thing to do (ride or set-time event) in the live plan
    var nextStop: PlannedStop? { live?.stops.first }

    /// Save a plan for a future day (replaces one already saved for that day and resort)
    func saveUpcoming(_ plan: DayItinerary) {
        upcoming = ItineraryStore.saving(plan, into: upcoming)
        persistUpcoming()
    }

    func removeUpcoming(_ plan: DayItinerary) {
        upcoming.removeAll { $0 == plan }
        persistUpcoming()
    }

    /// On the day, a saved plan becomes the live one
    func promoteIfDue(now: Date = .now) {
        let result = ItineraryStore.promote(current: itinerary, upcoming: upcoming, now: now)
        guard result.current != itinerary || result.upcoming != upcoming else { return }
        let started = result.current != itinerary
        itinerary = result.current
        upcoming = result.upcoming
        if started { live = nil; persist() }
        persistUpcoming()
    }

    func start(_ plan: DayItinerary) {
        itinerary = plan
        live = nil
        persist()
    }

    func end() {
        itinerary = nil
        live = nil
        suggestions = []
        persist()
        LiveActivityManager.endParkDay()
    }

    func markDone(_ rideId: String) {
        guard var it = itinerary else { return }
        let new = it.pickedIds(for: rideId).filter { !it.doneIds.contains($0) }
        guard !new.isEmpty else { return }
        it.doneIds += new
        itinerary = it
        live?.stops.removeAll { $0.rideId == rideId }
        persist()
    }

    func skip(_ rideId: String) {
        guard var it = itinerary else { return }
        // Under the id it was picked with, like a done ride
        let new = it.pickedIds(for: rideId).filter { !it.skippedIds.contains($0) }
        guard !new.isEmpty else { return }
        it.skippedIds += new
        itinerary = it
        live?.stops.removeAll { $0.rideId == rideId }
        persist()
    }

    func add(_ pick: DayItinerary.Pick) {
        guard var it = itinerary, !it.rides.contains(where: { RideCatalog.isSame($0.id, pick.id) }) else { return }
        it.rides.append(pick)
        it.skippedIds.removeAll { RideCatalog.isSame($0, pick.id) }
        itinerary = it
        persist()
    }

    /// Newest re-plan — an older one still waiting for history mustn't overwrite it
    @ObservationIgnored private var replanCount = 0

    /// Re-plan from now. Called after every foreground refresh (ParkMapView) and when the plan changes.
    /// Recorded waits are read off the main thread, so `live` updates a moment after this returns.
    @MainActor
    func replan(viewModel: WaitTimesViewModel, resort: ParkGroup, location currentLocation: CLLocationCoordinate2D?,
                context: ModelContext) {
        if let currentLocation { lastLocation = currentLocation }
        let location = currentLocation ?? lastLocation
        replanCount += 1
        let turn = replanCount
        promoteIfDue()
        guard var it = active(for: resort) else {
            if live != nil { live = nil }
            if !suggestions.isEmpty { suggestions = [] }
            // Plan ended (maybe on the other phone) or it's a new day
            if itinerary.map({ !$0.isToday() }) ?? true { LiveActivityManager.endParkDay() }
            return
        }

        // Anything logged with "Rode It" today counts as done
        let today = Calendar.current.startOfDay(for: .now)
        let logs = (try? context.fetch(FetchDescriptor<RideLog>(predicate: #Predicate { $0.riddenAt >= today }))) ?? []
        let ridden = RideCatalog.withAllIds(Set(logs.map(\.rideId)))
        let newlyDone = it.rides.map(\.id).filter { ridden.contains($0) && !it.doneIds.contains($0) }
        if !newlyDone.isEmpty {
            it.doneIds += newlyDone
            itinerary = it
            persist()
        }

        let parks = viewModel.parksByGroup[resort] ?? []
        let fallbackPark = parks.first?.name ?? ""
        let rideById = Dictionary(viewModel.allRides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let picks = it.remainingRides.map(\.id)
        let remaining = picks.compactMap { RideCatalog.value(of: $0, in: rideById) }.filter(\.isOperating)
        Task {
            let planRides = await PlanInputs.planRides(remaining, parks: parks, fallbackParkName: fallbackPark,
                                                       resort: resort)
            guard turn == replanCount else { return }   // a newer re-plan is on its way
            guard let current = active(for: resort), current.remainingRides.map(\.id) == picks else {
                // Ticked off, skipped or ended meanwhile (Lock Screen, the other phone) — start over
                replan(viewModel: viewModel, resort: resort, location: currentLocation, context: context)
                return
            }
            schedule(current, planRides: planRides, parks: parks, fallbackPark: fallbackPark,
                     viewModel: viewModel, resort: resort, location: location, context: context)
        }
    }

    /// Times the remaining rides around shows, dining and close, and updates everything showing the plan.
    @MainActor
    private func schedule(_ it: DayItinerary, planRides: [PlanRide], parks: [ParkEntity], fallbackPark: String,
                          viewModel: WaitTimesViewModel, resort: ParkGroup, location: CLLocationCoordinate2D?,
                          context: ModelContext) {
        let now = Date.now

        // Set times: picked shows' next showing, dining, meals/breaks from the notes
        let showIds = Set(it.shows.map(\.id))
        var fixed = viewModel.allShowsForPlanning
            .filter { showIds.contains($0.id) }
            .compactMap { show -> FixedEvent? in
                show.nextShowtime.map { FixedEvent(title: show.name, kind: "show", start: $0, minutes: 25,
                                                   parkName: fallbackPark) }
            }
        fixed += PlanInputs.dining(resort: resort, after: now, context: context, parkName: fallbackPark)
        fixed += it.extras.map { FixedEvent(title: $0.title, kind: $0.kind, start: $0.start, minutes: $0.minutes,
                                            parkName: fallbackPark) }

        let close = parks.flatMap { viewModel.todaySchedule(for: $0) }
            .filter { !$0.isTicketedEvent }.compactMap(\.closingDate).max()

        live = it.aiOrder.isEmpty
            ? DayPlanBuilder.build(rides: planRides, fixed: fixed, start: now, end: close, from: location,
                                   wetHours: RainForecastService.shared.wetHours(for: resort)
                                       .union(HeatForecastService.shared.hotHours(for: resort))
                                       .union(ParkyStore.shared.avoidOutdoorNow(parkIds: Array(ParkyStore.shared.conditions.keys))
                                              ? [Calendar.current.component(.hour, from: .now)] : []))
            : DayPlanBuilder.build(ordered: planRides, fixed: fixed, start: now, end: close, from: location)
        liveUpdatedAt = now

        // Interest suggestions to fill open time
        let planned = RideCatalog.withAllIds(Set(it.rides.map(\.id)).union(it.doneIds))
        let candidates = viewModel.allRides.compactMap { ride -> InterestSuggestions.Candidate? in
            guard ride.isOperating, let wait = ride.waitMinutes else { return nil }
            let walk = DayPlanBuilder.walkMinutes(from: location, to: ride.coordinate)
            return .init(id: ride.id, name: ride.name, wait: wait, walk: location == nil ? 0 : walk,
                         info: RideMetadata.info(for: RideCatalog.officialName(feedId: ride.id, name: ride.name), resort: resort))
        }
        suggestions = InterestSuggestions.pick(candidates, interests: it.interests, excluding: planned)

        // Lock Screen / Dynamic Island: Next Up
        let parkTitle = viewModel.filterPark?.name ?? resort.rawValue
        LiveActivityManager.updateParkDay(
            title: parkTitle, resortRaw: resort.rawValue,
            state: ParkDayActivity.state(stops: live?.stops ?? [], done: it.doneIds.count, total: it.rides.count,
                                         rain: RainForecastService.shared.headline(for: resort)))
    }

    private func persist() {
        if let itinerary, let data = try? JSONEncoder().encode(itinerary) {
            icloud.set(data, forKey: Self.storageKey)
            defaults.set(data, forKey: Self.storageKey)
        } else {
            icloud.removeObject(forKey: Self.storageKey)
            defaults.removeObject(forKey: Self.storageKey)
        }
    }

    private func persistUpcoming() {
        if let data = try? JSONEncoder().encode(upcoming) {
            icloud.set(data, forKey: Self.upcomingKey)
            defaults.set(data, forKey: Self.upcomingKey)
        }
    }

    static func decodeList(_ data: Data?) -> [DayItinerary] {
        data.flatMap { try? JSONDecoder().decode([DayItinerary].self, from: $0) } ?? []
    }

    static func decode(_ data: Data?) -> DayItinerary? {
        data.flatMap { try? JSONDecoder().decode(DayItinerary.self, from: $0) }
    }
}
