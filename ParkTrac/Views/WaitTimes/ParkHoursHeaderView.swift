import SwiftUI

// MARK: - Park hours, two weeks

/// Today's hours large, then the next 13 days. Early entry that's the same every day is said once.
struct ParkHoursSheet: View {
    let park: ParkEntity
    let schedule: [ParkScheduleDay]
    var timeZone: TimeZone = .current

    /// An early entry, late night or ticketed event
    private struct Extra: Hashable {
        let name: String
        let hours: String
    }

    private struct Day: Identifiable {
        /// "yyyy-MM-dd"
        let id: String
        let name: String
        let hours: String?
        var extras: [Extra]
    }

    var body: some View {
        let todayKey = WaitTimesViewModel.dayString(.now, in: timeZone)
        let all = days(from: todayKey)
        let always = all.count > 1 ? Set(all.dropFirst().reduce(Set(all[0].extras)) { $0.intersection($1.extras) }) : []
        let today = all.first { $0.id == todayKey }
        let later = all.filter { $0.id != todayKey }
        SheetPage(title: "Park Hours", subtitle: "\(ParkLine.name(park.name)), the next two weeks", spacing: 14) {
            if all.isEmpty {
                EmptyStateCard(title: "No hours yet", detail: "This park's hours haven't been posted, or couldn't be loaded.", symbol: "calendar.badge.exclamationmark")
            } else {
                todayCard(today, always: always)
                if !later.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(later) { day in
                            if day.id != later.first?.id { RowDivider() }
                            row(day, always: always)
                        }
                    }
                    .cardStyle()
                }
                if timeZone.secondsFromGMT() != TimeZone.current.secondsFromGMT() { SmallPrint("These are the park's local times.") }
            }
        }
        .presentationDetents([.large])
    }

    private func todayCard(_ today: Day?, always: Set<Extra>) -> some View {
        let extras = today?.extras ?? []
        return VStack(alignment: .leading, spacing: 4) {
            Text("Today").type(15, .semibold).foregroundStyle(.secondary)
            Text(today?.hours ?? "No hours posted").type(30, .bold, .rounded).lineLimit(1).minimumScaleFactor(0.6)
            ForEach(extras, id: \.self) { extra in
                Text("\(extra.name) \(extra.hours)" + (always.contains(extra) ? ", every day" : "")).type(15).foregroundStyle(Theme.accentText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .accessibilityElement(children: .combine)
    }

    private func row(_ day: Day, always: Set<Extra>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(day.name).type(16)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(day.hours ?? "No hours posted").type(16, .bold, .rounded)
                ForEach(day.extras.filter { !always.contains($0) }, id: \.self) { extra in
                    Text("\(extra.name), \(extra.hours)").type(13.5).foregroundStyle(Theme.accentText)
                }
            }
            .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 25)
        .accessibilityElement(children: .combine)
    }

    // MARK: Working it out

    private func days(from todayKey: String) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = Date.now
        let tomorrowKey = calendar.date(byAdding: .day, value: 1, to: now).map { WaitTimesViewModel.dayString($0, in: timeZone) }
        let endKey = calendar.date(byAdding: .day, value: 14, to: now).map { WaitTimesViewModel.dayString($0, in: timeZone) } ?? todayKey
        var byDate: [String: [ParkScheduleDay]] = [:]
        for entry in schedule where entry.openingDate != nil {
            let key = String(entry.date.prefix(10))
            if key >= todayKey, key < endKey { byDate[key, default: []].append(entry) }
        }
        return byDate.keys.sorted().map { key in
            let entries = (byDate[key] ?? []).sorted { ($0.openingDate ?? .distantPast) < ($1.openingDate ?? .distantPast) }
            let regular = entries.filter { !$0.isExtraHours && !$0.isTicketedEvent }
            let opens = regular.first?.openingDate
            var hours: [String] = []
            for entry in regular {
                let text = range(entry, calendar)
                if !hours.contains(text) { hours.append(text) }
            }
            let extras = entries.filter { $0.isExtraHours || $0.isTicketedEvent }.map { entry in
                Extra(name: name(entry, regularOpen: opens), hours: range(entry, calendar))
            }
            return Day(id: key, name: key == todayKey ? "Today" : key == tomorrowKey ? "Tomorrow" : dayName(key, calendar),
                       hours: hours.isEmpty ? nil : hours.joined(separator: ", "), extras: extras)
        }
    }

    private func name(_ entry: ParkScheduleDay, regularOpen: Date?) -> String {
        if let name = entry.eventName { return name }
        if entry.isTicketedEvent { return "Ticketed Event" }
        guard let regularOpen, let open = entry.openingDate else { return "Extra hours" }
        return open < regularOpen ? "Early Entry" : "Extended Evening"
    }

    /// "9 AM to 11 PM", "8:30 to 9 AM"
    private func range(_ entry: ParkScheduleDay, _ calendar: Calendar) -> String {
        guard let open = entry.openingDate else { return "" }
        var from = ParkLine.clock(open, timeZone)
        guard let close = entry.closingDate else { return "from \(from)" }
        let isSameHalf = (calendar.component(.hour, from: open) < 12) == (calendar.component(.hour, from: close) < 12)
        if isSameHalf, close.timeIntervalSince(open) < 12 * 3600, let space = from.lastIndex(where: \.isWhitespace) { from = String(from[..<space]) }
        return "\(from) to \(ParkLine.clock(close, timeZone))"
    }

    /// "Mon, Jan 4"
    private func dayName(_ key: String, _ calendar: Calendar) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let noon = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return key }
        return ParkTime.formatter("EEE, MMM d", timeZone).string(from: noon)
    }
}

// MARK: - Park time

enum ParkTime {
    private static let formatters = LookupMemo<DateFormatter>()

    /// Formatter pinned to a park's time zone. Shared (making one is slow) — don't change it.
    static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        formatters.value(for: "\(format)|\(timeZone.identifier)") {
            let f = DateFormatter()
            f.locale = .autoupdatingCurrent   // follows a 12/24-hour switch in iOS Settings
            f.dateFormat = format
            f.timeZone = timeZone
            return f
        }
    }
}
