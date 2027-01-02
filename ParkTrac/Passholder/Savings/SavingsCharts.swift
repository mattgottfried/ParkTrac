import SwiftUI
import Charts

/// A chart in a card: a title that says what it shows, the chart, and a plain list for anyone who
/// would rather read the numbers.
private struct ChartCard<Content: View, Rows: View>: View {
    let title: String
    /// The point under your finger, or the headline when there isn't one
    let readout: String
    @ViewBuilder let chart: Content
    @ViewBuilder let rows: Rows
    @State private var showsNumbers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                CardTitle(title)
                Text(readout).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            chart.frame(height: 180)
            DisclosureGroup("Show Numbers", isExpanded: $showsNumbers) {
                VStack(spacing: 8) { rows }.padding(.top, 8)
            }
            .font(.subheadline)
            .tint(Theme.accentText)
        }
        .cardStyle()
    }
}

private extension Decimal { var plot: Double { Money.double(self) } }

private let moneyAxis = FloatingPointFormatStyle<Double>.Currency(code: Money.currencyCode).precision(.fractionLength(0))

/// Value adding up over time, against what the pass cost.
struct CumulativeChart: View {
    let points: [CumulativePoint]
    let passCost: Decimal?
    @State private var selected: Date?

    var body: some View {
        // Flat until the next thing was logged, so draw steps and carry on to today
        let last = points.last?.total ?? 0
        let drawn = points + [CumulativePoint(day: max(Calendar.current.startOfDay(for: .now), points.last?.day ?? .now), total: last)]
        ChartCard(title: "Gotten Back Over Time", readout: readout) {
            Chart {
                ForEach(Array(drawn.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Date", point.day), y: .value("Value", point.total.plot))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Theme.accent.opacity(0.14))
                    LineMark(x: .value("Date", point.day), y: .value("Value", point.total.plot))
                        .interpolationMethod(.stepEnd)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .foregroundStyle(Theme.accent)
                }
                if let passCost {
                    RuleMark(y: .value("Pass price", passCost.plot))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(.primary.opacity(0.6))
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text("Pass price \(Money.headline(passCost))").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                }
                if let selected {
                    RuleMark(x: .value("Date", selected)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(.secondary)
                }
            }
            .chartXSelection(value: $selected)
            .chartYAxis { AxisMarks(format: moneyAxis) }
            .accessibilityLabel("Gotten back over time")
            .accessibilityValue(summaryText)
        } rows: {
            ForEach(points.suffix(12).reversed()) { point in
                FigureRow(title: point.day.formatted(date: .abbreviated, time: .omitted), value: Money.text(point.total))
            }
        }
    }

    private var readout: String {
        guard let selected, let point = points.last(where: { $0.day <= selected }) else { return summaryText }
        return "\(Money.text(point.total)) by \(selected.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    private var summaryText: String {
        let total = points.last?.total ?? 0
        guard let passCost else { return "\(Money.text(total)) so far" }
        return total >= passCost ? "\(Money.text(total)) so far, past the pass price" : "\(Money.text(total)) of \(Money.text(passCost))"
    }
}

/// One bar a month: value, or visits.
struct MonthlyChart: View {
    enum Measure { case value, visits }
    let months: [MonthPoint]
    let measure: Measure
    @State private var selected: Date?

    private func amount(_ point: MonthPoint) -> Double { measure == .value ? point.value.plot : Double(point.visits) }
    private func text(_ point: MonthPoint) -> String {
        measure == .value ? Money.text(point.value) : "\(point.visits) visit\(point.visits == 1 ? "" : "s")"
    }

    var body: some View {
        ChartCard(title: measure == .value ? "Gotten Back by Month" : "Visits by Month", readout: readout) {
            Chart(months) { point in
                BarMark(x: .value("Month", point.month, unit: .month), y: .value("Amount", amount(point)), width: .ratio(0.6))
                    .cornerRadius(4)
                    .foregroundStyle(Theme.accent.opacity(isDimmed(point) ? 0.35 : 1))
            }
            .chartXSelection(value: $selected)
            .chartYAxis {
                if measure == .value { AxisMarks(format: moneyAxis) }
                else { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>().precision(.fractionLength(0))) } }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { AxisValueLabel(format: .dateTime.month(.narrow)) } }
            .accessibilityLabel(measure == .value ? "Gotten back by month" : "Visits by month")
            .accessibilityValue(readout)
        } rows: {
            ForEach(months.reversed()) { point in
                FigureRow(title: point.month.formatted(.dateTime.month(.wide).year()), value: text(point))
            }
        }
    }

    private var selectedPoint: MonthPoint? {
        selected.flatMap { day in months.last { $0.month <= day } }
    }
    private func isDimmed(_ point: MonthPoint) -> Bool { selectedPoint.map { $0 != point } ?? false }

    private var readout: String {
        if let point = selectedPoint { return "\(point.month.formatted(.dateTime.month(.wide).year())): \(text(point))" }
        guard let best = months.max(by: { amount($0) < amount($1) }), amount(best) > 0 else { return "Nothing yet" }
        return "Most in \(best.month.formatted(.dateTime.month(.wide))): \(text(best))"
    }
}

/// Amounts side by side with their names: one color, because the labels already say which is which.
/// Each row opens the entries behind it.
struct AmountBars: View {
    struct Row: Identifiable {
        let name: String
        let amount: Decimal
        let route: AppRoute
        var id: String { name }
    }
    let title: String
    let rows: [Row]

    var body: some View {
        let most = rows.map(\.amount).max() ?? 0
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title)
            ForEach(rows) { row in
                NavigationLink(value: row.route) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(row.name).font(.subheadline)
                            Spacer()
                            Text(Money.text(row.amount)).figureFont(16, weight: .semibold).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3).fill(Theme.accent)
                                .frame(width: max(3, geo.size.width * (most > 0 ? max(row.amount, 0).plot / most.plot : 0)))
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
        .cardStyle()
    }
}

/// Pass years next to each other: how much came back against what each one cost.
struct PassYearBars: View {
    let years: [PassYearResult]
    let showsHolder: Bool
    private let store = SavingsStore.shared

    var body: some View {
        let most = years.flatMap { [$0.summary.totalValue, $0.pass.cost] }.max() ?? 0
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                CardTitle("Pass Years Compared")
                Text("The line marks what each pass cost.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(years.reversed()) { year in
                let resort = ParkGroup(rawValue: year.pass.resort) ?? .disney
                NavigationLink(value: year.pass.isCurrent ? AppRoute.pass(resort, holder: year.pass.holder) : .closedPass(id: year.pass.id)) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(resort.shortName) \(year.pass.tierName)").font(.subheadline.weight(.semibold))
                                Text(subtitle(year)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Money.text(year.summary.totalValue)).figureFont(16, weight: .semibold).monospacedDigit()
                                Text(year.pass.hasPrice ? "of \(Money.text(year.pass.cost))" : "no price").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if most > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.accent)
                                        .frame(width: max(3, geo.size.width * max(year.summary.totalValue, 0).plot / most.plot), height: 10)
                                    if year.pass.hasPrice {
                                        Capsule().fill(.primary).frame(width: 3, height: 18)
                                            .offset(x: min(geo.size.width * year.pass.cost.plot / most.plot, geo.size.width - 3))
                                    }
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 18)
                            .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
        .cardStyle()
    }

    private func subtitle(_ year: PassYearResult) -> String {
        let dates: String
        if let end = year.pass.end {
            dates = "\((year.pass.start ?? end).formatted(.dateTime.month(.abbreviated).year())) – \(end.formatted(.dateTime.month(.abbreviated).year()))"
        } else {
            dates = "Now"
        }
        return showsHolder ? "\(store.name(for: year.pass.holder)) · \(dates)" : dates
    }
}
