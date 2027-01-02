import SwiftUI

// MARK: - Event nights (Parky)

/// Separately ticketed nights (Christmas parties, Halloween Horror Nights…): sold-out ones with a
/// Watch button that asks the alerts server to push when tickets are back, then the ones on sale.
struct EventNightsView: View {
    let resort: ParkGroup
    @State private var loaded = false

    var body: some View {
        let nights = EventNightService.shared.nights[resort] ?? []
        let soldOut = nights.filter { !$0.available }
        let onSale = nights.filter(\.available)
        LookBackPage(title: "Event Nights") {
            if nights.isEmpty {
                if loaded {
                    LookBackEmpty(symbol: "moon.stars.fill", title: "No event nights", detail: "Nothing is listed right now. Check again closer to the holidays.")
                } else {
                    ThinkingOrb(size: 28).frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            if !soldOut.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        CardTitle("Sold out")
                        SmallPrint("Tap Watch and we'll tell you if tickets come back.")
                    }
                    ForEach(soldOut) { night in
                        EventNightRow(title: EpicDay.spoken(night.date), detail: detail(night)) { watchButton(night) }
                        if night.id != soldOut.last?.id { RowDivider() }
                    }
                }
                .cardStyle()
            }
            if !onSale.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle("On sale")
                    ForEach(onSale) { night in
                        EventNightRow(title: EpicDay.spoken(night.date), detail: detail(night)) {
                            Text(night.price.map { "From $\(Int($0.rounded()))" } ?? "On sale")
                                .type(16, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.gain)
                        }
                        if night.id != onSale.last?.id { RowDivider() }
                    }
                }
                .cardStyle()
            }
            VStack(alignment: .leading, spacing: 8) {
                SmallPrint("Buy tickets on \(resort == .disney ? "Disney" : resort.shortName)'s website or app. Watching needs Instant Alerts turned on.")
                LookBackCredit()
            }
            .padding(.horizontal, 6)
        }
        .task {
            await EventNightService.shared.refresh(resort: resort)
            loaded = true
        }
        .refreshable { await EventNightService.shared.refresh(resort: resort) }
    }

    private func detail(_ night: EventNight) -> String {
        var parts = [night.name]
        if let park = night.parkName { parts.append(park == "Epcot" ? "EPCOT" : park) }
        if !night.available, night.status != "sold_out" {
            parts.append(night.status.replacingOccurrences(of: "_", with: " "))
        }
        return parts.joined(separator: ", ")
    }

    private func watchButton(_ night: EventNight) -> some View {
        let isOn = EventNightService.shared.isWatching(night)
        return Button { EventNightService.shared.toggle(night, resort: resort) } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "bell.fill" : "bell")
                Text(isOn ? "Watching" : "Watch")
            }
            .foregroundStyle(isOn ? WaitsPalette.onGold : Theme.accentText)
        }
        .buttonStyle(SmallButtonStyle(isGold: isOn))
        .accessibilityLabel(isOn ? "Stop watching" : "Tell me if tickets come back")
    }
}

private struct EventNightRow<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        CardRow(title: title, detail: detail) { trailing.fixedSize() }
    }
}

// MARK: - Crowd calendar

private extension CrowdLevel {
    /// The day's color, always with the word on it
    var fill: Color {
        switch self {
        case .ghost:    return Color(light: Color(rgb: 0xDCE8F3), dark: Color(rgb: 0x1B3552))
        case .low:      return Color(light: Color(rgb: 0xD8EDE1), dark: Color(rgb: 0x143D2C))
        case .moderate: return Color(light: Color(rgb: 0xF7EBC6), dark: Color(rgb: 0x473A12))
        case .high:     return Color(light: Color(rgb: 0xF8D5B4), dark: Color(rgb: 0x573312))
        case .veryHigh: return Color(light: Color(rgb: 0xF0BDB6), dark: Color(rgb: 0x5A201B))
        }
    }

    var ink: Color {
        switch self {
        case .ghost:    return Color(light: Color(rgb: 0x1F4A78), dark: Color(rgb: 0xBBD7F2))
        case .low:      return Color(light: Color(rgb: 0x0C563A), dark: Color(rgb: 0xA3E4C4))
        case .moderate: return Color(light: Color(rgb: 0x5F4200), dark: Color(rgb: 0xF4DD98))
        case .high:     return Color(light: Color(rgb: 0x713200), dark: Color(rgb: 0xFFCB9F))
        case .veryHigh: return Color(light: Color(rgb: 0x74130C), dark: Color(rgb: 0xFFBDB6))
        }
    }

    /// Short enough for a day on the calendar
    var dayWord: String { self == .ghost ? "Ghost" : rawValue }
}

struct CrowdCalendarView: View {
    let resort: ParkGroup

    @Environment(AppState.self) private var appState
    @State private var selectedDate = Calendar.current.startOfDay(for: .now)
    @State private var displayedMonth = Calendar.current.startOfMonth(for: .now)

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 7)

    var body: some View {
        let data = CrowdHistoryService.shared.days(for: resort)
        let days = daysInMonth
        let blocked = Set(days.filter(isBlockedOut))
        LookBackPage(title: "Crowd Calendar", spacing: 12) {
            monthCard(days, blocked: blocked, data: data)
            CrowdDayCard(date: selectedDate, resort: resort, data: data, isBlockedOut: isBlockedOut(selectedDate))
            if EventNightService.parkyResort(resort) != nil {
                NavigationLink { EventNightsView(resort: resort) } label: {
                    CardRow(symbol: "moon.stars.fill", title: "Party and Event Nights", detail: "Tickets on sale and sold out")
                }
                .buttonStyle(.plain)
                .cardStyle(padding: 12)
            }
        }
        .task { await CrowdHistoryService.shared.refreshIfNeeded(resort: resort) }
    }

    private func monthCard(_ days: [Date], blocked: Set<Date>, data: CrowdDays?) -> some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let blanks = days.first.map { calendar.component(.weekday, from: $0) - 1 } ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                arrow("chevron.left", label: "Previous month", by: -1)
                Spacer()
                Text(displayedMonth.formatted(.dateTime.month(.wide).year())).type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer()
                arrow("chevron.right", label: "Next month", by: 1)
            }
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(Self.weekdays, id: \.self) { day in
                    Text(day).type(12, .semibold).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 43) }
                ForEach(days, id: \.self) { date in
                    Button { selectedDate = date } label: {
                        CrowdDayCell(number: calendar.component(.day, from: date),
                                     level: CrowdHistory.level(for: date, resort: resort, data: data),
                                     isPastGuess: date < today && !isMeasured(date, data: data),
                                     isToday: date == today,
                                     isSelected: date == selectedDate,
                                     isBlockedOut: blocked.contains(date))
                            .equatable()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LookBackWords.long(date))
                    .accessibilityValue(spokenLevel(date, data: data, isBlockedOut: blocked.contains(date)))
                    .accessibilityAddTraits(date == selectedDate ? .isSelected : [])
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            if let passName {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "nosign").type(12, .bold).foregroundStyle(Theme.loss).accessibilityHidden(true)
                    SmallPrint(blocked.isEmpty ? "marks blockout days. Your \(passName) has none this month."
                                               : "marks days your \(passName) is blocked out.")
                }
                .padding(.leading, 4)
                .padding(.bottom, 2)
            }
        }
        .cardStyle(padding: 9)
    }

    private func arrow(_ symbol: String, label: String, by months: Int) -> some View {
        Button {
            displayedMonth = Calendar.current.date(byAdding: .month, value: months, to: displayedMonth) ?? displayedMonth
        } label: {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accentText)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Helpers

    private var daysInMonth: [Date] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: displayedMonth) else { return [] }
        return range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: displayedMonth) }
    }

    private func isMeasured(_ date: Date, data: CrowdDays?) -> Bool {
        if case .measured = CrowdHistory.source(for: date, data: data) { return true }
        return false
    }

    private func spokenLevel(_ date: Date, data: CrowdDays?, isBlockedOut: Bool) -> String {
        let level = CrowdHistory.level(for: date, resort: resort, data: data).rawValue
        return isBlockedOut ? "\(level) crowds, blocked out" : "\(level) crowds"
    }

    private func isBlockedOut(_ date: Date) -> Bool {
        switch resort {
        case .disney:    return BlockOutService.isBlockedOut(date, disney: appState.disneyPassTier)
        case .universal: return BlockOutService.isBlockedOut(date, universal: appState.universalPassTier)
        case .seaworld:  return BlockOutService.isBlockedOut(date, seaworld: appState.seaworldPassTier)
        }
    }

    /// nil without a pass at this resort
    private var passName: String? {
        switch resort {
        case .disney:    return appState.disneyPassTier == .none ? nil : appState.disneyPassTier.rawValue
        case .universal: return appState.universalPassTier == .none ? nil : appState.universalPassTier.displayName
        case .seaworld:  return appState.seaworldPassTier == .none ? nil : appState.seaworldPassTier.rawValue
        }
    }
}

/// One day: its number over its crowd level in a word, on the level's color
private struct CrowdDayCell: View, Equatable {
    let number: Int
    let level: CrowdLevel
    /// A past day with no recorded waits
    let isPastGuess: Bool
    let isToday: Bool
    let isSelected: Bool
    let isBlockedOut: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(spacing: 0) {
            Text("\(number)").type(16, .bold, .rounded).monospacedDigit()
                .foregroundStyle(isToday ? Color(light: .white, dark: Theme.accentInk) : level.ink)
                .padding(.horizontal, 7)
                .background(isToday ? Color(light: Theme.navy, dark: Theme.gold) : .clear, in: Capsule())
            Text(level.dayWord).type(9.5, .semibold).foregroundStyle(level.ink).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 1)
        .frame(maxWidth: .infinity, minHeight: 43)
        .background(level.fill.opacity(isPastGuess ? 0.5 : 1), in: shape)
        .overlay(alignment: .topTrailing) {
            if isBlockedOut {
                Image(systemName: "nosign").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.loss)
                    .padding(1).background(Theme.card, in: Circle()).offset(x: 2, y: -2)
            }
        }
        .overlay { if isSelected { shape.strokeBorder(Color.primary, lineWidth: 2).padding(-1.5) } }
        .contentShape(shape)
    }
}

// MARK: - The chosen day

/// Level, advice, and where the level came from (measured, recent weeks, forecast or seasonal).
private struct CrowdDayCard: View {
    let date: Date
    let resort: ParkGroup
    let data: CrowdDays?
    let isBlockedOut: Bool

    var body: some View {
        let level = CrowdHistory.level(for: date, resort: resort, data: data)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(LookBackWords.long(date)).type(19, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(level.rawValue).type(14, .bold).foregroundStyle(level.ink).fixedSize()
                    .padding(.horizontal, 12).frame(minHeight: 30).background(level.fill, in: Capsule())
            }
            if isBlockedOut {
                LookBackFact(symbol: "nosign", text: "Your pass is blocked out this day.", tint: Theme.loss)
            }
            if date >= Calendar.current.startOfDay(for: .now) { Text(advice(level)).type(15, .semibold) }
            source
        }
        .cardStyle(padding: 14)
    }

    @ViewBuilder private var source: some View {
        switch CrowdHistory.source(for: date, data: data) {
        case .measured(let average):
            quiet("Measured that day, average wait \(Int(average.rounded())) min")
            if let data {
                let key = CrowdHistory.dayKey(date)
                CrowdParkGrid(parks: data.parks.compactMap { park in
                    park.days[key].map { (name: park.name, value: "\(Int($0.rounded())) min") }
                })
            }
        case .recent(let average, let days):
            quiet("Going by the last \(days) \(date.formatted(.dateTime.weekday(.wide)))s, average wait about \(Int(average.rounded())) min")
        case .forecast(let forecast):
            quiet(forecastText(forecast))
            CrowdParkGrid(parks: forecast.parks.map { (name: $0.name, value: "\($0.level)") })
            ForEach(forecast.notes, id: \.self) { quiet($0) }
            LookBackCredit()
        case .seasonal:
            quiet("An estimate from the time of year")
        }
    }

    private func forecastText(_ forecast: CrowdDays.ForecastDay) -> String {
        let level = "Forecast \(Int(forecast.level.rounded())) of 10"
        guard let low = forecast.low, let high = forecast.high else { return level }
        return "\(level), likely \(low) to \(high)"
    }

    private func quiet(_ text: String) -> some View {
        Text(text).type(14).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func advice(_ level: CrowdLevel) -> String {
        switch level {
        case .ghost, .low: return "A great day to visit. Any time works."
        case .moderate:    return "Be there when the park opens."
        case .high:        return "Be there 30 minutes before the park opens."
        case .veryHigh:    return "Very busy. Be there before the park opens and ride the big ones first."
        }
    }
}

/// Each park and its figure, two to a line
private struct CrowdParkGrid: View {
    let parks: [(name: String, value: String)]
    private static let columns = [GridItem(.flexible(), spacing: 24), GridItem(.flexible())]

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 5) {
            ForEach(parks, id: \.name) { park in
                HStack {
                    Text(park.name).type(14.5).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text(park.value).type(15, .bold, .rounded).monospacedDigit().fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Calendar extension

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        let comps = dateComponents([.year, .month], from: date)
        return self.date(from: comps) ?? date
    }
}
