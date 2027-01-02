import SwiftUI

/// Each trip day's return-pass prices per park (Lightning Lane Multi Pass / Premier Pass at Disney,
/// Express Pass at Universal), from Parky. Prices change, so it's a planning guide, not a quote.
struct PassPriceCalendarView: View {
    let trip: Trip
    @Environment(AppState.self) private var appState

    /// day key → each park's prices, for the resort that's selected
    @State private var prices: [String: [ParkPassPrices]] = [:]
    @State private var loading = true

    /// Trip days from today on, at most 21
    private var days: [Date] {
        let cal = Calendar.current
        let start = max(cal.startOfDay(for: trip.startDate), cal.startOfDay(for: .now))
        let end = cal.startOfDay(for: trip.endDate)
        guard start <= end else { return [] }
        return (0..<21).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= end }
    }

    private static func name(_ park: (key: String, label: String)) -> String {
        switch park.key {
        case "magic-kingdom":             return "Magic Kingdom"
        case "epcot":                     return "EPCOT"
        case "hollywood-studios":         return "Hollywood Studios"
        case "animal-kingdom":            return "Animal Kingdom"
        case "universal-studios-florida": return "Universal Studios Florida"
        case "islands-of-adventure":      return "Islands of Adventure"
        case "epic-universe":             return "Epic Universe"
        default:                          return park.label
        }
    }

    var body: some View {
        let resort = appState.selectedResort, days = days
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if days.isEmpty {
                    EmptyStateCard(title: "This trip is over", detail: "Prices show for the days still to come.", symbol: "calendar")
                } else if ParkyParks.parks(for: resort).isEmpty {
                    EmptyStateCard(title: "No Prices", detail: "Nobody posts \(resort.returnPassNames.section) prices for \(resort.rawValue) yet.", symbol: "bolt")
                } else {
                    ForEach(days, id: \.self) { card($0) }
                    ParkyCreditLink()
                    SmallPrint("Prices as Parky last saw them on \(resort == .disney ? "Disney's" : "Universal's") site. They change with demand, so check before you buy.")
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, Theme.Space.section)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .pageTitle("\(resort.returnPassNames.section) Prices")
        .task(id: resort) { await load(resort) }
    }

    private func card(_ day: Date) -> some View {
        let rows = prices[EpicDay.key(day)]
        return VStack(alignment: .leading, spacing: 10) {
            CardTitle(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            if let rows, !rows.isEmpty {
                PassPriceTable(parks: rows)
            } else if rows == nil && loading {
                HStack(spacing: 10) {
                    ThinkingOrb(size: 18)
                    Text("Getting prices").type(15).foregroundStyle(.secondary)
                }
            } else {
                Text("No prices yet").type(15).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func load(_ resort: ParkGroup) async {
        prices = [:]
        loading = true
        for day in days {
            let key = EpicDay.key(day)
            var rows: [ParkPassPrices] = []
            for park in ParkyParks.parks(for: resort) {
                let found = await ParkyClient.shared.passPrices(park: park.key, date: key)
                guard !Task.isCancelled else { return }
                if !found.isEmpty { rows.append(ParkPassPrices(park: Self.name(park), prices: found)) }
            }
            prices[key] = rows
        }
        loading = false
    }
}
