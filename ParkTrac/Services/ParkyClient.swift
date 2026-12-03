import Foundation
import Observation

// MARK: - Parky data via the alerts server
//
// The alerts server (`server/parkydata.ts`) fetches Parky (api.parkypass.com, key on the server)
// and translates rides to themeparks.wiki ids. Every screen showing this data shows Parky's
// credit link (`ParkyCredit`). Parky covers the Walt Disney World and Universal Orlando parks
// (not Volcano Bay / water parks / Japan) — elsewhere these calls just return nothing.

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
        for id in parkIds {
            for r in await ParkyClient.shared.bestTimes(parkId: id, date: key) {
                var hours: [Int: Int] = [:]
                for (h, w) in r.hours { if let hour = Int(h) { hours[hour] = w } }
                predictions[key, default: [:]][r.rideId] = hours
            }
        }
    }

    func refresh(parkIds: [String]) async {
        for id in parkIds {
            for r in await ParkyClient.shared.reliability(parkId: id) { reliability[r.rideId] = r }
            if let c = await ParkyClient.shared.conditions(parkId: id) { conditions[id] = c }
        }
    }

    /// True when any of these parks wants indoor routing right now (lightning / storms)
    func avoidOutdoorNow(parkIds: [String]) -> Bool {
        parkIds.contains { conditions[$0]?.avoidOutdoorNow == true }
    }
}
