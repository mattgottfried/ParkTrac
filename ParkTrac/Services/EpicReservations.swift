import Foundation
import Observation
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
            case .blockedOut(let name): return "\(name)'s pass may be blocked out that day — check Universal's calendar."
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
    private let icloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard

    private(set) var reservations: [EpicReservation] = []

    private init() {
        reservations = Self.decode(icloud.data(forKey: Self.storageKey) ?? defaults.data(forKey: Self.storageKey))
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: NSUbiquitousKeyValueStore.default, queue: .main
        ) { [weak self] _ in
            guard let self, let data = self.icloud.data(forKey: Self.storageKey) else { return }
            self.reservations = Self.decode(data)
            self.defaults.set(data, forKey: Self.storageKey)
            self.rescheduleReminders()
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
