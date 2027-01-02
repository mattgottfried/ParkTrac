import Charts
import SwiftData
import SwiftUI

/// Personal bests, this year against last, and charts. Every number opens to the entries behind it.
struct PocketRecordsView: View {
    @Environment(AppState.self) private var appState
    private var resort: String { appState.selectedResort.rawValue }
    @AppStorage("pocketRecordsHolder") private var holder = ""
    @Query(filter: PocketRecords.ratedFilter) private var rated: [BucketRestaurant]

    var body: some View {
        PocketReader { book in
            let ledger = book.ledger.filtered(resort: resort.isEmpty ? nil : resort, holder: holder.isEmpty ? nil : holder)
            let passes = book.passes.filter { (resort.isEmpty || $0.resort.rawValue == resort) && (holder.isEmpty || $0.holder == holder) }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PocketScopePicker(holder: $holder, holders: book.holders)
                    if ledger.isEmpty {
                        EmptyStateCard(title: "No records yet", detail: "Log a visit, a purchase or a ride and your records start here.", symbol: "chart.bar.fill")
                    }
                    PocketFoldingSection(title: "Personal Records", key: "recordsBests") {
                        PocketRecordList(records: PocketRecords.build(
                            ledger: ledger, restaurants: PocketRecords.ratings(rated, resort: resort),
                            passes: passes.map { .init(name: "\($0.holderName)'s \($0.resort.shortName) \($0.tier.name)", value: book.recovery($0).value) }),
                                         book: book)
                    }
                    PocketFoldingSection(title: "Year over Year", key: "recordsYears") {
                        PocketYearCard(comparison: PocketYearComparison.build(ledger: ledger))
                    }
                    if !passes.isEmpty {
                        PocketFoldingSection(title: "Value vs. Cost", key: "recordsValue") { PocketValueChart(passes: passes, book: book) }
                        PocketFoldingSection(title: "Renewal Progress", key: "recordsRenewal") { PocketRenewalCard(passes: passes, book: book) }
                    }
                    if !ledger.isEmpty {
                        let months = PocketCharts.months(ledger: ledger)
                        PocketFoldingSection(title: "Monthly Spending", key: "recordsSpending") {
                            PocketMonthChart(months: months, ledger: ledger, book: book, measure: .spending)
                        }
                        PocketFoldingSection(title: "Where It Went", key: "recordsCategories") { PocketCategoryChart(ledger: ledger, book: book) }
                        PocketFoldingSection(title: "Visit Activity", key: "recordsActivity") {
                            PocketMonthChart(months: months, ledger: ledger, book: book, measure: .visits)
                        }
                    }
                }
                .padding(Theme.Space.gutter)
            }
        }
        .navigationTitle("Records & Trends")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
    }
}

// MARK: - Records

extension PocketRecords {
    static let ratedFilter = #Predicate<BucketRestaurant> { $0.isVisited && ($0.mattRating > 0 || $0.wifeRating > 0) }

    /// Either person's rating counts; with both, their average. An empty resort means all of them.
    static func ratings(_ rated: [BucketRestaurant], resort: String = "") -> [RatedRestaurant] {
        rated.filter { ParkGroup(rawValue: $0.resort) != nil && (resort.isEmpty || $0.resort == resort) }.map { restaurant in
            let given = [restaurant.mattRating, restaurant.wifeRating].filter { $0 > 0 }
            return .init(name: restaurant.name, rating: given.reduce(0, +) / Double(max(1, given.count)))
        }
    }
}

/// The best few on the tools page, with the same answers as the full list
struct PocketRecordsSummary: View {
    let book: PocketBook
    @Query(filter: PocketRecords.ratedFilter) private var rated: [BucketRestaurant]

    var body: some View {
        let all = PocketRecords.build(ledger: book.ledger, restaurants: PocketRecords.ratings(rated),
                                      passes: book.passes.map { .init(name: "\($0.resort.shortName) \($0.tier.name)", value: book.recovery($0).value) })
        let best = all.filter(\.hasValue).prefix(3)
        VStack(alignment: .leading, spacing: 0) {
            if best.isEmpty { Text("Log a visit, a purchase or a ride and your records start here.").font(.subheadline).pocketQuiet().padding(.vertical, 8) }
            ForEach(best) { PocketRecordRow(record: $0, opens: false) }
            NavigationLink { PocketRecordsView() } label: { PocketLinkLabel("All Records & Charts", symbol: "chart.bar.fill") }.buttonStyle(.plain)
        }
        .pocketCard(padding: 12)
    }
}

private struct PocketRecordList: View {
    let records: [PocketRecord]
    let book: PocketBook

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                if index > 0 { Divider().padding(.leading, 46) }
                if record.entries.isEmpty {
                    PocketRecordRow(record: record, opens: false)
                } else {
                    NavigationLink { PocketEntriesView(title: record.title, selection: book.selection(record.entries)) } label: {
                        PocketRecordRow(record: record, opens: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .pocketCard(padding: 12)
    }
}

struct PocketRecordRow: View {
    let record: PocketRecord
    let opens: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: record.symbol, tint: record.hasValue ? Theme.accent : .gray, size: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.caption.weight(.semibold)).pocketQuiet()
                if let text = record.text { Text(text).font(.headline) }
                if let money = record.money { PocketAmount(value: money).font(.system(.headline, design: .rounded)) }
                Text(record.detail).font(.footnote).pocketQuiet()
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).pocketQuiet() }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Year over year

private struct PocketYearCard: View {
    let comparison: PocketYearComparison

    var body: some View {
        let now = comparison.current, then = comparison.previous
        VStack(alignment: .leading, spacing: 10) {
            if comparison.hasPrevious {
                Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("Through \(PocketRecords.formatted(.now, .dateTime.month(.abbreviated).day()))").gridColumnAlignment(.leading)
                        Text(String(comparison.year - 1))
                        Text(String(comparison.year))
                        Text("Change")
                    }
                    .font(.caption.weight(.semibold))
                    .pocketQuiet()
                    row("Visits", Double(then.visits), Double(now.visits), money: false)
                    row("Rides", Double(then.rides), Double(now.rides), money: false)
                    row("Spent", then.spent, now.spent, money: true)
                    row("Pass value, est.", then.value, now.value, money: true)
                }
                .minimumScaleFactor(0.7)
            } else {
                Text("Nothing was logged by this date in \(String(comparison.year - 1)), so there's no fair comparison yet.")
                    .font(.subheadline).pocketQuiet()
                PocketTotalsCard(totals: now)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func row(_ label: String, _ then: Double, _ now: Double, money: Bool) -> some View {
        let change = now - then
        func text(_ value: Double) -> String { money ? pocketMoney(value, whole: true) : value.formatted(.number.precision(.fractionLength(0))) }
        let sign = change > 0 ? "+" : change < 0 ? "−" : ""
        return GridRow {
            Text(label).font(.subheadline)
            Text(text(then)).pocketQuiet()
            Text(text(now)).fontWeight(.semibold)
            Text(change == 0 ? "Same" : sign + text(abs(change))).pocketQuiet()
        }
        .font(.system(.subheadline, design: .rounded))
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PocketPreferences.shared.hidesAmounts && money ? "\(label), amounts hidden"
                            : "\(label): \(text(now)) this year, \(text(then)) by this date last year")
    }
}

// MARK: - Charts

/// The line above a chart: what's selected, or the whole span. Also opens the entries behind it.
private struct PocketReadout: View {
    let title: String
    let value: PocketMetric.Value
    var entries: PocketEntries? = nil
    let book: PocketBook

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            PocketMetric(value: value, label: title)
            if let entries, !entries.isEmpty {
                NavigationLink { PocketEntriesView(title: title, selection: book.selection(entries)) } label: {
                    Label("See Entries", systemImage: "list.bullet").font(.footnote.weight(.semibold)).frame(minHeight: 44)
                }
            }
        }
    }
}

private extension View {
    /// Recessive grid, amounts hidden on the axis too
    func pocketMoneyAxis() -> some View {
        chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.hairline)
                AxisValueLabel {
                    if let amount = mark.as(Double.self) { Text(pocketMoney(amount, whole: true)).font(.caption2) }
                }
            }
        }
    }
}

/// Running value for one pass against what it cost
private struct PocketValueChart: View {
    let passes: [PocketPassCard]
    let book: PocketBook
    @AppStorage("pocketRecordsPass") private var passId = ""
    @State private var selected: Date?

    var body: some View {
        let card = passes.first { $0.id == passId } ?? passes[0]
        let ledger = book.yearLedger(card)
        let points = PocketCharts.cumulativeValue(ledger: ledger, from: card.yearStart)
        let color = PocketPalette.mark(card.resort)
        VStack(alignment: .leading, spacing: 12) {
            if passes.count > 1 {
                Picker("Pass", selection: Binding(get: { card.id }, set: { passId = $0; selected = nil })) {
                    ForEach(passes) { Text("\($0.holderName), \($0.resort.shortName)").tag($0.id) }
                }
            }
            if points.isEmpty {
                Text("Log a visit with this pass to start the line.").font(.subheadline).pocketQuiet()
            } else {
                let point = selected.flatMap { day in points.last { $0.date <= PocketMath.day(day) } }
                let shown = point ?? points[points.count - 1]
                let day = point.map { point in ledger.filtered(from: point.date, to: point.date.addingTimeInterval(24 * 3600)) }
                PocketReadout(title: point == nil ? "Value so far, estimated" : "By \(PocketRecords.dayText(shown.date)), estimated",
                              value: .amount(shown.value), entries: PocketEntries(day ?? ledger), book: book)
                chart(points, card: card, color: color, shown: point)
                if card.cost > 0 {
                    PocketText("Dashed line: the \(pocketMoney(card.cost, whole: true)) you paid.").font(.footnote).pocketQuiet()
                } else {
                    Text("Add the pass's price in Annual Passes to draw the break-even line.").font(.footnote).pocketQuiet()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func chart(_ points: [PocketCharts.Point], card: PocketPassCard, color: Color, shown: PocketCharts.Point?) -> some View {
        // Carried to today, so a quiet month reads as flat instead of missing
        let drawn = points + (points.last.map { $0.date < PocketMath.day(.now) ? [PocketCharts.Point(date: PocketMath.day(.now), value: $0.value)] : [] } ?? [])
        return Chart {
            ForEach(drawn) { point in
                AreaMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(color.opacity(0.1))
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            if card.cost > 0 {
                RuleMark(y: .value("Cost", card.cost))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, alignment: .leading) { Text("Pass cost").font(.caption2).foregroundStyle(.secondary) }
            }
            if let shown {
                RuleMark(x: .value("Selected", shown.date)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(.secondary)
                PointMark(x: .value("Date", shown.date), y: .value("Value", shown.value)).symbolSize(80).foregroundStyle(color)
            }
        }
        .chartYScale(domain: 0...max(card.cost * 1.15, (points.last?.value ?? 0) * 1.1, 10))
        .chartXSelection(value: $selected)
        .pocketMoneyAxis()
        .frame(height: 220)
        .accessibilityHidden(PocketPreferences.shared.hidesAmounts)
    }
}

/// Bars for the last twelve months: spending, or visits
private struct PocketMonthChart: View {
    enum Measure { case spending, visits }

    let months: [PocketCharts.Month]
    let ledger: PocketLedger
    let book: PocketBook
    let measure: Measure
    @State private var selected: Date?

    private func amount(_ month: PocketCharts.Month) -> Double { measure == .spending ? month.totals.spent : Double(month.totals.visits) }

    var body: some View {
        let picked = selected.flatMap { date in months.last { $0.id <= date } }
        let total = months.reduce(0) { $0 + amount($1) }
        let span = picked.map { ledger.filtered(from: $0.id, to: PocketCalendarModel.shift($0.id, by: 1)) }
            ?? ledger.filtered(from: months.first?.id)
        let color = Theme.upcoming
        VStack(alignment: .leading, spacing: 12) {
            PocketReadout(title: picked.map { PocketRecords.monthText($0.id) } ?? "Last 12 months",
                          value: measure == .spending ? .amount(picked.map(amount) ?? total) : .text("\(Int(picked.map(amount) ?? total))"),
                          entries: measure == .spending ? PocketEntries(purchases: span.purchases.map(\.ref)) : PocketEntries(visits: span.visits.map(\.ref)),
                          book: book)
            if total == 0 {
                Text(measure == .spending ? "No purchases in the last 12 months." : "No visits logged in the last 12 months.")
                    .font(.subheadline).pocketQuiet()
            } else {
                let chart = Chart(months) { month in
                    BarMark(x: .value("Month", month.id, unit: .month, calendar: PocketMath.calendar), y: .value("Total", amount(month)), width: .ratio(0.6))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .foregroundStyle(color.opacity(picked == nil || picked?.id == month.id ? 1 : 0.35))
                        .accessibilityLabel(PocketRecords.monthText(month.id))
                        .accessibilityValue(measure == .spending ? pocketMoney(month.totals.spent) : "\(month.totals.visits) visits")
                }
                .chartXSelection(value: $selected)
                .chartXAxis {
                    AxisMarks(values: months.enumerated().filter { $0.offset % 3 == 2 }.map(\.element.id)) { mark in
                        AxisValueLabel(centered: true) {
                            if let date = mark.as(Date.self) { Text(PocketRecords.formatted(date, .dateTime.month(.abbreviated))).font(.caption2) }
                        }
                    }
                }
                if measure == .spending {
                    chart.pocketMoneyAxis().frame(height: 190)
                } else {
                    chart.chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.hairline)
                            AxisValueLabel()
                        }
                    }
                    .frame(height: 160)
                }
            }
        }
        .pocketCard()
    }
}

/// Spending by category. Plain rows, each a button, so it needs no legend and reads the same aloud.
private struct PocketCategoryChart: View {
    let ledger: PocketLedger
    let book: PocketBook

    var body: some View {
        let slices = PocketCharts.categories(ledger: ledger)
        let most = slices.map(\.amount).max() ?? 0
        VStack(alignment: .leading, spacing: 14) {
            if slices.isEmpty { Text("No purchases logged yet.").font(.subheadline).pocketQuiet() }
            ForEach(slices) { slice in
                let refs = ledger.purchases.filter { ($0.category.isEmpty ? "Other" : $0.category) == slice.category }.map(\.ref)
                NavigationLink { PocketEntriesView(title: slice.category, selection: book.selection(PocketEntries(purchases: refs))) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(slice.category).font(.subheadline.weight(.semibold))
                            Text("\(slice.count)").font(.caption).pocketQuiet()
                            Spacer()
                            PocketAmount(value: slice.amount).font(.system(.subheadline, design: .rounded).weight(.semibold))
                        }
                        PocketBar(fraction: most > 0 ? slice.amount / most : 0, fill: Theme.upcoming)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// How far through its year each pass is, next to how much it's earned back
private struct PocketRenewalCard: View {
    let passes: [PocketPassCard]
    let book: PocketBook

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(passes) { card in
                let recovery = book.recovery(card)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(card.holderName), \(card.tier.name)").font(.subheadline.weight(.semibold))
                        Spacer(minLength: 6)
                        PocketResortLabel(resort: card.resort).font(.caption).pocketQuiet()
                    }
                    if let elapsed = PocketRecovery.yearElapsed(start: card.yearStart, expiry: card.expiry) {
                        bar("Year gone by", elapsed, .secondary)
                    }
                    if let fraction = recovery.fraction { bar("Earned back, est.", fraction, PocketPalette.mark(card.resort)) }
                    Text(PocketRecovery.countdown(expiry: card.expiry)).font(.caption).pocketQuiet()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .pocketCard()
    }

    private func bar(_ label: String, _ fraction: Double, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.caption).frame(width: 110, alignment: .leading)
            PocketBar(fraction: fraction, fill: color)
            Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.caption.weight(.semibold)).monospacedDigit().fixedSize().frame(minWidth: 48, alignment: .trailing)
        }
    }
}
