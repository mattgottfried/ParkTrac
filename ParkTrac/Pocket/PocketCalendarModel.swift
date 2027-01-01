import Foundation

/// Month grid, month totals and the year heatmap for the activity calendar (pure, unit tested).
/// Dates are Orlando days; only the first weekday follows the phone's region.
enum PocketCalendarModel {
    /// The month's days, with nil for the blanks before the 1st so columns line up
    static func grid(month: Date, firstWeekday: Int = Calendar.current.firstWeekday) -> [Date?] {
        let calendar = PocketMath.calendar
        let first = PocketMath.month(month)
        guard let days = calendar.range(of: .day, in: .month, for: first) else { return [] }
        let blanks = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        return Array(repeating: nil, count: blanks)
            + days.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: first) }
    }

    /// Column heads in grid order: "S", "M", … with the full name for VoiceOver
    static func weekdays(firstWeekday: Int = Calendar.current.firstWeekday) -> [(short: String, full: String)] {
        let calendar = Calendar.current
        let short = calendar.veryShortStandaloneWeekdaySymbols, full = calendar.standaloneWeekdaySymbols
        return (0..<7).map { i in
            let index = (firstWeekday - 1 + i) % 7
            return (short[index], full[index])
        }
    }

    static func shift(_ month: Date, by months: Int) -> Date {
        PocketMath.calendar.date(byAdding: .month, value: months, to: PocketMath.month(month)) ?? month
    }

    static func totals(month: Date, days: [Date: PocketDay]) -> PocketTotals {
        let first = PocketMath.month(month), next = shift(first, by: 1)
        return days.values.filter { $0.id >= first && $0.id < next }.map(\.totals).reduce(PocketTotals(), +)
    }

    /// 0 = nothing … 4 = a full day. Counts entries, not dollars, so a day of rides shows too.
    static func heat(_ entries: Int) -> Int {
        switch entries {
        case ..<1:  return 0
        case 1:     return 1
        case 2...3: return 2
        case 4...7: return 3
        default:    return 4
        }
    }

    struct HeatMonth: Identifiable, Equatable {
        /// The first of the month
        let id: Date
        let cells: [Date?]
        let activeDays: Int
        let entries: Int
    }

    /// Twelve small months for the year heatmap
    static func heatYear(_ year: Int, days: [Date: PocketDay],
                         firstWeekday: Int = Calendar.current.firstWeekday) -> [HeatMonth] {
        (1...12).compactMap { month in
            guard let first = PocketMath.calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return nil }
            let cells = grid(month: first, firstWeekday: firstWeekday)
            let active = cells.compactMap { $0.flatMap { days[$0]?.totals.entries } }
            return HeatMonth(id: first, cells: cells, activeDays: active.count, entries: active.reduce(0, +))
        }
    }

    /// Years worth offering: every year with something logged, and always this one
    static func years(days: [Date: PocketDay], now: Date = .now) -> [Int] {
        Set(days.keys.map(PocketMath.year)).union([PocketMath.year(now)]).sorted(by: >)
    }
}
