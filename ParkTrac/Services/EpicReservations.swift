import Foundation
import Observation
import SwiftData
import UserNotifications

// MARK: - Epic Universe reservations & blockouts
//
// Universal's Dec 2026 passes: every Epic Universe visit on a pass needs a reservation (visit dates
// from Jan 4, 2027; at most 2 held at a time per Pass Member) and Silver/Bronze have Epic blockout
// dates. ThrillTrack doesn't book — the guest books in the Universal app and logs it here, so the
// app can show who's holding how many, warn about blockouts, and remind the night before.
// Reservations live in iCloud KVS (`epicReservations`, + UserDefaults mirror) so both phones see them.

/// Days are stored as "yyyy-MM-dd" in Orlando time, so a reservation never shifts with the phone's
/// time zone and keys compare correctly as strings.
enum EpicDay {
    static let timeZone = TimeZone(identifier: "America/New_York") ?? .current

    static func key(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// "Saturday, March 6"
    static func spoken(_ key: String) -> String {
        guard let d = date(key) else { return key }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        style.timeZone = timeZone
        return d.formatted(style)
    }

    /// "Mar 6"
    static func short(_ key: String) -> String {
        guard let d = date(key) else { return key }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = timeZone
        return d.formatted(style)
    }

    /// Noon on that day in Orlando (safe to show with any formatter)
    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

/// Someone in the household with a Universal pass. `key` is "self" for the pass in Settings →
/// Annual Passes (the first rater's name), "guest:<name>" for a party member.
struct EpicPassMember: Identifiable, Hashable {
    let key: String
    let name: String
    let tier: UniversalPassTier
    let hasEpic: Bool
    var id: String { key }

    static let selfKey = "self"
    static func guestKey(_ name: String) -> String { "guest:" + name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct EpicReservation: Codable, Identifiable, Equatable {
    var id = UUID()
    /// `EpicDay.key`
    var day: String
    var memberKeys: [String]
    /// Names at the time of booking, so a renamed or removed guest still reads right
    var memberNames: [String]
    var note: String = ""
}

/// A day the household wants but hasn't booked yet ("Watching for a Spot").
struct EpicWish: Codable, Identifiable, Equatable {
    var id = UUID()
    var day: String
    var memberKeys: [String]
    var memberNames: [String]
}

// MARK: - Pass members

enum EpicPassMembers {
    struct GuestPass {
        let name: String
        let hasUniversalPass: Bool
        let tierRaw: String
        let hasEpic: Bool
    }

    /// The Settings pass first (when set), then guests with a Universal pass.
    static func build(selfName: String, selfTier: UniversalPassTier, selfEpic: Bool,
                      guests: [GuestPass]) -> [EpicPassMember] {
        var out: [EpicPassMember] = []
        if selfTier != .none {
            out.append(EpicPassMember(key: EpicPassMember.selfKey, name: selfName, tier: selfTier, hasEpic: selfEpic))
        }
        for g in guests where g.hasUniversalPass {
            let name = g.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            out.append(EpicPassMember(key: EpicPassMember.guestKey(name), name: name,
                                      tier: UniversalPassTier(rawValue: g.tierRaw) ?? .none, hasEpic: g.hasEpic))
        }
        return out
    }

    /// Members as the app last saved them — for Siri, which runs without the UI.
    @MainActor
    static func current() -> [EpicPassMember] {
        (try? load()) ?? build(guests: [])
    }

    /// Throws when the party can't be read, for callers that mustn't mistake that for "no guests"
    @MainActor
    static func load() throws -> [EpicPassMember] {
        build(guests: try PersistenceController.container.mainContext.fetch(FetchDescriptor<Guest>()).map {
            GuestPass(name: $0.name, hasUniversalPass: $0.hasUniversalPass, tierRaw: $0.universalPassTier, hasEpic: $0.hasEpicUniverse)
        })
    }

    /// The Settings pass as last saved, plus these guests
    private static func build(guests: [GuestPass]) -> [EpicPassMember] {
        let kv = NSUbiquitousKeyValueStore.default, ud = UserDefaults.standard
        let tierRaw = kv.string(forKey: "universalPassTier") ?? ud.string(forKey: "universalPassTier") ?? ""
        let epic = kv.object(forKey: "universalPassEpic") != nil ? kv.bool(forKey: "universalPassEpic") : ud.bool(forKey: "universalPassEpic")
        let rawName = (kv.string(forKey: "raterOneName") ?? "").trimmingCharacters(in: .whitespaces)
        return build(selfName: rawName.isEmpty ? AppState.defaultRaterOneName : rawName,
                     selfTier: UniversalPassTier(rawValue: tierRaw) ?? .none, selfEpic: epic, guests: guests)
    }

    /// Spoken names → members. Empty or "everyone"/"both"/"all" → everyone with Epic; "me"/"I" → the Settings pass.
    static func match(_ names: [String], in members: [EpicPassMember]) -> [EpicPassMember] {
        let epic = members.filter(\.hasEpic)
        let words = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        if words.isEmpty || words.contains(where: { ["everyone", "both", "all", "us", "both of us"].contains($0) }) { return epic }
        return epic.filter { m in
            words.contains { w in
                w == m.name.lowercased() || m.name.lowercased().hasPrefix(w)
                    || (m.key == EpicPassMember.selfKey && ["me", "i", "myself"].contains(w))
            }
        }
    }
}

// MARK: - Blockouts

/// Epic Universe blockout dates by pass tier, inclusive day ranges. Silver and Bronze are read from
/// Universal's official blockout calendar (… Pass USF/IOA/EPIC → Universal Epic Universe, checked
/// Dec 3, 2026, through Dec 2027). Platinum and Gold: no Epic blockouts (Gold checked on the same
/// calendar). No pass visits before Jan 4, 2027 for anyone.
/// The app warns rather than refuses — Universal can change dates.
enum EpicBlockouts {
    struct Range: Equatable {
        let start: String
        let end: String
        func contains(_ day: String) -> Bool { day >= start && day <= end }
    }

    static let firstPassDay = "2027-01-04"

    static func ranges(for tier: UniversalPassTier) -> [Range] {
        switch tier {
        case .premier, .preferred, .none:
            return []
        case .power:     // Silver — Universal's calendar
            return [Range(start: "2026-12-01", end: "2027-01-03"),
                    Range(start: "2027-03-15", end: "2027-03-27"),
                    Range(start: "2027-12-18", end: "2027-12-31")]
        case .seasonal, .select:   // Bronze — Universal's calendar (Select is retired; treated like Bronze)
            return [Range(start: "2026-12-01", end: "2027-01-03"),
                    Range(start: "2027-01-16", end: "2027-01-18"),
                    Range(start: "2027-02-13", end: "2027-02-15"),
                    Range(start: "2027-03-15", end: "2027-04-03"),
                    Range(start: "2027-05-29", end: "2027-05-31"),
                    Range(start: "2027-07-01", end: "2027-07-31"),
                    Range(start: "2027-09-04", end: "2027-09-06"),
                    Range(start: "2027-10-09", end: "2027-10-11"),
                    Range(start: "2027-11-22", end: "2027-11-27"),
                    Range(start: "2027-12-18", end: "2027-12-31")]
        }
    }

    /// Whether a tier's dates were checked against Universal's own calendar.
    static func isConfirmed(_ tier: UniversalPassTier) -> Bool { tier != .select && tier != .none }

    static func isBlocked(_ day: String, tier: UniversalPassTier) -> Bool {
        day < firstPassDay || ranges(for: tier).contains { $0.contains(day) }
    }

    /// Blockouts that haven't ended yet, clipped to start no earlier than `from`.
    static func upcoming(for tier: UniversalPassTier, from day: String) -> [Range] {
        ranges(for: tier).filter { $0.end >= day && $0.end >= firstPassDay }.map {
            Range(start: max($0.start, max(day, firstPassDay)), end: $0.end)
        }
    }

    /// "Mar 15 – 27", "Dec 18 – 31, 2027", "Jul 4"
    static func text(_ range: Range, today: String) -> String {
        guard let s = EpicDay.date(range.start), let e = EpicDay.date(range.end) else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = EpicDay.timeZone
        let sameMonth = cal.component(.month, from: s) == cal.component(.month, from: e)
            && cal.component(.year, from: s) == cal.component(.year, from: e)
        let showYear = range.start.prefix(4) != today.prefix(4)
        var md = Date.FormatStyle.dateTime.month(.abbreviated).day()
        md.timeZone = EpicDay.timeZone
        let year = showYear ? ", \(range.end.prefix(4))" : ""
        if range.start == range.end { return s.formatted(md) + year }
        let endText = sameMonth ? "\(cal.component(.day, from: e))" : e.formatted(md)
        return "\(s.formatted(md)) – \(endText)\(year)"
    }
}

// MARK: - Rules

enum EpicReservationRules {
    static let maxHeld = 2

    /// Reservations still to come (today counts) that include this member.
    static func held(by key: String, in reservations: [EpicReservation], today: String) -> Int {
        reservations.filter { $0.day >= today && $0.memberKeys.contains(key) }.count
    }

    enum Issue: Equatable {
        case beforeOpening
        case inPast
        case noEpic(String)
        case blockedOut(String)
        case atLimit(String)

        var message: String {
            switch self {
            case .beforeOpening: return "Pass Member visits to Epic Universe start January 4, 2027."
            case .inPast: return "That date has already passed."
            case .noEpic(let name): return "\(name)'s pass doesn't include Epic Universe."
            case .blockedOut(let name): return "\(name)'s pass may be blocked out that day. Check Universal's calendar."
            case .atLimit(let name): return "\(name) already holds \(EpicReservationRules.maxHeld) reservations."
            }
        }
    }

    /// Warnings for a reservation on `day` for `members` (none of them stop the guest saving —
    /// the Universal app is the authority). `editing` is left out of the held counts.
    static func issues(day: String, members: [EpicPassMember], reservations: [EpicReservation],
                       today: String, editing: UUID? = nil) -> [Issue] {
        var out: [Issue] = []
        if day < today { out.append(.inPast) }
        if day < EpicBlockouts.firstPassDay { out.append(.beforeOpening) }
        let others = reservations.filter { $0.id != editing }
        for m in members {
            if !m.hasEpic { out.append(.noEpic(m.name)); continue }
            if day >= EpicBlockouts.firstPassDay && EpicBlockouts.isBlocked(day, tier: m.tier) {
                out.append(.blockedOut(m.name))
            }
            if held(by: m.key, in: others, today: today) >= maxHeld { out.append(.atLimit(m.name)) }
        }
        return out
    }

    /// Siri's reply after logging: the day, who, and any warnings worth hearing.
    static func loggedSummary(day: String, names: [String], issues: [Issue]) -> String {
        let when = EpicDay.spoken(day)
        var text = "Logged Epic Universe on \(when) for \(NameList.format(names))."
        let worth = issues.filter { if case .inPast = $0 { return false } else { return true } }
        if !worth.isEmpty { text += " " + worth.map(\.message).joined(separator: " ") }
        return text
    }

    /// "Next Epic Universe visit: Saturday, March 6 for Matt & Heather. Matt holds 1 of 2, Heather 1 of 2."
    static func nextSummary(reservations: [EpicReservation], members: [EpicPassMember], today: String) -> String {
        let upcoming = reservations.filter { $0.day >= today }.sorted { $0.day < $1.day }
        let epic = members.filter(\.hasEpic)
        let counts = epic.map { "\($0.name) \(held(by: $0.key, in: reservations, today: today)) of \(maxHeld)" }
        guard let next = upcoming.first else {
            return epic.isEmpty ? "No one has Epic Universe on their pass in ThrillTrack yet."
                : "No Epic Universe reservations logged. Each of you can hold \(maxHeld)."
        }
        let when = next.day == today ? "today" : EpicDay.spoken(next.day)
        var text = "Next Epic Universe visit: \(when) for \(NameList.format(next.memberNames))."
        if !counts.isEmpty { text += " Holding: " + counts.joined(separator: ", ") + "." }
        return text
    }

    /// "Epic Universe tomorrow for Matt & Heather"
    static func reminderBody(names: [String]) -> String {
        "Epic Universe reservation tomorrow for \(NameList.format(names)). Have the Universal app ready at the gate."
    }
}

// MARK: - Store

@Observable
final class EpicReservationService {
    static let shared = EpicReservationService()

    private static let storageKey = "epicReservations"
    private static let wishKey = "epicWishes"
    private static let wishReminderId = "epic-wish-daily"
    private let icloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard

    private(set) var reservations: [EpicReservation] = []
    private(set) var wishes: [EpicWish] = []

    private init() {
        reservations = Self.decode(icloud.data(forKey: Self.storageKey) ?? defaults.data(forKey: Self.storageKey))
        wishes = Self.decodeWishes(icloud.data(forKey: Self.wishKey) ?? defaults.data(forKey: Self.wishKey))
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if let data = self.icloud.data(forKey: Self.storageKey) {
                self.reservations = Self.decode(data)
                self.defaults.set(data, forKey: Self.storageKey)
                self.rescheduleReminders()
            }
            if let data = self.icloud.data(forKey: Self.wishKey) {
                self.wishes = Self.decodeWishes(data)
                self.defaults.set(data, forKey: Self.wishKey)
                self.rescheduleWishReminder()
                Task { @MainActor in InstantAlertsService.shared.watchesChanged() }
            }
        }
    }

    var upcoming: [EpicReservation] {
        let today = EpicDay.key(.now)
        return reservations.filter { $0.day >= today }.sorted { $0.day < $1.day }
    }

    func reservation(on day: String) -> EpicReservation? {
        reservations.first { $0.day == day }
    }

    func save(_ reservation: EpicReservation) {
        if let i = reservations.firstIndex(where: { $0.id == reservation.id }) {
            reservations[i] = reservation
        } else {
            reservations.append(reservation)
        }
        persist()
        scheduleReminder(reservation)
        clearWishes(on: reservation.day)
    }

    func remove(_ id: UUID) {
        reservations.removeAll { $0.id == id }
        persist()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminderId(id)])
    }

    private func persist() {
        // Keep a year of history; older visits aren't needed for the hold count
        let cutoff = EpicDay.key(Calendar.current.date(byAdding: .day, value: -365, to: .now) ?? .now)
        reservations.removeAll { $0.day < cutoff }
        guard let data = try? JSONEncoder().encode(reservations) else { return }
        icloud.set(data, forKey: Self.storageKey)
        defaults.set(data, forKey: Self.storageKey)
    }

    // MARK: Watching for a spot

    var activeWishes: [EpicWish] {
        let today = EpicDay.key(.now)
        return wishes.filter { $0.day >= today }.sorted { $0.day < $1.day }
    }

    func saveWish(_ wish: EpicWish) {
        if let i = wishes.firstIndex(where: { $0.id == wish.id }) { wishes[i] = wish } else { wishes.append(wish) }
        persistWishes()
    }

    func removeWish(_ id: UUID) {
        wishes.removeAll { $0.id == id }
        persistWishes()
    }

    /// Got it: the watched day becomes a reservation for the same people.
    func book(_ wish: EpicWish) {
        save(EpicReservation(day: wish.day, memberKeys: wish.memberKeys, memberNames: wish.memberNames))
        removeWish(wish.id)
    }

    /// Logging a reservation (here or via Siri) clears a watch for that day.
    func clearWishes(on day: String) {
        guard wishes.contains(where: { $0.day == day }) else { return }
        wishes.removeAll { $0.day == day }
        persistWishes()
    }

    private func persistWishes() {
        let today = EpicDay.key(.now)
        wishes.removeAll { $0.day < today }
        if let data = try? JSONEncoder().encode(wishes) {
            icloud.set(data, forKey: Self.wishKey)
            defaults.set(data, forKey: Self.wishKey)
        }
        rescheduleWishReminder()
        Task { @MainActor in InstantAlertsService.shared.watchesChanged() }   // the server watches these
    }

    /// Earlier builds scheduled a daily 8 AM "go check" nudge; the availability watcher replaces it.
    func rescheduleWishReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.wishReminderId])
    }

    static func decodeWishes(_ data: Data?) -> [EpicWish] {
        data.flatMap { try? JSONDecoder().decode([EpicWish].self, from: $0) } ?? []
    }

    static func decode(_ data: Data?) -> [EpicReservation] {
        data.flatMap { try? JSONDecoder().decode([EpicReservation].self, from: $0) } ?? []
    }

    // MARK: Reminders (7 PM Orlando time the night before)

    private static func reminderId(_ id: UUID) -> String { "epic-res-\(id.uuidString)" }

    private func scheduleReminder(_ r: EpicReservation) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.reminderId(r.id)])
        guard let day = EpicDay.date(r.day) else { return }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = EpicDay.timeZone
        guard let eve = cal.date(byAdding: .day, value: -1, to: day),
              let fire = cal.date(bySettingHour: 19, minute: 0, second: 0, of: eve), fire > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = "Epic Universe Tomorrow"
        content.body = EpicReservationRules.reminderBody(names: r.memberNames)
        content.sound = .default
        let comps = cal.dateComponents(in: EpicDay.timeZone, from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.reminderId(r.id), content: content, trigger: trigger))
    }

    /// After a change from the other phone, make this phone's reminders match.
    private func rescheduleReminders() {
        UNUserNotificationCenter.current().getPendingNotificationRequests { [weak self] pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix("epic-res-") }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: stale)
            DispatchQueue.main.async { self?.upcoming.forEach { self?.scheduleReminder($0) } }
        }
    }
}

// MARK: - Live availability (Parky API)
//
// api.parkypass.com publishes Universal's own Pass Member reservation calendar per pass type
// ("segment"), free for in-app use on three conditions (parkypass.com/terms#parky-api): every
// screen showing the data links to parkypass.com ("Live data from parkypass.com"), responses are
// cached at least as long as their Cache-Control (5 min), and the data isn't resold. No key needed
// at our volume (30 req/min, 1,000/day keyless). Data reaches about ten weeks out — later days
// come back missing, which shows as "Not on the calendar yet".

enum EpicAvailability {
    enum Status: String, Codable, Equatable {
        case open, full, blocked, unknown

        var label: String {
            switch self {
            case .open: return "Open"
            case .full: return "Full"
            case .blocked: return "Blocked"
            case .unknown: return "Not on the calendar yet"
            }
        }
    }

    static let endpoint = "https://api.parkypass.com/v1/resorts/universal-orlando/park-availability"
    static let attributionText = "Live data from parkypass.com"
    static let attributionURL = URL(string: "https://parkypass.com/")!

    /// Parky's segment for a pass with Epic Universe ("ap_silver_pass_usf_ioa_epic").
    static func segment(for tier: UniversalPassTier, volcanoBay: Bool = false) -> String? {
        let name: String
        switch tier {
        case .premier: name = "platinum"
        case .preferred: name = "gold"
        case .power: name = "silver"
        case .seasonal, .select: name = "bronze"
        case .none: return nil
        }
        return "ap_\(name)_pass_usf_ioa_epic" + (volcanoBay ? "_vb" : "")
    }

    private struct Response: Decodable {
        struct Day: Decodable { let date: String; let parks: [Park] }
        struct Park: Decodable { let park_key: String; let segments: [Segment] }
        struct Segment: Decodable {
            let segment: String
            let available: Bool?
            let fully_booked: Bool?
            let blocked: Bool?
        }
        let days: [Day]?
    }

    /// Epic Universe only: day → segment → status.
    static func parse(_ data: Data) -> [String: [String: Status]] {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [:] }
        var out: [String: [String: Status]] = [:]
        for day in r.days ?? [] {
            for park in day.parks where park.park_key == "epic-universe" {
                for s in park.segments {
                    let status: Status
                    if s.blocked == true { status = .blocked }
                    else if s.available == true { status = .open }
                    else if s.fully_booked == true || s.available == false { status = .full }
                    else { status = .unknown }
                    out[day.date, default: [:]][s.segment] = status
                }
            }
        }
        return out
    }

    /// A group can book only if every member's pass is open that day.
    static func combined(day: String, segments: [String], table: [String: [String: Status]]) -> Status {
        guard !segments.isEmpty else { return .unknown }
        let each = segments.map { table[day]?[$0] ?? .unknown }
        if each.contains(.unknown) { return .unknown }
        if each.contains(.blocked) { return .blocked }
        if each.allSatisfy({ $0 == .open }) { return .open }
        return .full
    }

    /// Request windows (≤ 31 days each) covering the watched days.
    static func windows(for days: [String]) -> [(start: String, count: Int)] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = EpicDay.timeZone
        let sorted = Array(Set(days)).sorted()
        var out: [(start: String, count: Int)] = []
        var i = 0
        while i < sorted.count {
            guard let start = EpicDay.date(sorted[i]) else { i += 1; continue }
            var last = start
            var j = i
            while j < sorted.count, let d = EpicDay.date(sorted[j]),
                  (cal.dateComponents([.day], from: start, to: d).day ?? 99) <= 30 {
                last = d; j += 1
            }
            let count = (cal.dateComponents([.day], from: start, to: last).day ?? 0) + 1
            out.append((start: sorted[i], count: count))
            i = max(j, i + 1)
        }
        return out
    }

    /// Notify once when a watched day becomes bookable.
    static func shouldAlert(previous: Status?, now: Status) -> Bool { now == .open && previous != .open }

    /// Same text as `epicAlertBody` in server/logic.ts (with Parky's required credit).
    static func alertBody(day: String, names: [String]) -> String {
        "Pass Member reservations are open on \(EpicDay.spoken(day)) for \(NameList.format(names)). Book it in the Universal app, then tap I Booked It in ThrillTrack. \(attributionText)"
    }
}

/// Checks the watched days against Parky's calendar — when the app opens, on the Epic Universe
/// screen, and in background refresh — and notifies when one opens for everyone going.
@MainActor
@Observable
final class EpicAvailabilityService {
    static let shared = EpicAvailabilityService()

    private(set) var table: [String: [String: EpicAvailability.Status]] = [:]
    private(set) var lastChecked: Date?
    private var checking = false
    private static let lastStatusKey = "epicWishLastStatus"

    /// Every member of a wish who has a pass segment, by key.
    func segments(for memberKeys: [String]) -> [String] {
        Self.segments(for: memberKeys, members: EpicPassMembers.current())
    }

    static func segments(for memberKeys: [String], members: [EpicPassMember]) -> [String] {
        memberKeys.compactMap { key in
            members.first { $0.key == key }.flatMap { EpicAvailability.segment(for: $0.tier) }
        }
    }

    func status(for wish: EpicWish) -> EpicAvailability.Status {
        EpicAvailability.combined(day: wish.day, segments: segments(for: wish.memberKeys), table: table)
    }

    /// `force` still honours Parky's 5-minute cache; otherwise at most every 15 minutes.
    func checkIfDue(force: Bool = false) async {
        let wishes = EpicReservationService.shared.activeWishes
        guard !wishes.isEmpty, !checking else { return }
        if let last = lastChecked, Date.now.timeIntervalSince(last) < (force ? 300 : 900) { return }
        checking = true
        defer { checking = false }

        var fresh: [String: [String: EpicAvailability.Status]] = [:]
        for w in EpicAvailability.windows(for: wishes.map(\.day)) {
            guard !Task.isCancelled else { return }   // a background refresh out of time; the next one checks
            guard var comps = URLComponents(string: EpicAvailability.endpoint) else { continue }
            comps.queryItems = [URLQueryItem(name: "date", value: w.start), URLQueryItem(name: "days", value: String(w.count))]
            guard let url = comps.url,
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            fresh.merge(EpicAvailability.parse(data)) { _, new in new }
        }
        guard !Task.isCancelled else { return }
        lastChecked = .now
        guard !fresh.isEmpty else { return }
        table.merge(fresh) { _, new in new }

        var last = (UserDefaults.standard.dictionary(forKey: Self.lastStatusKey) as? [String: String]) ?? [:]
        for w in wishes {
            let now = status(for: w)
            let previous = last[w.id.uuidString].flatMap(EpicAvailability.Status.init(rawValue:))
            // The alerts server pushes for this day within ~5 min; only alert here when it isn't covering
            if EpicAvailability.shouldAlert(previous: previous, now: now),
               !InstantAlertsService.shared.covers("epic-\(w.id.uuidString)") { notify(w) }
            last[w.id.uuidString] = now.rawValue
        }
        let live = Set(wishes.map(\.id.uuidString))
        UserDefaults.standard.set(last.filter { live.contains($0.key) }, forKey: Self.lastStatusKey)
    }

    private func notify(_ w: EpicWish) {
        let content = UNMutableNotificationContent()
        content.title = "Epic Universe Is Open"
        content.body = EpicAvailability.alertBody(day: w.day, names: w.memberNames)
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "epic-open-\(w.id.uuidString)", content: content, trigger: nil))
    }
}
