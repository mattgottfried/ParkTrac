import Foundation
import CoreLocation
import SwiftUI

// MARK: - Crowd Level

enum CrowdLevel: String {
    case ghost    = "Ghost Town"
    case low      = "Low"
    case moderate = "Moderate"
    case high     = "High"
    case veryHigh = "Very High"

    static func from(averageWait: Double) -> CrowdLevel {
        switch averageWait {
        case ..<5:  return .ghost
        case ..<20: return .low
        case ..<40: return .moderate
        case ..<60: return .high
        default:    return .veryHigh
        }
    }

    var color: Color {
        switch self {
        case .ghost, .low: return .green
        case .moderate:    return .yellow
        case .high:        return .orange
        case .veryHigh:    return .red
        }
    }

    var systemImage: String {
        switch self {
        case .ghost:    return "person"
        case .low:      return "person"
        case .moderate: return "person.2"
        case .high:     return "person.3"
        case .veryHigh: return "person.3.fill"
        }
    }
}

// MARK: - API times

/// ISO 8601 times from the API, with or without fractional seconds. Remembers what it has parsed:
/// screens ask for the same opening and closing times again on every redraw.
enum APIDate {
    private static let parsed = LookupMemo<Date?>()

    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string else { return nil }
        return parsed.value(for: string) { withFraction.date(from: string) ?? plain.date(from: string) }
    }
}

// MARK: - Destination Children

struct DestinationChildrenResponse: Codable {
    let id: String
    let name: String
    let entityType: String
    /// Lossy: one malformed child is skipped instead of failing the whole list
    @LossyArray var children: [ParkEntity]
}

struct ParkEntity: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let entityType: String
    let location: LocationData?

    var coordinate: CLLocationCoordinate2D? { location?.coordinate }
}

/// Entity GPS. Tolerant: latitude/longitude may be missing, null, or sent as strings
/// (seen outside Orlando) — a bad location must not fail the whole children list.
struct LocationData: Codable, Hashable {
    let latitude: Double?
    let longitude: Double?

    // Declared explicitly: Swift only synthesizes CodingKeys usable by our own code when it
    // also synthesizes init(from:), and we write that ourselves below.
    enum CodingKeys: String, CodingKey {
        case latitude, longitude
    }

    init(latitude: Double?, longitude: Double?) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latitude = Self.number(c, .latitude)
        longitude = Self.number(c, .longitude)
    }

    private static func number(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let d = try? c.decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? c.decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }

    /// Valid only when both are present and not the (0, 0) placeholder
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude, !(latitude == 0 && longitude == 0),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Decodes an array element by element, dropping elements that fail to decode.
@propertyWrapper
struct LossyArray<Element: Codable>: Codable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element]) { self.wrappedValue = wrappedValue }

    /// Decodes (and so consumes) any element — object, null, number — without reading it
    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        while !container.isAtEnd {
            if let item = try? container.decode(Element.self) {
                items.append(item)
            } else {
                _ = try? container.decode(Skip.self)  // advance past the bad element
            }
        }
        wrappedValue = items
    }

    func encode(to encoder: Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }
}

// MARK: - Attraction Children

struct ParkChildrenResponse: Codable {
    let id: String
    let name: String
    let entityType: String
    /// Lossy: one malformed attraction is skipped instead of dropping every ride's GPS
    @LossyArray var children: [AttractionEntity]
}

struct AttractionEntity: Codable, Identifiable {
    let id: String
    let name: String
    let entityType: String
    let location: LocationData?

    var coordinate: CLLocationCoordinate2D? { location?.coordinate }
}

// MARK: - Live Data

struct LiveDataResponse: Codable {
    let liveData: [LiveDataEntry]
}

struct LiveDataEntry: Codable, Identifiable {
    let id: String
    let name: String
    let entityType: String
    let status: String?
    let queue: QueueData?
    let showtimes: [Showtime]?

    var waitMinutes: Int? { queue?.STANDBY?.waitTime }
    var isOperating: Bool { status == "OPERATING" }

    var statusDisplay: String {
        switch status {
        case "OPERATING":     return "Operating"
        case "CLOSED":        return "Closed"
        case "DOWN":          return "Down"
        case "REFURBISHMENT": return "Refurbishment"
        default:              return status ?? "Unknown"
        }
    }
}

struct QueueData: Codable {
    let STANDBY: StandbyQueue?
    /// Lightning Lane Multi Pass (Disney) — next available return window
    let RETURN_TIME: ReturnTimeQueue?
    /// Lightning Lane Single Pass (Disney) — next return window plus price
    let PAID_RETURN_TIME: ReturnTimeQueue?
    /// Single rider line (Universal) — from Parky via the alerts server when it's running
    let SINGLE_RIDER: StandbyQueue?
}

struct StandbyQueue: Codable {
    let waitTime: Int?
}

/// themeparks.wiki return-time queue. `state` is AVAILABLE, TEMP_FULL or FINISHED.
struct ReturnTimeQueue: Codable {
    let state: String?
    let returnStart: String?
    let returnEnd: String?
    let price: ReturnTimePrice?
}

struct ReturnTimePrice: Codable {
    let amount: Double?
    let currency: String?
    let formatted: String?
}

/// Parsed Lightning Lane availability for one queue type.
struct LightningLaneInfo: Equatable {
    enum State: Equatable { case available, temporarilyFull, soldOut, unknown }

    let state: State
    let returnStart: Date?
    let returnEnd: Date?
    /// Single Pass price, e.g. "$15.00" (nil for Multi Pass)
    let price: String?
    /// Numeric Single Pass price in the resort's currency, e.g. 15.0 (nil for Multi Pass or unpriced) —
    /// for auto-logging the purchase, not for display (use `price`, which keeps the API's own formatting).
    let amount: Double?

    var isAvailable: Bool { state == .available && returnStart != nil }

    init?(_ queue: ReturnTimeQueue?) {
        guard let queue else { return nil }
        switch queue.state {
        case "AVAILABLE": state = .available
        case "TEMP_FULL": state = .temporarilyFull
        case "FINISHED":  state = .soldOut
        default:          state = .unknown
        }
        returnStart = APIDate.parse(queue.returnStart)
        returnEnd = APIDate.parse(queue.returnEnd)
        amount = queue.price?.amount.map { $0 / 100 }
        if let formatted = queue.price?.formatted, !formatted.isEmpty {
            price = formatted
        } else if let amount {
            price = amount.formatted(.currency(code: queue.price?.currency ?? "USD"))
        } else {
            price = nil
        }
    }

    /// Short text for cards, e.g. "LL 1:35 PM", "LL full", "LL sold out".
    var shortText: String { shortText(prefix: "LL") }

    /// `prefix` is the resort's abbreviation ("LL" at Disney, "EX" at Universal).
    func shortText(prefix: String) -> String {
        switch state {
        case .available:
            guard let start = returnStart else { return "\(prefix) available" }
            return "\(prefix) \(start.formatted(date: .omitted, time: .shortened))"
        case .temporarilyFull: return "\(prefix) full for now"
        case .soldOut:         return "\(prefix) sold out"
        case .unknown:         return prefix
        }
    }
}

// MARK: - Show / Entertainment

struct Showtime: Codable {
    let startTime: String?   // ISO8601 string from API
    let endTime: String?
    let type: String?

    var startDate: Date? { APIDate.parse(startTime) }
    var endDate: Date? { APIDate.parse(endTime) }
}

struct DisplayShow: Identifiable {
    let id: String
    let name: String
    let parkId: String
    let status: String
    let showtimes: [Showtime]

    var nextShowtime: Date? {
        let now = Date()
        return showtimes.compactMap(\.startDate).filter { $0 > now }.min()
    }

    var isOperating: Bool { status == "OPERATING" }

    var statusDisplay: String {
        switch status {
        case "OPERATING": return "Operating"
        case "CLOSED":    return "Closed"
        case "DOWN":      return "Down"
        default:          return status
        }
    }

    init(live: LiveDataEntry, parkId: String) {
        self.id        = live.id
        self.name      = live.name
        self.parkId    = parkId
        self.status    = live.status ?? "CLOSED"
        self.showtimes = live.showtimes ?? []
    }
}

// MARK: - Park Schedule

struct ScheduleResponse: Codable {
    let schedule: [ParkScheduleDay]
}

struct ParkScheduleDay: Codable, Identifiable {
    let date: String
    let openingTime: String?
    let closingTime: String?
    let type: String?
    /// Event name from the API when it has one, e.g. "Mickey's Not-So-Scary Halloween Party"
    /// or "Early Theme Park Entry". Optional — absent for plain operating hours.
    let description: String?

    // Opening time included so two events on the same day don't collide
    var id: String { date + (type ?? "") + (openingTime ?? "") }

    /// The API's name for this entry, if it's non-empty.
    var eventName: String? {
        guard let name = description?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    var openingDate: Date? { APIDate.parse(openingTime) }
    var closingDate: Date? { APIDate.parse(closingTime) }

    var isExtraHours: Bool { type == "EXTRA_HOURS" }
    var isTicketedEvent: Bool { type == "TICKETED_EVENT" }
}

// MARK: - Display Model (live data + GPS merged)

/// Made-up waits, for checking the map after the parks close. Only in debug builds on a simulator
/// launched with `-sampleWaits YES`. `-sampleHour 14` also makes it 2 PM for the wait time screens.
enum SampleWaits {
    #if DEBUG && targetEnvironment(simulator)
    private static let isOn = UserDefaults.standard.bool(forKey: "sampleWaits")
    static func minutes(for name: String) -> Int? {
        isOn ? 5 + name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 997 } % 18 * 5 : nil
    }
    static let hour: Int? = UserDefaults.standard.object(forKey: "sampleHour") == nil ? nil : UserDefaults.standard.integer(forKey: "sampleHour")
    #else
    static func minutes(for name: String) -> Int? { nil }
    static let hour: Int? = nil
    #endif
}

struct DisplayRide: Identifiable, Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.status == b.status && a.waitMinutes == b.waitMinutes && a.isOperating == b.isOperating && a.name == b.name
            && a.parkId == b.parkId && a.multiPass == b.multiPass && a.singlePass == b.singlePass && a.singleRiderWait == b.singleRiderWait
            && a.coordinate?.latitude == b.coordinate?.latitude && a.coordinate?.longitude == b.coordinate?.longitude
    }

    let id: String
    let name: String
    let status: String?
    let waitMinutes: Int?
    let isOperating: Bool
    let coordinate: CLLocationCoordinate2D?
    let parkId: String
    /// Lightning Lane Multi Pass next return (Disney only; nil if the ride has none)
    let multiPass: LightningLaneInfo?
    /// Lightning Lane Single Pass next return + price
    let singlePass: LightningLaneInfo?
    /// Single rider line's posted wait (nil when it isn't running or isn't reported)
    let singleRiderWait: Int?

    var statusDisplay: String {
        switch status {
        case "OPERATING":     return "Operating"
        case "CLOSED":        return "Closed"
        case "DOWN":          return "Down"
        case "REFURBISHMENT": return "Refurbishment"
        case "UNKNOWN":       return "No signal"
        case Self.unposted:   return "No wait posted"
        default:              return status ?? "Unknown"
        }
    }

    /// VoiceOver phrasing of the wait/status (map pins and ride cards).
    var spokenStatus: String {
        if status == "DOWN" { return "Temporarily down" }
        if status == "UNKNOWN" { return "No wait time — offline" }
        if isUnposted { return "Park open, this ride doesn't post a wait" }
        guard isOperating else { return statusDisplay }
        guard let minutes = waitMinutes else { return "Open, no posted wait" }
        return minutes == 1 ? "1 minute wait" : "\(minutes) minute wait"
    }

    /// Status for a ride whose park is open but never publishes ride waits (Aquatica, Discovery
    /// Cove) — we don't know that it's running, so it isn't `isOperating`, but it isn't Closed.
    static let unposted = "UNPOSTED"
    var isUnposted: Bool { status == Self.unposted }

    init(live: LiveDataEntry, parkId: String, location: CLLocationCoordinate2D?) {
        self.id = live.id
        self.name = live.name
        let sample = SampleWaits.minutes(for: live.name), isSampleDown = sample == 90
        self.status = sample == nil ? live.status : isSampleDown ? "DOWN" : "OPERATING"
        self.waitMinutes = isSampleDown ? nil : sample ?? live.waitMinutes
        self.isOperating = sample == nil ? live.isOperating : !isSampleDown
        self.coordinate = location
        self.parkId = parkId
        self.multiPass = LightningLaneInfo(live.queue?.RETURN_TIME)
        self.singlePass = LightningLaneInfo(live.queue?.PAID_RETURN_TIME)
        self.singleRiderWait = live.queue?.SINGLE_RIDER?.waitTime
    }

    /// A ride known from the daily catalog but absent from live data
    /// (park closed, or the API dropped it overnight) — shown as Closed.
    /// Pass `status: "UNKNOWN"` when there's no live data at all (no signal), rather than
    /// claiming every ride is actually closed for the day.
    init(catalogId: String, name: String, parkId: String, location: CLLocationCoordinate2D?, status: String = "CLOSED") {
        self.id = catalogId
        self.name = name
        let sample = SampleWaits.minutes(for: name)
        self.status = sample == nil ? status : "OPERATING"
        self.waitMinutes = sample
        self.isOperating = sample != nil
        self.coordinate = location
        self.parkId = parkId
        self.multiPass = nil
        self.singlePass = nil
        self.singleRiderWait = nil
    }
}
