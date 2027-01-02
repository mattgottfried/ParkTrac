import Foundation
import SwiftData

// One ride, one permanent ThrillTrack ID, whatever the park or the live feed calls it today.
//
// Saved records (ride logs, alerts, plans, Must-Dos, recorded waits) keep the feed id and the name
// they were saved with and are never rewritten. They're matched to their ride here, when read:
// by feed id first, then by name. A name and id the catalog doesn't know is a ride of its own with
// unconfirmed details. The facts themselves are in RideCatalogData.swift.

enum RideHeight: Equatable {
    case minimum(Int)
    /// The park says any height
    case noMinimum
    /// The park's own page doesn't say, or contradicts itself
    case notConfirmed
}

enum RideStatus { case open, refurbishment, notOpenYet, closedForGood }

struct CatalogRide {
    /// Never shown, never changed
    let id: String
    /// The park's official name
    let name: String
    let height: RideHeight
    /// Least height to ride without a companion, when the park gives one
    let aloneInches: Int?
    let maxInches: Int?
    /// Words about the height that the numbers can't say
    let heightNote: String?
    let type: RideType
    let thrill: ThrillLevel
    /// Takes Lightning Lane, Express Pass or Quick Queue
    let takesPass: Bool
    /// nil = the park doesn't say
    let indoors: Bool?
    let singleRider: Bool?
    let senses: SensoryFlags
    let status: RideStatus
    /// Every live feed id it has had
    let feedIds: [String]
    /// Every other name it has had
    let otherNames: [String]
    private(set) var resort: ParkGroup = .disney
    private(set) var park = ""

    init(_ id: String, _ name: String, _ height: RideHeight, alone: Int? = nil, max: Int? = nil, note: String? = nil, _ type: RideType,
         _ thrill: ThrillLevel, pass: Bool = false, indoors: Bool? = nil, single: Bool? = nil,
         senses: SensoryFlags = [], status: RideStatus = .open, ids: [String] = [], also: [String] = []) {
        self.id = id
        self.name = name
        self.height = height
        self.aloneInches = alone
        self.maxInches = max
        self.heightNote = note
        self.type = type
        self.thrill = thrill
        self.takesPass = pass
        self.indoors = indoors
        self.singleRider = single
        self.senses = senses
        self.status = status
        self.feedIds = ids
        self.otherNames = also
    }

    func placed(in park: String, at resort: ParkGroup) -> CatalogRide {
        var ride = self
        ride.park = park
        ride.resort = resort
        return ride
    }

    var names: [String] { [name] + otherNames }

    var info: RideInfo {
        var inches: Int?
        if case .minimum(let least) = height { inches = least }
        return RideInfo(heightInches: inches, thrill: thrill, type: type, lightningLane: takesPass,
                        isHeightConfirmed: height != .notConfirmed, aloneInches: aloneInches, maxInches: maxInches, heightNote: heightNote, indoors: indoors)
    }
}

// MARK: - Lookup

enum RideCatalog {
    static let rides = RideCatalogData.all

    private static let byId = Dictionary(rides.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    private static let byFeedId = Dictionary(rides.flatMap { ride in ride.feedIds.map { ($0, ride) } }, uniquingKeysWith: { first, _ in first })
    private static let byName = Dictionary(rides.flatMap { ride in ride.names.map { (nameKey($0), ride) } }, uniquingKeysWith: { first, _ in first })
    private static let notRideKeys = Set(RideCatalogData.notRides.map(nameKey))
    private static let nameMemo = LookupMemo<CatalogRide?>()

    /// Spelling aside: case, punctuation, ™ and ®, "&" or "and", and a leading "the".
    static func nameKey(_ name: String) -> String {
        let words = name.lowercased().split(whereSeparator: \.isWhitespace).filter { $0 != "and" }
        let key = RideMetadata.normalize(words.joined())
        return key.hasPrefix("the") ? String(key.dropFirst(3)) : key
    }

    /// By name alone. Only a whole name counts: part of one could be a different ride.
    static func ride(named name: String, at resort: ParkGroup? = nil) -> CatalogRide? {
        let found = nameMemo.value(for: name) { byName[nameKey(name)] }
        return resort == nil || found?.resort == resort ? found : nil
    }

    static func ride(feedId: String) -> CatalogRide? {
        byFeedId[feedId] ?? RideAliases.shared.permanentId(for: feedId).flatMap { byId[$0] }
    }

    /// The ride a saved record belongs to. `resortRaw` is the record's resort: one the app no longer
    /// shows (Japan) never matches an Orlando ride of the same name.
    static func ride(feedId: String, name: String, resortRaw: String = "") -> CatalogRide? {
        let resort = ParkGroup(rawValue: resortRaw)
        if resort == nil, !resortRaw.isEmpty { return nil }
        let named = ride(named: name, at: resort)
        // A feed can hand a closed ride's id to its replacement; the name says which one you rode
        if let named, named.status == .closedForGood { return named }
        let known = ride(feedId: feedId)
        // ...and a closed ride's id under any other name is the replacement, not the ride that closed
        if known?.status == .closedForGood { return named }
        return known ?? named
    }

    static func isKnownNotARide(_ name: String) -> Bool { notRideKeys.contains(nameKey(name)) }

    // MARK: One ride, many feed ids

    /// What to compare two feed ids by: the permanent id, or the feed id itself for an unknown ride.
    static func key(_ feedId: String) -> String { ride(feedId: feedId)?.id ?? feedId }

    static func isSame(_ a: String, _ b: String) -> Bool { a == b || key(a) == key(b) }

    /// This feed id and every other one of the same ride
    static func feedIds(of feedId: String) -> [String] {
        guard let ride = ride(feedId: feedId) else { return [feedId] }
        let others = (ride.feedIds + RideAliases.shared.feedIds(for: ride.id)).filter { $0 != feedId }
        return [feedId] + others
    }

    /// The same rides, with every feed id each has had, so a plain `contains` finds them
    static func withAllIds(_ feedIds: Set<String>) -> Set<String> {
        feedIds.reduce(into: Set()) { all, id in all.formUnion(self.feedIds(of: id)) }
    }

    /// What's stored for this ride, under today's feed id or a former one
    static func value<Value>(of feedId: String, in values: [String: Value]) -> Value? {
        if let value = values[feedId] { return value }
        for id in feedIds(of: feedId) { if let value = values[id] { return value } }
        return nil
    }

    /// Which of today's rides these saved ids mean. A ride the feed lists twice (the railroad's
    /// stations) gives only the entry that was saved, or one of them if that one is gone.
    static func todaysRides(for saved: Set<String>, in live: [DisplayRide]) -> [DisplayRide] {
        let liveIds = Set(live.map(\.id))
        var formerRides = Set(saved.subtracting(liveIds).map(key))
        for id in saved.intersection(liveIds) { formerRides.remove(key(id)) }
        return live.filter { ride in saved.contains(ride.id) || formerRides.remove(key(ride.id)) != nil }
    }

    /// The ride in today's list that a saved id means, if it's there
    static func live(_ feedId: String, in rides: [DisplayRide]) -> DisplayRide? {
        if let ride = rides.first(where: { $0.id == feedId }) { return ride }
        let ids = Set(feedIds(of: feedId))
        return ids.count > 1 ? rides.first { ids.contains($0.id) } : nil
    }

    // MARK: Names

    /// The park's own name for the ride in a saved record, or the name it was saved with
    static func officialName(feedId: String, name: String, resortRaw: String = "") -> String {
        ride(feedId: feedId, name: name, resortRaw: resortRaw)?.name ?? name
    }
}

extension RideLog {
    /// The ride's official name today. Every log of one ride has the same one, so counts group by
    /// it. The log itself keeps the name you rode it under.
    var officialName: String { RideCatalog.officialName(feedId: rideId, name: rideName, resortRaw: resort) }

    /// The permanent id, or the saved feed id for a ride the catalog doesn't know
    var rideKey: String { RideCatalog.ride(feedId: rideId, name: rideName, resortRaw: resort)?.id ?? rideId }

    /// Is this a log of a ride the app shows today?
    func isOf(rideId other: String, named otherName: String) -> Bool {
        let mine = RideCatalog.ride(feedId: rideId, name: rideName, resortRaw: resort)
        let theirs = RideCatalog.ride(feedId: other, name: otherName)
        guard mine != nil || theirs != nil else { return rideId == other || rideName == otherName }
        return mine?.id == theirs?.id
    }
}

extension DisplayRide {
    /// For looking up its facts: the feed can change a ride's name and keep its id. Screens show `name`.
    var officialName: String { RideCatalog.officialName(feedId: id, name: name) }
}

extension PocketRide {
    var officialName: String { RideCatalog.officialName(feedId: rideId, name: name, resortRaw: resort) }
}

extension ParkListCache {
    /// Park id → resort, for the parks the app shows
    static func resortsByPark(defaults: UserDefaults = .standard) -> [String: ParkGroup] {
        Dictionary(ParkGroup.allCases.flatMap { group in (load(for: group, defaults: defaults) ?? []).map { ($0.id, group) } },
                   uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Height Checker

/// The Height Checker's three lists for a guest of one height.
struct HeightCheck {
    typealias Ride = (name: String, info: RideInfo)
    private(set) var canRide: [Ride] = []
    private(set) var cannotRide: [Ride] = []
    /// The park's own page doesn't settle the height, so these are never said to be rideable
    private(set) var notConfirmed: [Ride] = []

    /// `listed` is what the park lists today: a ride there that the catalog doesn't know is new, and
    /// its height isn't confirmed.
    init(resort: ParkGroup, listed: [String], heightCm: Double) {
        let new = Set(listed.filter { RideCatalog.ride(named: $0) == nil && !RideCatalog.isKnownNotARide($0) })
        let unknown = RideInfo(heightInches: nil, thrill: .family, type: .family, lightningLane: false, isHeightConfirmed: false)
        let rides = RideMetadata.catalog(for: resort).map { (name: $0.key, info: $0.value) } + new.map { (name: $0, info: unknown) }
        for ride in rides.sorted(by: { $0.name.localizedCompare($1.name) == .orderedAscending }) {
            if !ride.info.isHeightConfirmed { notConfirmed.append(ride) }
            else if ride.info.allows(heightCm: heightCm) { canRide.append(ride) }
            else { cannotRide.append(ride) }
        }
    }
}

// MARK: - Feed ids learned on this phone

/// Feed ids the catalog doesn't list, seen with a name it does: an id the feed has given a ride
/// since this version was built, or one it used before and that only old records still have.
/// Learned from the live feed and from records on this phone, and kept on this phone only.
final class RideAliases {
    static let shared = RideAliases()

    private let defaults: UserDefaults
    private static let storageKey = "rideFeedIdAliases"
    private static let currentKey = "rideCurrentFeedIds"
    private let lock = NSLock()
    /// feed id → permanent id
    private var learned: [String: String]
    private var byRide: [String: [String]]
    /// permanent id → the feed ids the feed is using now
    private var current: [String: [String]]
    /// Goes up when something is learned, so a stored answer knows it's out of date
    private var version = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        learned = defaults.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
        current = defaults.dictionary(forKey: Self.currentKey) as? [String: [String]] ?? [:]
        byRide = Self.grouped(learned)
    }

    private static func grouped(_ learned: [String: String]) -> [String: [String]] {
        Dictionary(grouping: learned.keys.sorted()) { learned[$0] ?? "" }
    }

    func permanentId(for feedId: String) -> String? { lock.withLock { learned[feedId] } }
    func feedIds(for permanentId: String) -> [String] { lock.withLock { byRide[permanentId] ?? [] } }
    var revision: Int { lock.withLock { version } }

    /// Records the ids the catalog doesn't know whose name it does.
    func learn(_ seen: some Sequence<(feedId: String, name: String, resortRaw: String)>) {
        var new: [String: String] = [:]
        for ride in seen where !ride.feedId.isEmpty && new[ride.feedId] == nil {
            let known = RideCatalog.ride(feedId: ride.feedId)
            guard known == nil || known?.status == .closedForGood else { continue }
            // An id learned from a ride that closed moves to the open ride that uses it now
            guard let named = RideCatalog.ride(feedId: "", name: ride.name, resortRaw: ride.resortRaw),
                  known == nil || named.status != .closedForGood else { continue }
            new[ride.feedId] = named.id
        }
        lock.withLock {
            new = new.filter { learned[$0.key] != $0.value }
            guard !new.isEmpty else { return }
            learned.merge(new) { _, new in new }
            byRide = Self.grouped(learned)
            version += 1
            defaults.set(learned, forKey: Self.storageKey)
        }
    }

    /// Recorded waits carry a park, not a resort. Ones from a park the app no longer shows (Japan, until
    /// Dec 2026) are left out: Tokyo's Space Mountain isn't Orlando's.
    func learnFromWaits(_ seen: some Sequence<(feedId: String, name: String, parkId: String)>, resortsByPark: [String: ParkGroup]) {
        learn(seen.compactMap { wait in resortsByPark[wait.parkId].map { (feedId: wait.feedId, name: wait.name, resortRaw: $0.rawValue) } })
    }

    /// Reads the names and ids on this phone's ride logs and alerts, away from the main thread.
    /// Once per launch, so a Must-Do or plan saved under a former id finds its ride.
    func learnFromRecords(in container: ModelContainer) async {
        await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let logs = (try? context.fetch(FetchDescriptor<RideLog>())) ?? []
            let alerts = (try? context.fetch(FetchDescriptor<RideAlert>())) ?? []
            self.learn(logs.map { (feedId: $0.rideId, name: $0.rideName, resortRaw: $0.resort) }
                + alerts.map { (feedId: $0.rideId, name: $0.rideName, resortRaw: $0.resortRaw ?? "") })
        }.value
    }

    /// The rides the feed lists now: learns any new id, and remembers which ids are in use.
    func noteLive(_ rides: [DisplayRide], resort: ParkGroup) {
        learn(rides.lazy.map { (feedId: $0.id, name: $0.name, resortRaw: resort.rawValue) })
        var now: [String: [String]] = [:]
        for ride in rides { if let known = RideCatalog.ride(feedId: ride.id) { now[known.id, default: []].append(ride.id) } }
        lock.withLock {
            let next = current.merging(now) { _, new in new }
            guard next != current else { return }
            current = next
            defaults.set(next, forKey: Self.currentKey)
        }
    }

    /// The id to ask the live feed (and the alerts server) about for a ride saved under this one
    func todaysId(for feedId: String) -> String {
        guard let ride = RideCatalog.ride(feedId: feedId) else { return feedId }
        let now = lock.withLock { current[ride.id] } ?? []
        return now.contains(feedId) ? feedId : now.first ?? feedId
    }
}
