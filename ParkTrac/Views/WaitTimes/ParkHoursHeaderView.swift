import SwiftUI

// MARK: - Park Hours Header Strip

/// Compact one-line hours display for the currently visible park.
/// Shown above the park chips in ParkMapView.
struct ParkHoursHeaderView: View {
    let park: ParkEntity
    let schedule: [ParkScheduleDay]
    let theme: ParkTheme
    /// Hours are shown in the park's time zone (matters when planning from another time zone)
    var timeZone: TimeZone = .current
    var isLoading = false

    @State private var showSheet = false

    private var timeFmt: DateFormatter { ParkTime.formatter("h:mm a", timeZone) }
    private var isAwayTimeZone: Bool {
        timeZone.secondsFromGMT() != TimeZone.current.secondsFromGMT()
    }

    /// Today's operating hours (non-extra, non-ticketed)
    private var operating: ParkScheduleDay? {
        schedule.first { $0.type == "OPERATING" || $0.type == nil }
    }

    /// Extra hours (early entry / after hours) for today
    private var extraHours: [ParkScheduleDay] {
        schedule.filter { $0.type == "EXTRA_HOURS" || $0.type == "TICKETED_EVENT" }
    }

    private func hoursText(_ day: ParkScheduleDay) -> String {
        let open  = day.openingDate.map  { timeFmt.string(from: $0) } ?? "?"
        let close = day.closingDate.map  { timeFmt.string(from: $0) } ?? "?"
        return "\(open) – \(close)"
    }

    var body: some View {
        Button { showSheet = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accentText)

                if let op = operating {
                    Text(hoursText(op))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .fixedSize()
                    if isAwayTimeZone {
                        Text("park time")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(isLoading ? "Getting today's hours…" : "Hours unavailable")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(extraHours) { extra in
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(hoursText(extra))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(theme.accentColor)
                    Text(extra.eventName ?? (extra.isExtraHours ? "Early/Late Entry" : "Ticketed Event"))
                        .font(.caption2)
                        .foregroundStyle(theme.accentColor.opacity(0.8))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
                Image(systemName: "calendar")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showSheet) {
            ParkHoursSheet(park: park, schedule: schedule, theme: theme, timeZone: timeZone)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - 14-Day Schedule Sheet

struct ParkHoursSheet: View {
    let park: ParkEntity
    let schedule: [ParkScheduleDay]
    let theme: ParkTheme
    var timeZone: TimeZone = .current

    @Environment(\.dismiss) private var dismiss

    private var dateFmt: DateFormatter { ParkTime.formatter("EEE, MMM d", timeZone) }
    private var timeFmt: DateFormatter { ParkTime.formatter("h:mm a", timeZone) }

    /// Group schedule by date string, show only next 14 days
    private var groupedDays: [(date: String, days: [ParkScheduleDay])] {
        let today = Calendar.current.startOfDay(for: .now)
        let cutoff = Calendar.current.date(byAdding: .day, value: 14, to: today)!

        // Parse only days within window
        var byDate: [String: [ParkScheduleDay]] = [:]
        for day in schedule {
            guard let open = day.openingDate, open >= today, open <= cutoff else { continue }
            byDate[day.date, default: []].append(day)
        }
        return byDate.keys.sorted().map { key in (date: key, days: byDate[key]!) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groupedDays, id: \.date) { group in
                    Section(headerDate(group.date)) {
                        ForEach(group.days) { day in
                            HStack {
                                Label(typeLabel(day), systemImage: typeIcon(day))
                                    .font(.subheadline)
                                    .foregroundStyle(typeColor(day, theme: theme))
                                Spacer()
                                Text(hoursText(day))
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    }
                }
                if groupedDays.isEmpty {
                    ContentUnavailableView(
                        "No schedule data",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("Schedule data is not yet available for this park.")
                    )
                }
            }
            .navigationTitle(park.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Reads "YYYY-MM-DD"
    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func headerDate(_ dateStr: String) -> String {
        guard let d = Self.dayParser.date(from: String(dateStr.prefix(10))) else { return dateStr }

        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow" }
        return dateFmt.string(from: d)
    }

    private func hoursText(_ day: ParkScheduleDay) -> String {
        let open  = day.openingDate.map  { timeFmt.string(from: $0) } ?? "–"
        let close = day.closingDate.map  { timeFmt.string(from: $0) } ?? "–"
        return "\(open) – \(close)"
    }

    private func typeLabel(_ day: ParkScheduleDay) -> String {
        switch day.type {
        case "EXTRA_HOURS":    return day.eventName ?? "Early/Late Entry"
        case "TICKETED_EVENT": return day.eventName ?? "Ticketed Event"
        default:               return "Park Hours"
        }
    }

    private func typeIcon(_ day: ParkScheduleDay) -> String {
        switch day.type {
        case "EXTRA_HOURS":    return "star.fill"
        case "TICKETED_EVENT": return "ticket.fill"
        default:               return "clock.fill"
        }
    }

    private func typeColor(_ day: ParkScheduleDay, theme: ParkTheme) -> Color {
        switch day.type {
        case "EXTRA_HOURS", "TICKETED_EVENT": return theme.accentColor
        default: return .primary
        }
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
