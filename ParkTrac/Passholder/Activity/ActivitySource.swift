import SwiftUI
import SwiftData

/// What each record is worth, added up once: a visit can hold admission for two people and parking.
struct EntryValues {
    private var values: [String: (amount: Decimal, isConfirmed: Bool)] = [:]

    init(book: SavingsBook) {
        for line in book.valueLines() {
            let old = values[line.sourceId]
            values[line.sourceId] = ((old?.amount ?? 0) + line.amount, (old?.isConfirmed ?? true) && line.certainty == .confirmed)
        }
    }

    subscript(_ key: String) -> (amount: Decimal, isConfirmed: Bool) { values[key] ?? (0, false) }
}

extension VisitSaving {
    func activityItem(_ values: EntryValues) -> ActivityItem {
        let key = RecordKeys.shared.key(self), value = values[key], park = parkName
        return ActivityItem(id: key, kind: .visit, date: date, resort: resort, park: park, title: park.isEmpty ? "Park Visit" : park,
                            subtitle: parkingValue > 0 ? "Visit and \(parkingType.isEmpty ? "" : parkingType.lowercased() + " ")parking" : "Visit",
                            note: typedNote, holders: holders, saved: value.amount, isConfirmed: false)
    }
}

extension PurchaseLog {
    func activityItem(_ values: EntryValues) -> ActivityItem {
        let key = RecordKeys.shared.key(self), value = values[key]
        return ActivityItem(id: key, kind: ActivityItem.Kind(spending: category), date: date, resort: resort, park: park,
                            title: isRefund ? "\(title) refund" : title, subtitle: category == title ? "" : category, note: memo,
                            holders: [PassHolders.key(passHolder)], spent: Money.from(amount), saved: value.amount,
                            isConfirmed: value.isConfirmed, hasReceipt: hasReceipt)
    }
}

extension RideLog {
    var activityItem: ActivityItem {
        let wait = actualWaitMinutes.map { "Waited \($0) min" } ?? waitMinutes.map { "Posted \($0) min" } ?? "Ride"
        return ActivityItem(id: RecordKeys.shared.key(self), kind: .ride, date: riddenAt, resort: resort, park: shortPark(parkName, resort: resort),
                            title: rideName, subtitle: wait, note: notes)
    }
}

extension HotelStay {
    /// Only stays with a date: a hotel you ticked off without one has nowhere to go on a timeline
    var activityItem: ActivityItem? {
        guard isVisited, let checkIn else { return nil }
        let nights = nightsStayed ?? 0
        return ActivityItem(id: RecordKeys.shared.key(self), kind: .hotel, date: checkIn, resort: resort, title: hotelName,
                            subtitle: nights > 0 ? "\(nights) night\(nights == 1 ? "" : "s")" : "Hotel stay", note: notes)
    }
}

extension DiningReservation {
    var activityItem: ActivityItem {
        ActivityItem(id: RecordKeys.shared.key(self), kind: .reservation, date: date, resort: resort, title: restaurantName,
                     subtitle: isMobileOrder ? "Mobile order" : "Table for \(partySize)", note: notes)
    }
}

/// Live data calls it "Disney's Animal Kingdom Theme Park"; visits call it "Animal Kingdom".
/// One name, so a day's rides and its visit land under the same park.
private func shortPark(_ name: String, resort: String) -> String {
    ParkGroup(rawValue: resort).flatMap { PassPark.named(name, resort: $0)?.name } ?? name
}

/// Reads every kind of record and hands back one list. Invisible, so typing in the search field
/// doesn't read them all again.
struct ActivitySource: View {
    @Binding var items: [ActivityItem]
    private let store = SavingsStore.shared

    @Query private var visits: [VisitSaving]
    @Query private var purchases: [PurchaseLog]
    @Query private var rides: [RideLog]
    @Query(filter: #Predicate<HotelStay> { $0.isVisited }) private var hotels: [HotelStay]
    @Query private var reservations: [DiningReservation]

    /// `days`: only entries from the last so many days, for Home
    init(items: Binding<[ActivityItem]>, days: Int? = nil) {
        _items = items
        guard let days else { return }
        let from = Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
        _visits = Query(filter: #Predicate<VisitSaving> { $0.date >= from })
        _purchases = Query(filter: #Predicate<PurchaseLog> { $0.date >= from })
        _rides = Query(filter: #Predicate<RideLog> { $0.riddenAt >= from })
        _reservations = Query(filter: #Predicate<DiningReservation> { $0.date >= from })
    }

    private var current: [ActivityItem] {
        let hidden = UndoDeleteCenter.shared.hiddenIds
        func shown<T: PersistentModel>(_ models: [T]) -> [T] {
            hidden.isEmpty ? models : models.filter { !hidden.contains($0.persistentModelID) }
        }
        let values = EntryValues(book: store.book), now = Date()
        return shown(visits).map { $0.activityItem(values) } + shown(purchases).map { $0.activityItem(values) }
            + shown(rides).map(\.activityItem) + shown(hotels).compactMap(\.activityItem)
            // Ones still to come are on Home and in My Trips
            + shown(reservations).filter { $0.date <= now }.map(\.activityItem)
    }

    var body: some View {
        let current = current
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: current, initial: true) { _, new in items = new }
    }
}
