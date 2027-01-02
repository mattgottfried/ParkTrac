import SwiftUI

/// A checklist challenge: every ride in a park, ridden this trip. Pure progress numbers come
/// from `ParkBingo.progress`; this shows the count and one list at a time.
struct ParkBingoSheet: View {
    /// "Magic Kingdom", or "Every park at Walt Disney World"
    let place: String
    let ridden: [String]
    let remaining: [String]
    /// By `RideType`. Only rides with known metadata are categorized ("Ride-type challenge").
    var byType: [(type: RideType, ridden: Int, total: Int)] = []
    /// By `ThrillLevel`, family → extreme ("Thrill-level challenge").
    var byThrill: [(level: ThrillLevel, ridden: Int, total: Int)] = []

    private enum Tab: Hashable { case remaining, ridden, kind }
    @State private var tab = Tab.remaining

    var body: some View {
        let total = ridden.count + remaining.count
        SheetPage(title: "Ride Bingo", subtitle: "\(place), this trip") {
            HeroPanel {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(ridden.count)").type(42, .bold, .rounded).monospacedDigit()
                    Text("of \(total) rides").type(18)
                }
                .accessibilityElement(children: .combine)
                ThinBar(fraction: total > 0 ? Double(ridden.count) / Double(total) : 0, fill: Theme.gold, track: .white.opacity(0.2))
            }
            CapsulePicker(choices: [(value: Tab.remaining, title: "Still to Ride"), (value: .ridden, title: "Ridden"), (value: .kind, title: "By Kind")],
                          selection: $tab)
            switch tab {
            case .remaining: names(remaining, isOn: false, empty: "You've ridden everything here this trip.")
            case .ridden:    names(ridden, isOn: true, empty: "Nothing yet this trip. Rides you log show up here.")
            case .kind:      kinds
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private func names(_ names: [String], isOn: Bool, empty: String) -> some View {
        if names.isEmpty {
            Text(empty).type(16).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).cardStyle()
        } else {
            LazyVStack(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    if name != names.first { RowDivider(inset: 42) }
                    HStack(spacing: 12) {
                        TickMark(isOn: isOn).accessibilityHidden(true)
                        Text(name).type(17)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 33)
                    .accessibilityElement(children: .combine)
                }
            }
            .cardStyle()
        }
    }

    @ViewBuilder private var kinds: some View {
        if byType.isEmpty && byThrill.isEmpty {
            Text("No ride details for this park yet.").type(16).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).cardStyle()
        }
        if !byType.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle("Ride type")
                ForEach(byType, id: \.type) { entry in
                    if entry.type != byType.first?.type { RowDivider(inset: 48) }
                    count(entry.type.rawValue, entry.type.systemImage, Theme.accentText, entry.ridden, entry.total)
                }
            }
            .cardStyle()
        }
        if !byThrill.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle("Thrill level")
                ForEach(byThrill, id: \.level) { entry in
                    if entry.level != byThrill.first?.level { RowDivider(inset: 48) }
                    count(entry.level.rawValue, entry.level.systemImage, entry.level.color, entry.ridden, entry.total)
                }
            }
            .cardStyle()
        }
    }

    private func count(_ title: String, _ symbol: String, _ tint: Color, _ ridden: Int, _ total: Int) -> some View {
        CardRow(symbol: symbol, tint: tint, title: title) {
            Text("\(ridden) of \(total)").type(17, .bold, .rounded).monospacedDigit()
                .foregroundStyle(ridden == total ? AnyShapeStyle(Theme.gain) : AnyShapeStyle(.secondary))
        }
        .accessibilityElement(children: .combine)
    }
}
