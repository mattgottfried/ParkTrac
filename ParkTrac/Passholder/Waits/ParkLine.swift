import Foundation

/// A park's name and hours, in as few words as fit beside each other (pure, unit tested).
enum ParkLine {
    /// "Magic Kingdom Park" → "Magic Kingdom". Only for showing: records keep the full name.
    static func name(_ full: String) -> String {
        for end in [" Theme Park", " Water Park", " Park"] where full.hasSuffix(end) { return String(full.dropLast(end.count)) }
        return full
    }

    /// "Open 9 AM to 10 PM", "Opens in 25 min", "Closes in 30 min", "Closed at 10 PM"
    static func hours(_ schedule: [ParkScheduleDay], now: Date, timeZone: TimeZone) -> String? {
        let regular = schedule.filter { !$0.isTicketedEvent && !$0.isExtraHours }
        guard let opens = regular.compactMap(\.openingDate).min(), let closes = regular.compactMap(\.closingDate).max(), opens < closes else { return nil }
        let toOpen = minutes(from: now, to: opens), toClose = minutes(from: now, to: closes)
        if toOpen > 0, toOpen <= 60 { return "Opens in \(toOpen) min" }
        if toClose <= 0 { return "Closed at \(clock(closes, timeZone))" }
        if toClose <= ClosingSoon.leadMinutes { return "Closes in \(toClose) min" }
        return "Open \(clock(opens, timeZone)) to \(clock(closes, timeZone))"
    }

    private static func minutes(from: Date, to: Date) -> Int { Int((to.timeIntervalSince(from) / 60).rounded(.up)) }

    /// "9 AM", or "10:30 PM" when it isn't on the hour
    static func clock(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return ParkTime.formatter(calendar.component(.minute, from: date) == 0 ? "h a" : "h:mm a", timeZone).string(from: date)
    }
}
