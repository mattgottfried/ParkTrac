import Foundation
import Observation

// MARK: - Parky data via the alerts server
//
// The alerts server (`server/parkydata.ts`) fetches Parky (api.parkypass.com, key on the server)
// and translates rides to themeparks.wiki ids. Every screen showing this data shows Parky's
// credit link (`ParkyCredit`). Parky covers the Walt Disney World and Universal Orlando parks
// (not Volcano Bay / water parks / SeaWorld) — elsewhere these calls just return nothing.

enum ParkyCredit {
    static let text = "Live data from parkypass.com"
    static let url = URL(string: "https://parkypass.com/")!
}

struct RideReliability: Decodable, Equatable {
    let rideId: String
    let uptimePct: Double
    let outagesPerDay: Double
    let averageOutageMinutes: Double?
    let longestOutageMinutes: Double?
    let daysObserved: Int

    /// "Up 94% · about 1 outage a day · usually back in ~20 min"
    var summary: String {
        var parts = ["Up \(Int(uptimePct.rounded()))%"]
        if outagesPerDay >= 0.95 {
            parts.append("about \(Int(outagesPerDay.rounded())) outage\(outagesPerDay >= 1.5 ? "s" : "") a day")
        } else if outagesPerDay > 0 {
            let perWeek = Int((outagesPerDay * 7).rounded())
            parts.append(perWeek <= 1 ? "rarely breaks down" : "about \(perWeek) outages a week")
        } else {
            parts.append("no outages lately")
        }
        if let back = backText { parts.append(back) }
        return parts.joined(separator: " · ")
    }

    /// "usually back in ~20 min" — nil without outage history
    var backText: String? {
        guard let avg = averageOutageMinutes, avg > 0, outagesPerDay > 0 else { return nil }
        let m = avg < 60 ? "~\(Int((avg / 5).rounded() * 5)) min" : String(format: "~%.1f hr", avg / 60)
        return "usually back in \(m)"
    }
}

struct ParkConditions: Decodable, Equatable {
    struct Weather: Decodable, Equatable {
        let summary: String?
        let temperatureF: Double?
        let feelsLikeF: Double?
        let precipitationChance: Double?
        let lightningRisk: String
        let thunderstormAlert: Bool
        let severeAlert: Bool
        let alerts: [String]
    }
    let weather: Weather?

    /// "Lightning risk high" / "Thunderstorm alert" — nil when there's nothing worth a banner
    var headsUp: String? {
        guard let w = weather else { return nil }
        if w.severeAlert, let a = w.alerts.first { return a }
        if w.thunderstormAlert { return "Thunderstorm alert" }
        if w.lightningRisk == "high" { return "Lightning risk high — outdoor coasters may pause" }
        if w.lightningRisk == "moderate" { return "Lightning risk moderate" }
        return nil
    }

    /// Outdoor rides should be avoided right now (fed into the live plan like a rain hour)
    var avoidOutdoorNow: Bool {
        guard let w = weather else { return false }
        return w.lightningRisk == "high" || w.thunderstormAlert || w.severeAlert
    }
}

struct TicketPrices: Decodable, Equatable {
    let date: String?
    /// Parky park key → one-day adult gate price
    let prices: [String: Double]
    let parkToPark: Double?

    func price(for park: DisneyPark) -> Double? {
        switch park {
        case .magicKingdom: return prices["magic-kingdom"]
        case .epcot: return prices["epcot"]
        case .hollywoodStudios: return prices["hollywood-studios"]
        case .animalKingdom: return prices["animal-kingdom"]
        case .parkHopper, .parkHopperPlus: return parkToPark
        }
    }

    func price(for park: UniversalPark) -> Double? {
        switch park {
        case .epicUniverse: return prices["epic-universe"]
        case .studiosOrIOA: return prices["universal-studios-florida"] ?? prices["islands-of-adventure"]
        case .parkToPark: return parkToPark
        case .volcanoBay: return nil
        }
    }
}

/// One return-pass product's price on a day (Lightning Lane Multi/Premier Pass, Universal Express).
struct PassPrice: Decodable, Equatable, Identifiable {
    let product: String
    let name: String
    let price: Double
    let available: Bool
    var id: String { product }

    /// "Multi Pass $35" — short enough for one line per park
    var shortText: String {
        let short = name.replacingOccurrences(of: "Lightning Lane ", with: "")
            .replacingOccurrences(of: "Universal ", with: "")
        return "\(short) \(price.formatted(.currency(code: "USD").precision(.fractionLength(price.rounded() == price ? 0 : 2))))"
            + (available ? "" : " (sold out)")
    }
}

/// Parky's park keys (mirror of `parkyParkKey` in server/fastlive.ts), Orlando only
enum ParkyParks {
    static func key(forParkName name: String) -> String? {
        let n = name.lowercased()
        if n.contains("magic kingdom") { return "magic-kingdom" }
        if n.contains("epcot") { return "epcot" }
        if n.contains("hollywood studios") { return "hollywood-studios" }
        if n.contains("animal kingdom") { return "animal-kingdom" }
        if n.contains("islands of adventure") { return "islands-of-adventure" }
        if n.contains("epic universe") { return "epic-universe" }
        if n.contains("universal studios florida") { return "universal-studios-florida" }
        return nil
    }

    /// Theme parks per Orlando resort, with short labels for a one-line day summary
    static func parks(for resort: ParkGroup) -> [(key: String, label: String)] {
        switch resort {
        case .disney: return [("magic-kingdom", "MK"), ("epcot", "EPCOT"), ("hollywood-studios", "HS"), ("animal-kingdom", "AK")]
        case .universal: return [("universal-studios-florida", "USF"), ("islands-of-adventure", "IOA"), ("epic-universe", "Epic")]
        default: return []
        }
    }
}

/// A separately ticketed event night (party, Halloween Horror Nights…) from Parky.
struct EventNight: Decodable, Identifiable, Equatable {
    let event: String
    let name: String
    /// "yyyy-MM-dd", park-local
    let date: String
    let park: String?
    /// "on_sale", "sold_out", …
    let status: String
    let available: Bool
    let price: Double?
    var id: String { "\(event)|\(date)" }

    /// "Magic Kingdom" from Parky's park key
    var parkName: String? {
        park.map { $0.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
    }
}

/// A night the household wants tickets for (sold out now): the server pushes when it's back on sale.
struct EventNightWatch: Codable, Equatable, Identifiable {
    var event: String
    var name: String
    var date: String
    /// "walt-disney-world" / "universal-orlando"
    var resortKey: String
    var id: String { "event-\(event)-\(date)" }
}

/// Fetches and caches the server's `/v1/parky/*` endpoints.
actor ParkyClient {
    static let shared = ParkyClient()

    private var cache: [String: (at: Date, data: Data)] = [:]
    private let decoder = JSONDecoder()

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem], ttl: TimeInterval) async -> T? {
        let key = path + query.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        if let hit = cache[key], Date.now.timeIntervalSince(hit.at) < ttl {
            return try? decoder.decode(T.self, from: hit.data)
        }
        let server = (UserDefaults.standard.string(forKey: "instantAlertsServerURL") ?? InstantAlertsService.defaultServerURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, var comps = URLComponents(string: server) else { return nil }
        comps.path = (comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path) + path
        comps.queryItems = query
        guard let url = comps.url,
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let value = try? decoder.decode(T.self, from: data) else {
            return cache[key].flatMap { try? decoder.decode(T.self, from: $0.data) }
        }
        cache[key] = (.now, data)
        return value
    }

    private struct ReliabilityResponse: Decodable { let rides: [RideReliability] }

    func reliability(parkId: String) async -> [RideReliability] {
        let r: ReliabilityResponse? = await get("/v1/parky/reliability", query: [.init(name: "parkId", value: parkId)], ttl: 3600)
        return r?.rides ?? []
    }

    func conditions(parkId: String) async -> ParkConditions? {
        await get("/v1/parky/conditions", query: [.init(name: "parkId", value: parkId)], ttl: 120)
    }

    struct BestTimesRide: Decodable {
        let rideId: String
        /// "9" → 24 (hour → predicted wait)
        let hours: [String: Int]
        let bestStart: Int?
        let bestEnd: Int?
    }
    private struct BestTimesResponse: Decodable { let rides: [BestTimesRide] }

    /// Predicted waits by hour for every ride in a park on a date (`date`: "yyyy-MM-dd")
    func bestTimes(parkId: String, date: String) async -> [BestTimesRide] {
        let r: BestTimesResponse? = await get("/v1/parky/best-times",
                                              query: [.init(name: "parkId", value: parkId), .init(name: "date", value: date)],
                                              ttl: 3600)
        return r?.rides ?? []
    }

    private struct PassPricesResponse: Decodable { let prices: [PassPrice] }

    /// Return-pass prices for a Parky park key on a date ("yyyy-MM-dd")
    func passPrices(park: String, date: String) async -> [PassPrice] {
        let r: PassPricesResponse? = await get("/v1/parky/pass-prices",
                                               query: [.init(name: "park", value: park), .init(name: "date", value: date)],
                                               ttl: 6 * 3600)
        return r?.prices ?? []
    }

    private struct HotelsResponse: Decodable { let hotels: [HotelNight] }

    /// 7 nights of availability for every hotel at a resort ("wdw"/"uor") from `date`
    func hotels(resort: String, date: String) async -> [HotelNight] {
        let r: HotelsResponse? = await get("/v1/parky/hotels",
                                           query: [.init(name: "resort", value: resort), .init(name: "date", value: date)],
                                           ttl: 6 * 3600)
        return r?.hotels ?? []
    }

    private struct BusHotelsResponse: Decodable { let hotels: [String] }

    /// Disney resort hotels with bus service (for the Settings picker)
    func busHotels() async -> [String] {
        let r: BusHotelsResponse? = await get("/v1/parky/bus-hotels", query: [], ttl: 24 * 3600)
        return r?.hotels ?? []
    }

    /// Next buses from a Disney resort hotel (every stop there)
    func buses(hotel: String) async -> [BusStopTimes] {
        let r: BusesResponse? = await get("/v1/parky/buses", query: [.init(name: "hotel", value: hotel)], ttl: 45)
        return r?.stops ?? []
    }
    private struct BusesResponse: Decodable { let stops: [BusStopTimes] }

    private struct EventsResponse: Decodable { let nights: [EventNight] }

    /// `resort`: "wdw" or "uor"
    func events(resort: String) async -> [EventNight] {
        let r: EventsResponse? = await get("/v1/parky/events", query: [.init(name: "resort", value: resort)], ttl: 900)
        return r?.nights ?? []
    }

    /// `resort`: "wdw" or "uor"; `date`: "yyyy-MM-dd" (resort-local)
    func tickets(resort: String, date: String) async -> TicketPrices? {
        await get("/v1/parky/tickets", query: [.init(name: "resort", value: resort), .init(name: "date", value: date)],
                  ttl: 6 * 3600)
    }
}

/// What the UI shows: reliability by ride id and conditions by park id, refreshed from the Wait
/// Times refresh (reliability ≤ hourly, conditions ≤ every 2 min — the client caches).
@MainActor
@Observable
final class ParkyStore {
    static let shared = ParkyStore()

    private(set) var reliability: [String: RideReliability] = [:]
    private(set) var conditions: [String: ParkConditions] = [:]
    /// "yyyy-MM-dd" → ride id → hour → predicted wait
    private(set) var predictions: [String: [String: [Int: Int]]] = [:]

    /// Parky's predicted waits for a ride on a day (empty when Parky has none)
    func predicted(rideId: String, day: Date) -> [Int: Int] {
        predictions[EpicDay.key(day)]?[rideId] ?? [:]
    }

    func loadPredictions(parkIds: [String], day: Date) async {
        let key = EpicDay.key(day)
        var found: [String: [Int: Int]] = [:]
        for id in parkIds {
            for r in await ParkyClient.shared.bestTimes(parkId: id, date: key) {
                var hours: [Int: Int] = [:]
                for (h, w) in r.hours { if let hour = Int(h) { hours[hour] = w } }
                found[r.rideId] = hours
            }
        }
        // One update, and only for real changes: writing ride by ride redrew every screen showing these
        let merged = (predictions[key] ?? [:]).merging(found) { _, new in new }
        if merged != predictions[key] ?? [:] { predictions[key] = merged }
    }

    func refresh(parkIds: [String]) async {
        var rides: [String: RideReliability] = [:]
        var parks: [String: ParkConditions] = [:]
        for id in parkIds {
            for r in await ParkyClient.shared.reliability(parkId: id) { rides[r.rideId] = r }
            if let c = await ParkyClient.shared.conditions(parkId: id) { parks[id] = c }
        }
        let allRides = reliability.merging(rides) { _, new in new }
        if allRides != reliability { reliability = allRides }
        let allParks = conditions.merging(parks) { _, new in new }
        if allParks != conditions { conditions = allParks }
    }

    /// True when any of these parks wants indoor routing right now (lightning / storms)
    func avoidOutdoorNow(parkIds: [String]) -> Bool {
        parkIds.contains { conditions[$0]?.avoidOutdoorNow == true }
    }
}

/// Event nights per resort, and this phone's watched nights (UserDefaults — per device, like
/// Lightning Lane watches, so paired phones don't both alert unless both watch).
@MainActor
@Observable
final class EventNightService {
    static let shared = EventNightService()
    private static let key = "eventNightWatches"

    private(set) var nights: [ParkGroup: [EventNight]] = [:]
    private(set) var watches: [EventNightWatch] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([EventNightWatch].self, from: data) {
            watches = saved
        }
        pruneOld()
    }

    static func parkyResort(_ resort: ParkGroup) -> (short: String, key: String)? {
        switch resort {
        case .disney: return ("wdw", "walt-disney-world")
        case .universal: return ("uor", "universal-orlando")
        default: return nil
        }
    }

    func refresh(resort: ParkGroup) async {
        guard let r = Self.parkyResort(resort) else { return }
        nights[resort] = await ParkyClient.shared.events(resort: r.short).sorted { $0.date < $1.date }
    }

    func isWatching(_ night: EventNight) -> Bool { watches.contains { $0.event == night.event && $0.date == night.date } }

    func toggle(_ night: EventNight, resort: ParkGroup) {
        guard let r = Self.parkyResort(resort) else { return }
        if isWatching(night) {
            watches.removeAll { $0.event == night.event && $0.date == night.date }
        } else {
            watches.append(EventNightWatch(event: night.event, name: night.name, date: night.date, resortKey: r.key))
        }
        save()
        InstantAlertsService.shared.watchesChanged()
    }

    private func pruneOld() {
        let today = EpicDay.key(.now)
        let before = watches.count
        watches.removeAll { $0.date < today }
        if watches.count != before { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(watches) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

// MARK: - Disney buses (Parky, from Disney's own bus tracking)

struct BusStopTimes: Decodable, Equatable {
    struct Route: Decodable, Equatable {
        let to: String
        let departsAt: String?
        let arrivesAt: String?
        let frequencyMinutes: Int?
    }
    let name: String
    let routes: [Route]
}

/// The next bus to each destination from your hotel (pure, unit tested).
enum BusTimes {
    struct Next: Equatable, Identifiable {
        let destination: String
        let departs: Date
        let arrives: Date?
        var id: String { destination }
    }

    /// Settings key: the Disney resort hotel you're staying at ("" = none)
    static let hotelKey = "disneyResortHotel"

    private static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// Earliest upcoming departure per destination across the hotel's stops, soonest first.
    /// Departures more than a minute in the past are dropped.
    static func next(stops: [BusStopTimes], now: Date = .now) -> [Next] {
        var best: [String: Next] = [:]
        for stop in stops {
            for r in stop.routes {
                guard let d = parse(r.departsAt), d > now.addingTimeInterval(-60) else { continue }
                if let cur = best[r.to], cur.departs <= d { continue }
                best[r.to] = Next(destination: r.to, departs: d, arrives: parse(r.arrivesAt))
            }
        }
        return best.values.sorted { $0.departs < $1.departs }
    }

    /// "Magic Kingdom Park leaves in 9 min (12:12), arrives 12:32"
    static func line(_ n: Next, now: Date = .now) -> String {
        let mins = max(0, Int((n.departs.timeIntervalSince(now) / 60).rounded()))
        let f = ParkTime.formatter("h:mm", ParkGroup.disney.timeZone)
        let time = f.string(from: n.departs)
        var s = mins == 0 ? "\(n.destination) leaving now (\(time))" : "\(n.destination) in \(mins) min (\(time))"
        if let a = n.arrives { s += ", arrives \(f.string(from: a))" }
        return s
    }
}

// MARK: - Hotel availability (Parky's daily check of Disney's / Universal's sites)

struct HotelNight: Decodable, Equatable, Identifiable {
    let name: String
    /// "yyyy-MM-dd"
    let night: String
    let available: Bool
    let rate: Double?
    let roomType: String?
    let roomsLeft: Int?
    var id: String { "\(name)|\(night)" }

    /// "$212 · Standard Room · 3 left" / "Sold out"
    var summary: String {
        guard available else { return "Sold out" }
        var parts: [String] = []
        if let rate { parts.append(rate.formatted(.currency(code: "USD").precision(.fractionLength(0)))) }
        if let roomType, !roomType.isEmpty { parts.append(roomType) }
        if let roomsLeft, roomsLeft <= 5 { parts.append("\(roomsLeft) left") }
        return parts.isEmpty ? "Available" : parts.joined(separator: " · ")
    }
}

enum HotelMatch {
    private static func key(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: "and")
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Parky's nights for a Bucket List hotel: exact name (punctuation-insensitive), else one
    /// name containing the other ("Hard Rock Hotel" ↔ "Hard Rock Hotel at Universal Orlando").
    static func nights(for hotelName: String, in all: [HotelNight]) -> [HotelNight] {
        let k = key(hotelName)
        guard !k.isEmpty else { return [] }
        var hits = all.filter { key($0.name) == k }
        if hits.isEmpty {
            let names = Set(all.map(\.name)).filter { let o = key($0); return o.contains(k) || k.contains(o) }
            if names.count == 1 { hits = all.filter { names.contains($0.name) } }
        }
        return hits.sorted { $0.night < $1.night }
    }

    /// "wdw"/"uor" from the Bucket List resort text; nil for SeaWorld
    static func resort(_ text: String) -> String? {
        let t = text.lowercased()
        if t.contains("disney world") || t.contains("walt disney") { return "wdw" }
        if t.contains("universal") && t.contains("orlando") { return "uor" }
        return nil
    }
}
