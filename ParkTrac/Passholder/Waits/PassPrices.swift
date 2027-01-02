import SwiftUI

/// One park's return-pass prices for a day
struct ParkPassPrices: Identifiable {
    let park: String
    let prices: [PassPrice]
    var id: String { park }
}

/// Parks down the side, passes across the top. With more than two passes, or very large text, each
/// park lists its own instead.
struct PassPriceTable: View {
    private struct Column: Identifiable {
        let id: String
        let name: String
        var width: CGFloat { name.count > 10 ? 104 : 82 }
    }

    let parks: [ParkPassPrices]
    private let columns: [Column]
    @Environment(\.dynamicTypeSize) private var typeSize

    init(parks: [ParkPassPrices]) {
        self.parks = parks
        var columns: [Column] = []
        for price in parks.flatMap(\.prices) where !columns.contains(where: { $0.id == price.product }) {
            columns.append(Column(id: price.product, name: Self.shortName(price)))
        }
        self.columns = columns
    }

    /// "Lightning Lane Multi Pass" is "Multi Pass"
    private static func shortName(_ price: PassPrice) -> String {
        price.name.replacingOccurrences(of: "Lightning Lane ", with: "").replacingOccurrences(of: "Universal ", with: "")
    }

    private static func amount(_ price: PassPrice) -> String {
        let places = price.price.rounded() == price.price ? 0 : 2
        return price.price.formatted(.currency(code: "USD").precision(.fractionLength(places)))
    }

    var body: some View {
        if columns.count > 2 || typeSize > .xxLarge { list } else { table }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom) {
                Spacer(minLength: 0)
                ForEach(columns) { column in
                    Text(column.name).multilineTextAlignment(.trailing).frame(width: column.width, alignment: .trailing)
                }
            }
            .type(13.5, .semibold)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            ForEach(parks) { park in
                RowDivider()
                HStack {
                    Text(park.park).type(16, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(columns) { column in
                        cell(park.prices.first { $0.product == column.id }).frame(width: column.width, alignment: .trailing)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(park.park)
                .accessibilityValue(park.prices.map { spoken($0) }.joined(separator: ", "))
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parks) { park in
                if park.id != parks.first?.id { RowDivider() }
                Text(park.park).type(16, .semibold).accessibilityAddTraits(.isHeader)
                ForEach(park.prices) { price in
                    HStack(alignment: .firstTextBaseline) {
                        Text(Self.shortName(price)).type(15).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        cell(price)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(price))
                }
            }
        }
    }

    @ViewBuilder private func cell(_ price: PassPrice?) -> some View {
        if let price {
            VStack(alignment: .trailing, spacing: 1) {
                Text(Self.amount(price)).type(18, .bold, .rounded).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(price.available ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                if !price.available { Text("Sold out").type(13, .semibold).foregroundStyle(Theme.loss) }
            }
        } else {
            Text("Not posted").type(13).foregroundStyle(.secondary)
        }
    }

    private func spoken(_ price: PassPrice) -> String {
        "\(Self.shortName(price)) \(Self.amount(price))" + (price.available ? "" : ", sold out")
    }
}

/// The link Parky's terms ask for wherever its data shows
struct ParkyCreditLink: View {
    var body: some View {
        Link(destination: ParkyCredit.url) {
            Text(ParkyCredit.text).type(13.5, .semibold).foregroundStyle(Theme.accentText)
                .frame(minHeight: 32, alignment: .leading).contentShape(Rectangle())
        }
    }
}

/// Today's Lightning Lane or Express prices for each park. Opens from the map's menu and Tip Board.
struct PassPricesSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    /// nil while they load
    @State private var parks: [ParkPassPrices]?

    var body: some View {
        let today = Date.now.formatted(.dateTime.month(.wide).day())
        SheetPage(title: "\(appState.selectedResort.returnPassNames.section) Prices", subtitle: "Today, \(today)") {
            if let parks, !parks.isEmpty {
                PassPriceTable(parks: parks).cardStyle()
                ParkyCreditLink()
            } else if parks != nil {
                EmptyStateCard(title: "No Prices Yet", detail: "Today's prices aren't posted, or couldn't be loaded.", symbol: "bolt")
            } else {
                ThinkingOrb(size: 24).frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .presentationDetents([.height(500), .large])
        .task {
            var found: [ParkPassPrices] = []
            for park in viewModel.currentParks {
                guard let key = ParkyParks.key(forParkName: park.name) else { continue }
                let prices = await ParkyClient.shared.passPrices(park: key, date: EpicDay.key(.now))
                if !prices.isEmpty { found.append(ParkPassPrices(park: ParkLine.name(park.name), prices: prices)) }
            }
            if !Task.isCancelled { parks = found }
        }
    }
}
