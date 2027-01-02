import SwiftUI

/// Each trip day's return-pass prices per park (Lightning Lane Multi Pass / Premier Pass at Disney,
/// Express Pass at Universal), from Parky. Prices change, so it's a planning guide, not a quote.
struct PassPriceCalendarView: View {
    let trip: Trip
    @Environment(AppState.self) private var appState

    /// day key → resort → park label → prices
    @State private var prices: [String: [ParkGroup: [(label: String, prices: [PassPrice])]]] = [:]
    @State private var loading = true

    /// Trip days from today on, at most 21
    private var days: [Date] {
        let cal = Calendar.current
        let start = max(cal.startOfDay(for: trip.startDate), cal.startOfDay(for: .now))
        let end = cal.startOfDay(for: trip.endDate)
        guard start <= end else { return [] }
        return (0..<21).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= end }
    }

    private var resorts: [ParkGroup] { [appState.selectedResort].filter { !ParkyParks.parks(for: $0).isEmpty } }

    var body: some View {
        List {
            if days.isEmpty {
                Text("This trip is over.").foregroundStyle(.secondary)
            }
            ForEach(days, id: \.self) { day in
                Section(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) {
                    ForEach(resorts, id: \.self) { resort in
                        let rows = prices[EpicDay.key(day)]?[resort] ?? []
                        if rows.isEmpty {
                            Text(loading ? "Loading \(resort.rawValue)…" : "\(resort.rawValue): no prices yet")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(rows, id: \.label) { row in
                            LabeledContent(row.label) {
                                Text(row.prices.map(\.shortText).joined(separator: " · "))
                                    .font(.caption)
                            }
                        }
                    }
                }
            }
            Section {
                Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption)
            } footer: {
                Text("Prices as Parky last saw them on Disney's and Universal's sites. They change with demand, so check before you buy.")
            }
        }
        .navigationTitle("Return Pass Prices")
        .task { await load() }
    }

    private func load() async {
        for day in days {
            let key = EpicDay.key(day)
            for resort in resorts {
                var rows: [(label: String, prices: [PassPrice])] = []
                for park in ParkyParks.parks(for: resort) {
                    let p = await ParkyClient.shared.passPrices(park: park.key, date: key)
                    if !p.isEmpty { rows.append((park.label, p)) }
                }
                prices[key, default: [:]][resort] = rows
            }
        }
        loading = false
    }
}
