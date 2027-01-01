import Foundation

/// One thing that happened: a visit, a purchase, a ride, a hotel stay, a reservation. Built from
/// the saved records, so the timeline never stores anything of its own.
struct ActivityItem: Equatable, Identifiable, Hashable {
    enum Kind: String, CaseIterable, Identifiable, Hashable {
        case visit = "Visits"
        case dining = "Dining"
        case merchandise = "Merchandise"
        case parking = "Parking"
        case ride = "Rides"
        case hotel = "Hotels"
        case reservation = "Reservations"
        case experience = "Experiences"
        case other = "Other"
        var id: String { rawValue }

        init(spending category: String) {
            switch SavingsCategory(spending: category) {
            case .dining:                        self = .dining
            case .merchandise:                   self = .merchandise
            case .parking:                       self = .parking
            case .hotels:                        self = .hotel
            case .entertainment, .specialEvents: self = .experience
            case .admission, .other:             self = .other
            }
        }
    }

    let id: String
    let kind: Kind
    let date: Date
    let resort: String
    var park: String = ""
    var title: String
    var subtitle: String = ""
    var note: String = ""
    var holders: [String] = []
    /// Paid (negative for a refund)
    var spent: Decimal = 0
    /// Pass value, confirmed plus estimated
    var saved: Decimal = 0
    /// Every part of `saved` is a confirmed discount
    var isConfirmed = false
    var hasReceipt = false
}

/// What the timeline is narrowed to. An empty set means everything.
struct ActivityFilter: Equatable {
    var kinds: Set<ActivityItem.Kind> = []
    var resorts: Set<String> = []
    var parks: Set<String> = []
    var holders: Set<String> = []
    var from: Date?
    /// Up to, not including
    var to: Date?
    var search = ""

    var isActive: Bool { activeCount > 0 }
    var activeCount: Int {
        [!kinds.isEmpty, !resorts.isEmpty, !parks.isEmpty, !holders.isEmpty, from != nil || to != nil].filter { $0 }.count
    }

    func matches(_ item: ActivityItem) -> Bool {
        if !kinds.isEmpty, !kinds.contains(item.kind) { return false }
        if !resorts.isEmpty, !resorts.contains(item.resort) { return false }
        if !parks.isEmpty, !parks.contains(item.park) { return false }
        // Entries with no person (rides, reservations) belong to everyone
        if !holders.isEmpty, !item.holders.isEmpty, holders.isDisjoint(with: item.holders) { return false }
        if let from, item.date < from { return false }
        if let to, item.date >= to { return false }
        let words = search.split(separator: " ")
        guard !words.isEmpty else { return true }
        let text = [item.title, item.subtitle, item.note, item.park, item.kind.rawValue].joined(separator: " ")
        return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

enum ActivityGrouping: String, CaseIterable, Identifiable {
    case day = "Day"
    case trip = "Trip"
    case park = "Park"
    var id: String { rawValue }
}

/// A heading and its entries, with totals worked out once.
struct ActivityGroup: Equatable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let items: [ActivityItem]
    let spent: Decimal
    let saved: Decimal

    init(id: String, title: String, items: [ActivityItem]) {
        self.id = id
        self.title = title
        self.items = items
        start = items.map(\.date).min() ?? .distantPast
        end = items.map(\.date).max() ?? .distantPast
        spent = items.sum(\.spent)
        saved = items.sum(\.saved)
    }
}

enum ActivityFeed {
    /// Days apart before the next entry starts a new trip (as `VisitTripGrouper`: a rest day or
    /// two stays the same trip).
    static let tripGapDays = 3

    static func groups(_ items: [ActivityItem], by grouping: ActivityGrouping,
                       calendar: Calendar = .current) -> [ActivityGroup] {
        let sorted = items.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        switch grouping {
        case .day:
            return Dictionary(grouping: sorted) { calendar.startOfDay(for: $0.date) }
                .sorted { $0.key > $1.key }
                .map { ActivityGroup(id: "day-\(Int($0.key.timeIntervalSince1970))", title: "", items: $0.value) }
        case .park:
            return Dictionary(grouping: sorted) { $0.park.isEmpty ? "" : $0.park }
                .map { ActivityGroup(id: "park-\($0.key)", title: $0.key, items: $0.value) }
                .sorted { ($0.end, $0.id) > ($1.end, $1.id) }
        case .trip:
            var trips: [[ActivityItem]] = []
            for item in sorted {
                if let last = trips.last?.last,
                   let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.date),
                                                     to: calendar.startOfDay(for: last.date)).day,
                   gap <= tripGapDays {
                    trips[trips.count - 1].append(item)
                } else {
                    trips.append([item])
                }
            }
            return trips.map { ActivityGroup(id: "trip-\($0.last?.id ?? "")", title: "", items: $0) }
        }
    }
}
