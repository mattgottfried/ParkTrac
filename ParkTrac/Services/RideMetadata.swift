import SwiftUI

// MARK: - Enums

enum ThrillLevel: String, CaseIterable {
    case family    = "Family"
    case moderate  = "Moderate"
    case thrilling = "Thrilling"
    case extreme   = "Extreme"

    var color: Color {
        switch self {
        case .family:    return .green
        case .moderate:  return Color(red: 1, green: 0.75, blue: 0)
        case .thrilling: return .orange
        case .extreme:   return .red
        }
    }

    var systemImage: String {
        switch self {
        case .family:    return "face.smiling"
        case .moderate:  return "arrow.up.right"
        case .thrilling: return "bolt.fill"
        case .extreme:   return "flame.fill"
        }
    }
}

enum RideType: String {
    case coaster       = "Coaster"
    case darkRide      = "Dark Ride"
    case simulator     = "Simulator"
    case water         = "Water Ride"
    case aerial        = "Aerial"
    case transport     = "Transport"
    case family        = "Family Ride"
    case showOrLive    = "Show"
    case spinner       = "Spinner"

    var systemImage: String {
        switch self {
        case .coaster:    return "bolt.fill"
        case .darkRide:   return "moon.fill"
        case .simulator:  return "gamecontroller.fill"
        case .water:      return "drop.fill"
        case .aerial:     return "wind"
        case .transport:  return "tram.fill"
        case .family:     return "figure.2.and.child.holdinghands"
        case .showOrLive: return "theatermasks.fill"
        case .spinner:    return "arrow.2.circlepath"
        }
    }
}

struct RideInfo {
    let heightInches: Int?     // nil = no requirement, or not confirmed (`isHeightConfirmed`)
    let thrill: ThrillLevel
    let type: RideType
    let lightningLane: Bool    // true = Lightning Lane / Express Pass / Quick Queue
    /// False = the park's own page doesn't settle the height. Never "no requirement".
    var isHeightConfirmed = true
    /// Least height to ride without a companion, when the park gives one
    var aloneInches: Int? = nil
    var maxInches: Int? = nil
    var heightNote: String? = nil
    /// nil = the park doesn't say
    var indoors: Bool? = nil

    /// Minimum height in centimetres (the Height Checker can show either unit)
    var minimumCm: Double? { heightInches.map { Double($0) * 2.54 } }

    var hasHeightRequirement: Bool { minimumCm != nil }

    func isTooTall(heightCm guest: Double) -> Bool {
        maxInches.map { guest - 0.01 > Double($0) * 2.54 } ?? false
    }

    /// Can a guest of this height ride? Never yes for a height that isn't confirmed.
    func allows(heightCm guest: Double) -> Bool {
        guard isHeightConfirmed, !isTooTall(heightCm: guest) else { return false }
        guard let min = minimumCm else { return true }
        return guest + 0.01 >= min
    }
}

// MARK: - Height formatting

/// Shows each ride's height in inches (as published) or centimetres (converted, rounded).
enum HeightFormat {
    static func inches(_ info: RideInfo) -> Int? { info.heightInches }

    static func centimetres(_ info: RideInfo) -> Int? { info.heightInches.map(centimetres(atLeast:)) }

    /// A least height, rounded up like the parks do: 36 in is 92 cm, since 91 isn't tall enough.
    /// The 0.01 keeps an exact conversion where it is.
    static func centimetres(atLeast inches: Int) -> Int { Int((Double(inches) * 2.54 - 0.01).rounded(.up)) }
    /// A most height, rounded down
    static func centimetres(atMost inches: Int) -> Int { Int((Double(inches) * 2.54 + 0.01).rounded(.down)) }

    /// The stored height as the Height Checker's stepper shows it. Never more inches than the child
    /// has, and never changes what's stored: switching units can't make anyone tall enough.
    static func shown(cm: Double, metric: Bool) -> Int {
        metric ? Int((cm - 0.01).rounded(.up)) : Int(((cm + 0.01) / 2.54).rounded(.down))
    }

    /// "102 cm" / "40\"", nil when there's no requirement.
    static func short(_ info: RideInfo, metric: Bool) -> String? {
        metric ? centimetres(info).map { "\($0) cm" } : inches(info).map { "\($0)\"" }
    }

    /// For VoiceOver: "102 centimeters" / "40 inches".
    static func spoken(_ info: RideInfo, metric: Bool) -> String? {
        metric ? centimetres(info).map { "\($0) centimeters" } : inches(info).map { "\($0) inches" }
    }

    /// A guest's own height: "122 cm" / "4' 0\"".
    static func guest(cm: Double, metric: Bool) -> String {
        if metric { return "\(Int(cm.rounded())) cm" }
        let total = Int((cm / 2.54).rounded())
        return "\(total / 12)' \(total % 12)\""
    }
}

// MARK: - Lookup

enum RideMetadata {
    /// A resort's rides by official name, without the ones that closed for good or aren't open yet.
    /// The facts are in RideCatalogData.swift.
    static func catalog(for resort: ParkGroup) -> [String: RideInfo] {
        Dictionary(RideCatalog.rides.filter { $0.resort == resort && $0.status != .closedForGood && $0.status != .notOpenYet }
            .map { ($0.name, $0.info) }, uniquingKeysWith: { first, _ in first })
    }

    /// The coasters Coaster Collector asks for at each resort, by official name.
    static let resortCoasters: [ParkGroup: Set<String>] = badgeCoasters.mapValues { Set($0.map(\.name)) }

    private static let badgeCoasters = Dictionary(grouping: RideCatalog.rides.filter { RideCatalogData.badgeCoasters.contains($0.id) },
                                                  by: \.resort)

    /// True once every one of a resort's named coasters has been ridden at least once, under any
    /// name it has had.
    static func hasAllCoasters(for resort: ParkGroup, riddenNames: [String]) -> Bool {
        guard let roster = badgeCoasters[resort], !roster.isEmpty else { return false }
        return Set(roster.map(\.id)).isSubset(of: riddenNames.compactMap { RideCatalog.ride(named: $0, at: resort)?.id })
    }

    /// The park lists a single rider line for it, at Disney as well as Universal (SeaWorld doesn't
    /// publish any). Operations open and close these lines, so it's a line the ride *has*, not one
    /// that's open right now.
    static func hasSingleRider(name: String, resort: ParkGroup) -> Bool {
        RideCatalog.ride(named: name, at: resort)?.singleRider ?? false
    }

    /// Mostly indoors, so it keeps running (and you stay dry) in the rain. False when the park
    /// doesn't say.
    static func isIndoor(name: String, resort: ParkGroup) -> Bool {
        RideCatalog.ride(named: name, at: resort)?.indoors ?? false
    }

    /// Lowercased letters and digits only, so "Indiana Jones® Adventure: Temple…" and
    /// "Indiana Jones Adventure - Temple…" compare equal.
    static func normalize(_ name: String) -> String {
        // Bytes, not Characters: anything outside a–z / 0–9 (accents, ®, punctuation) is dropped
        String(decoding: name.lowercased().utf8.filter { (97...122).contains($0) || (48...57).contains($0) },
               as: UTF8.self)
    }

    /// A ride's facts by any name it has had, spelling aside. nil = a ride the catalog doesn't know.
    /// Called several times per ride while scrolling: a dictionary lookup, remembered per name.
    static func info(for name: String, resort: ParkGroup) -> RideInfo? {
        RideCatalog.ride(named: name, at: resort)?.info
    }
}

/// Remembers the answer to a lookup that never changes while the app runs. Safe from any thread
/// (Siri and background refresh look rides up too).
final class LookupMemo<Value> {
    private var values: [String: Value] = [:]
    private let lock = NSLock()

    func value(for key: String, make: () -> Value) -> Value {
        lock.lock()
        let known = values[key]
        lock.unlock()
        if let known { return known }
        // Worked out outside the lock: at worst two threads do the same small job once
        let value = make()
        lock.lock()
        values[key] = value
        lock.unlock()
        return value
    }
}

// MARK: - Alternate ride suggestion (pure)
// A shorter standby wait is the only accommodation left for a lot of guests since Disney
// tightened DAS eligibility — this surfaces the two real ways to cut a long standby without
// a return-time pass: a single rider queue on the same ride, or a similar ride nearby that's
// currently shorter. Never a manufactured claim about accessibility — just wait-time facts.

enum AlternateRideSuggestion {
    enum Kind: Equatable {
        case singleRider
        case similarRide(name: String, waitMinutes: Int)
    }

    /// Only worth suggesting an alternative once the wait is genuinely long.
    static let busyThresholdMinutes = 40

    /// `candidates` should be every other operating ride at the same park (not just Must-Dos),
    /// so a short-wait alternative can be found even if it isn't starred.
    static func suggest(rideName: String, waitMinutes: Int?, isOperating: Bool,
                        candidates: [(name: String, waitMinutes: Int?, isOperating: Bool)],
                        resort: ParkGroup) -> Kind? {
        guard isOperating, let wait = waitMinutes, wait >= busyThresholdMinutes else { return nil }
        if RideMetadata.hasSingleRider(name: rideName, resort: resort) { return .singleRider }
        guard let info = RideMetadata.info(for: rideName, resort: resort) else { return nil }
        let best = candidates
            .compactMap { c -> (name: String, wait: Int)? in
                guard c.isOperating, let cw = c.waitMinutes, cw < wait - 15, cw <= wait / 2,
                      let cInfo = RideMetadata.info(for: c.name, resort: resort), cInfo.type == info.type else { return nil }
                return (c.name, cw)
            }
            .min { $0.wait < $1.wait }
        guard let best else { return nil }
        return .similarRide(name: best.name, waitMinutes: best.wait)
    }
}

// MARK: - Rest stop suggestion (pure)
// Without a return-time pass, pacing a long day means finding somewhere to sit and cool off
// without adding a standby wait. Indoor rides and shows (already tracked via `isIndoor`) are
// the practical answer — no new geo data to maintain, no accessibility claim, just "here's
// somewhere air-conditioned and seated you can go right now."

enum RestStopSuggestion {
    enum Kind: Equatable {
        case show(name: String, startsInMinutes: Int)
        case ride(name: String, waitMinutes: Int)
    }

    /// A show starting soon beats an indoor ride (guaranteed seated, no line to stand in);
    /// among indoor rides, the shortest wait wins. nil if nothing indoor is available.
    static func pick(shows: [(name: String, isOperating: Bool, startsInMinutes: Int?)],
                     rides: [(name: String, isOperating: Bool, waitMinutes: Int?)],
                     resort: ParkGroup, showLeadMinutes: Int = 30) -> Kind? {
        let soonShow = shows
            .compactMap { s -> (name: String, minutes: Int)? in
                guard s.isOperating, let minutes = s.startsInMinutes, minutes <= showLeadMinutes else { return nil }
                return (s.name, minutes)
            }
            .min { $0.minutes < $1.minutes }
        if let soonShow { return .show(name: soonShow.name, startsInMinutes: soonShow.minutes) }

        let indoorRide = rides
            .compactMap { r -> (name: String, wait: Int)? in
                guard r.isOperating, let wait = r.waitMinutes, RideMetadata.isIndoor(name: r.name, resort: resort) else { return nil }
                return (r.name, wait)
            }
            .min { $0.wait < $1.wait }
        return indoorRide.map { .ride(name: $0.name, waitMinutes: $0.wait) }
    }

    static func text(_ kind: Kind) -> String {
        switch kind {
        case .show(let name, let minutes):
            return minutes <= 1 ? "\(name) is starting now — seated, indoors." : "\(name) starts in \(minutes) min — seated, indoors."
        case .ride(let name, let wait):
            return wait == 0 ? "\(name) — walk on, indoors." : "\(name) — \(wait) min wait, indoors."
        }
    }
}

// MARK: - Ride-type completion challenge (pure)
// "Ride every coaster this trip" — the same bingo mechanic as `ParkBingo`, bucketed by `RideType`
// instead of by park. Only rides with known metadata can be categorized; others are left out of
// the challenge entirely (not counted as unridden against a type they aren't in).

enum TypeBingo {
    static func progress(roster: [(name: String, type: RideType)], riddenThisTrip: Set<String>)
        -> [(type: RideType, ridden: Int, total: Int)] {
        var byType: [RideType: (ridden: Int, total: Int)] = [:]
        for r in roster {
            var entry = byType[r.type] ?? (ridden: 0, total: 0)
            entry.total += 1
            if riddenThisTrip.contains(r.name) { entry.ridden += 1 }
            byType[r.type] = entry
        }
        return byType.map { (type: $0.key, ridden: $0.value.ridden, total: $0.value.total) }
            .sorted { $0.type.rawValue < $1.type.rawValue }
    }
}

// MARK: - Thrill-level completion challenge (pure)
// "Ride every Extreme thrill ride this trip" — same bingo mechanic as `TypeBingo`, bucketed by
// `ThrillLevel` and ordered family → extreme rather than alphabetically.

enum ThrillBingo {
    static func progress(roster: [(name: String, level: ThrillLevel)], riddenThisTrip: Set<String>)
        -> [(level: ThrillLevel, ridden: Int, total: Int)] {
        var byLevel: [ThrillLevel: (ridden: Int, total: Int)] = [:]
        for r in roster {
            var entry = byLevel[r.level] ?? (ridden: 0, total: 0)
            entry.total += 1
            if riddenThisTrip.contains(r.name) { entry.ridden += 1 }
            byLevel[r.level] = entry
        }
        let order: [ThrillLevel] = [.family, .moderate, .thrilling, .extreme]
        return order.compactMap { level in byLevel[level].map { (level: level, ridden: $0.ridden, total: $0.total) } }
    }
}

// MARK: - Sensory heads-up (pure)
// Picking a ride without surprises — loud noises, darkness, or a sudden drop/launch/turn — is
// useful for anyone pacing a day without a return-time pass, not just a formal accessibility
// need. From the parks' own sensory and rider guides (RideCatalogData.swift, Jan 2027). No claim is
// made about a ride with no flags: the water parks, for one, aren't in the guides. Always defer to
// the parks' own live guides (Disney/Universal apps) for anything safety-relevant.

struct SensoryFlags: OptionSet {
    let rawValue: Int
    static let loud = SensoryFlags(rawValue: 1 << 0)
    static let dark = SensoryFlags(rawValue: 1 << 1)
    /// A sudden drop, launch, or turn — not just "fast," but a jump-scare-style moment.
    static let suddenMoment = SensoryFlags(rawValue: 1 << 2)

    var labels: [String] {
        var out: [String] = []
        if contains(.loud) { out.append("Loud") }
        if contains(.dark) { out.append("Dark") }
        if contains(.suddenMoment) { out.append("Sudden moments") }
        return out
    }
}

enum RideSensory {
    /// Nothing for a ride the guides don't describe or the catalog doesn't know
    static func flags(for name: String) -> SensoryFlags { RideCatalog.ride(named: name)?.senses ?? [] }
}
