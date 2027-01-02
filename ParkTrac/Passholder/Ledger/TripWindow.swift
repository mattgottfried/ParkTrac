import Foundation

/// The days that count as "this trip".
struct TripWindow: Equatable, Hashable {
    let start: Date
    /// Up to, not including
    let end: Date

    /// The planned trip while it's on; otherwise the run of days you've logged lately, where a rest
    /// day or two stays the same trip. nil between trips.
    static func current(planned: (start: Date, end: Date)?, loggedDates: [Date], now: Date,
                        calendar: Calendar = .current) -> TripWindow? {
        let today = calendar.startOfDay(for: now)
        func dayAfter(_ date: Date) -> Date {
            calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        }
        if let planned {
            let start = calendar.startOfDay(for: planned.start), end = dayAfter(planned.end)
            if start <= today, today < end { return TripWindow(start: start, end: end) }
        }
        var first: Date?
        for day in Set(loggedDates.map { calendar.startOfDay(for: $0) }).sorted(by: >) where day <= today {
            let later = first ?? today
            guard let gap = calendar.dateComponents([.day], from: day, to: later).day, gap <= ActivityFeed.tripGapDays else { break }
            first = day
        }
        return first.map { TripWindow(start: $0, end: dayAfter(today)) }
    }

    var scope: SavingsScope { .range(start: start, end: end) }
}
