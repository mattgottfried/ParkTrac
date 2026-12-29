import SwiftUI

// MARK: - Crowd Calendar Card (compact, shown in StatsView)

struct CrowdCalendarCard: View {
    let resort: ParkGroup

    @State private var selectedDate: Date? = nil
    @State private var showFullCalendar = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Crowd Calendar", systemImage: "calendar.badge.clock")
                    .font(.headline)
                    .foregroundStyle(.blue)
                Spacer()
                NavigationLink("View All") {
                    CrowdCalendarView(resort: resort)
                }
                .font(.subheadline)
            }

            Text(CrowdHistoryService.shared.days(for: resort)?.forecast?.isEmpty == false
                 ? "Past days measured from real waits; the next 30 days from Parky's crowd forecast"
                 : CrowdHistoryService.shared.days(for: resort) != nil
                 ? "Past days measured from real waits; the next two weeks predicted from recent weeks"
                 : "Predicted crowd levels for \(resort.rawValue)")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Compact 3-week look-ahead grid
            MiniCalendarGrid(resort: resort, selectedDate: $selectedDate, weeks: 5)

            // Legend
            HStack(spacing: 14) {
                ForEach([CrowdLevel.ghost, .low, .moderate, .high, .veryHigh], id: \.rawValue) { level in
                    HStack(spacing: 4) {
                        Circle().fill(level.color).frame(width: 8, height: 8)
                        Text(level.rawValue)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Selected day
            if let date = selectedDate {
                CrowdDayDetail(date: date, resort: resort, showDate: false)
            }

            if EventNightService.parkyResort(resort) != nil {
                NavigationLink {
                    EventNightsView(resort: resort)
                } label: {
                    Label("Party & Event Nights", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
        .cardStyle()
        .task { await CrowdHistoryService.shared.refreshIfNeeded(resort: resort) }
    }
}

// MARK: - Event nights (Parky)

/// Separately ticketed nights (Christmas parties, Halloween Horror Nights…) with on-sale/sold-out
/// status; a bell on a sold-out night asks the alerts server to push when tickets are back.
struct EventNightsView: View {
    let resort: ParkGroup
    @State private var loaded = false

    private var nights: [EventNight] { EventNightService.shared.nights[resort] ?? [] }

    var body: some View {
        List {
            if nights.isEmpty {
                Text(loaded ? "No event nights listed right now." : "Loading…")
                    .foregroundStyle(.secondary)
            }
            ForEach(nights) { night in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(night.name).font(.subheadline.weight(.semibold))
                        Text(dayText(night) + (night.parkName.map { " · \($0)" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(statusText(night))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(night.available ? .green : .red)
                    }
                    Spacer()
                    if !night.available {
                        Button {
                            EventNightService.shared.toggle(night, resort: resort)
                        } label: {
                            Image(systemName: EventNightService.shared.isWatching(night) ? "bell.fill" : "bell")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(EventNightService.shared.isWatching(night) ? "Stop watching" : "Tell me if tickets come back")
                    }
                }
            }
            Section {
                Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption)
            } footer: {
                Text("Tap the bell on a sold-out night and ThrillTrack pushes when tickets go back on sale (needs Instant Alerts on). Buy tickets on the park's website or app.")
            }
        }
        .navigationTitle("Event Nights")
        .task {
            await EventNightService.shared.refresh(resort: resort)
            loaded = true
        }
        .refreshable { await EventNightService.shared.refresh(resort: resort) }
    }

    private func dayText(_ night: EventNight) -> String {
        guard let d = EpicDay.date(night.date) else { return night.date }
        var style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = resort.timeZone
        return d.formatted(style)
    }

    private func statusText(_ night: EventNight) -> String {
        if night.available {
            return night.price.map { "On sale · from $\(Int($0.rounded()))" } ?? "On sale"
        }
        return night.status == "sold_out" ? "Sold out" : night.status.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

// MARK: - Full Crowd Calendar View

struct CrowdCalendarView: View {
    let resort: ParkGroup

    @Environment(AppState.self) private var appState
    @State private var selectedDate: Date? = nil
    @State private var displayedMonth: Date = Calendar.current.startOfMonth(for: .now)

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
    private let weekdaySymbols = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Month navigation
                HStack {
                    Button {
                        displayedMonth = Calendar.current.date(byAdding: .month, value: -1, to: displayedMonth)!
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("Previous month")
                    Spacer()
                    Text(monthTitle)
                        .font(.headline)
                    Spacer()
                    Button {
                        displayedMonth = Calendar.current.date(byAdding: .month, value: 1, to: displayedMonth)!
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .accessibilityLabel("Next month")
                }
                .padding(.horizontal)

                // Weekday header
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(weekdaySymbols, id: \.self) { sym in
                        Text(sym)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }

                    // Leading blank cells
                    ForEach(0..<leadingBlanks, id: \.self) { _ in Color.clear.frame(height: 36) }

                    // Day cells
                    ForEach(daysInMonth, id: \.self) { date in
                        DayCell(date: date, resort: resort, isSelected: selectedDate.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false,
                                disneyTier: appState.disneyPassTier, universalTier: appState.universalPassTier,
                                seaworldTier: appState.seaworldPassTier)
                            .onTapGesture { selectedDate = date }
                    }
                }
                .padding(.horizontal, 8)

                // Selected day detail
                if let date = selectedDate {
                    CrowdDayDetail(date: date, resort: resort, showDate: true)
                        .padding(.horizontal)
                }

                // Legend
                HStack(spacing: 16) {
                    ForEach([CrowdLevel.ghost, .low, .moderate, .high, .veryHigh], id: \.rawValue) { level in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3).fill(level.color).frame(width: 12, height: 12)
                            Text(level.rawValue).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.bottom)
            }
            .padding(.top)
        }
        .navigationTitle("Crowd Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task { await CrowdHistoryService.shared.refreshIfNeeded(resort: resort) }
    }

    // MARK: - Helpers

    private var monthTitle: String {
        let f = DateFormatter()
        f.dateFormat = "MMMM yyyy"
        return f.string(from: displayedMonth)
    }

    private var daysInMonth: [Date] {
        let cal = Calendar.current
        guard let range = cal.range(of: .day, in: .month, for: displayedMonth) else { return [] }
        return range.compactMap { day -> Date? in
            cal.date(bySetting: .day, value: day, of: displayedMonth)
        }
    }

    private var leadingBlanks: Int {
        let cal = Calendar.current
        let firstDay = Calendar.current.startOfMonth(for: displayedMonth)
        return (cal.component(.weekday, from: firstDay) - 1 + 7) % 7
    }

    private func dateLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .none
        return f.string(from: date)
    }
}

// MARK: - Mini Calendar Grid (compact, for card)

struct MiniCalendarGrid: View {
    let resort: ParkGroup
    @Binding var selectedDate: Date?
    var weeks: Int = 5
    @Environment(AppState.self) private var appState

    private var dates: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        // Start from the Sunday of the current week
        let weekdayOffset = (cal.component(.weekday, from: today) - 1 + 7) % 7
        guard let startSunday = cal.date(byAdding: .day, value: -weekdayOffset, to: today) else { return [] }
        return (0..<(weeks * 7)).compactMap { cal.date(byAdding: .day, value: $0, to: startSunday) }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 3) {
            ForEach(dates, id: \.self) { date in
                DayCell(
                    date: date,
                    resort: resort,
                    isSelected: selectedDate.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false,
                    disneyTier: appState.disneyPassTier,
                    universalTier: appState.universalPassTier,
                    seaworldTier: appState.seaworldPassTier
                )
                .onTapGesture { selectedDate = date }
            }
        }
    }
}

// MARK: - Day Cell

struct DayCell: View {
    let date: Date
    let resort: ParkGroup
    let isSelected: Bool
    var disneyTier: DisneyPassTier = .none
    var universalTier: UniversalPassTier = .none
    var seaworldTier: SeaWorldPassTier = .none

    private var source: CrowdHistory.Source {
        CrowdHistory.source(for: date, data: CrowdHistoryService.shared.days(for: resort))
    }
    private var level: CrowdLevel {
        CrowdHistory.level(for: date, resort: resort, data: CrowdHistoryService.shared.days(for: resort))
    }
    private var isMeasured: Bool {
        if case .measured = source { return true }
        return false
    }
    private var isToday: Bool { Calendar.current.isDateInToday(date) }
    private var isPast: Bool { date < Calendar.current.startOfDay(for: .now) }
    private var isBlockedOut: Bool {
        switch resort {
        case .disney:    return BlockOutService.isBlockedOut(date, disney: disneyTier)
        case .universal: return BlockOutService.isBlockedOut(date, universal: universalTier)
        case .seaworld:  return BlockOutService.isBlockedOut(date, seaworld: seaworldTier)
        }
    }
    @ScaledMetric(relativeTo: .caption2) private var dayFontSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption2) private var badgeFontSize: CGFloat = 10
    @ScaledMetric(relativeTo: .caption2) private var cellHeight: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                // Past days we measured stay readable; past guesses fade
                .fill(isPast ? level.color.opacity(isMeasured ? 0.5 : 0.2) : level.color.opacity(0.7))

            if isToday {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.white, lineWidth: 2)
            }

            if isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.primary, lineWidth: 2)
            }

            Text("\(Calendar.current.component(.day, from: date))")
                .font(.system(size: dayFontSize, weight: isToday ? .bold : .regular))
                .foregroundStyle(isPast && !isMeasured ? Color.secondary : Color.white)
        }
        .overlay(alignment: .topTrailing) {
            if isBlockedOut {
                Image(systemName: "nosign")
                    .font(.system(size: badgeFontSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .background(Color.red.opacity(0.8), in: Circle())
            }
        }
        .frame(height: cellHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(isBlockedOut ? "\(level.rawValue) crowds, blocked out" : "\(level.rawValue) crowds")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Selected day

/// Level, where it came from (measured / recent weeks / seasonal) and the advice.
struct CrowdDayDetail: View {
    let date: Date
    let resort: ParkGroup
    var showDate: Bool = true

    var body: some View {
        let data = CrowdHistoryService.shared.days(for: resort)
        let level = CrowdHistory.level(for: date, resort: resort, data: data)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if showDate {
                    Text(date.formatted(date: .complete, time: .omitted))
                        .font(.subheadline.weight(.semibold))
                }
                Spacer(minLength: 0)
                Text(level.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(level.color)
            }
            switch CrowdHistory.source(for: date, data: data) {
            case .measured(let avg):
                Label("Measured: average wait ~\(Int(avg.rounded())) min", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                if let data, let parks = CrowdHistory.parkLine(on: date, data: data) {
                    Text(parks).font(.caption2).foregroundStyle(.secondary)
                }
            case .recent(let avg, let days):
                Label("Predicted from the last \(days) \(date.formatted(.dateTime.weekday(.wide)))s: ~\(Int(avg.rounded())) min",
                      systemImage: "chart.line.uptrend.xyaxis")
                    .font(.caption.weight(.semibold))
            case .forecast(let f):
                Label("Forecast \(Int(f.level.rounded())) of 10" + (f.low.flatMap { lo in f.high.map { " (likely \(lo)–\($0))" } } ?? ""),
                      systemImage: "chart.line.uptrend.xyaxis")
                    .font(.caption.weight(.semibold))
                Text(f.parks.map { "\($0.name) \($0.level)" }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary)
                ForEach(f.notes, id: \.self) { note in
                    Text(note).font(.caption2).foregroundStyle(.secondary)
                }
                Link(ParkyCredit.text, destination: ParkyCredit.url)
                    .font(.caption2)
            case .seasonal:
                Label("Seasonal estimate", systemImage: "calendar")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if date >= Calendar.current.startOfDay(for: .now) {
                Text(CrowdCalendarService.bestTimeAdvice(for: level))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(level.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Calendar extension

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        let comps = dateComponents([.year, .month], from: date)
        return self.date(from: comps) ?? date
    }
}
