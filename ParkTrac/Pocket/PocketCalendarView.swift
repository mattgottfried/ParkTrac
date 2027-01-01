import SwiftUI

/// Every visit, purchase and ride by day: a month to tap through, or the year at a glance.
struct PocketCalendarView: View {
    @AppStorage("pocketCalendarResort") private var resort = ""
    @AppStorage("pocketCalendarHolder") private var holder = ""
    @State private var draft: PocketDraft?

    var body: some View {
        PocketReader { book in
            let ledger = book.ledger.filtered(resort: resort.isEmpty ? nil : resort, holder: holder.isEmpty ? nil : holder)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PocketScopePicker(resort: $resort, holder: $holder, holders: book.holders)
                    if !holder.isEmpty {
                        Text("Visits and purchases for \(book.holderName(holder)). Rides aren't logged per person, so all of them show.")
                            .font(.footnote).pocketQuiet()
                    }
                    PocketCalendarBody(days: ledger.days(), book: book, scope: ParkGroup(rawValue: resort), draft: $draft)
                }
                .padding(Theme.Space.gutter)
            }
        }
        .navigationTitle("Activity Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
        .pocketDraftSheet(item: $draft)
    }
}

/// Owns what's selected, so tapping a day doesn't rebuild the ledger
private struct PocketCalendarBody: View {
    let days: [Date: PocketDay]
    let book: PocketBook
    let scope: ParkGroup?
    @Binding var draft: PocketDraft?
    @AppStorage("pocketCalendarShowsYear") private var showsYear = false
    /// Kept while the app runs, and across a relaunch
    @SceneStorage("pocketCalendarDay") private var storedDay = 0.0
    @SceneStorage("pocketCalendarMonth") private var storedMonth = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: Date { storedDay > 0 ? PocketMath.day(Date(timeIntervalSince1970: storedDay)) : PocketMath.day(.now) }
    private var month: Date { storedMonth > 0 ? PocketMath.month(Date(timeIntervalSince1970: storedMonth)) : PocketMath.month(selected) }

    private func show(_ month: Date) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { storedMonth = month.timeIntervalSince1970 }
    }
    private func select(_ day: Date) { storedDay = day.timeIntervalSince1970 }

    var body: some View {
        Picker("Show", selection: $showsYear) {
            Text("Month").tag(false)
            Text("Year").tag(true)
        }
        .pickerStyle(.segmented)

        if showsYear {
            PocketYearHeatmap(days: days, year: PocketMath.year(month)) { year in
                show(PocketMath.calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? month)
            } open: { month in
                show(month)
                showsYear = false
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                header
                PocketMonthGrid(month: month, days: days, selected: selected, select: select)
                legend
            }
            .pocketCard()
            .gesture(DragGesture(minimumDistance: 40).onEnded { drag in
                guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                show(PocketCalendarModel.shift(month, by: drag.translation.width < 0 ? 1 : -1))
            })

            VStack(alignment: .leading, spacing: 8) {
                Text("\(PocketRecords.monthText(month)) Totals").font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                PocketTotalsCard(totals: PocketCalendarModel.totals(month: month, days: days))
            }
            dayDetail
        }
    }

    private var header: some View {
        HStack {
            Button { show(PocketCalendarModel.shift(month, by: -1)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(PocketRecords.monthText(month)).font(Theme.display(20)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { show(PocketCalendarModel.shift(month, by: 1)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next month")
        }
        .overlay(alignment: .bottom) {
            if month != PocketMath.month(.now) {
                Button("Today") { select(PocketMath.day(.now)); show(PocketMath.month(.now)) }
                    .font(.caption.weight(.semibold))
                    .offset(y: 12)
            }
        }
        .padding(.bottom, month != PocketMath.month(.now) ? 12 : 0)
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { legendItems }
            VStack(alignment: .leading, spacing: 6) { legendItems }
        }
        .font(.caption)
        .pocketQuiet()
    }
    @ViewBuilder private var legendItems: some View {
        ForEach(ParkGroup.allCases) { PocketResortLabel(resort: $0) }
    }

    @ViewBuilder private var dayDetail: some View {
        let day = days[selected]
        VStack(alignment: .leading, spacing: 12) {
            Text(PocketRecords.formatted(selected, .dateTime.weekday(.wide).month(.wide).day()))
                .font(Theme.display(20))
                .accessibilityAddTraits(.isHeader)
            if let day {
                PocketTotalsCard(totals: day.totals)
                PocketDayEntries(day: day, book: book, draft: $draft)
            } else {
                Text("Nothing logged. Did you visit? Add it here.").font(.subheadline).pocketQuiet()
            }
            if selected <= .now {
                // Noon, so the entry lands on this day in Orlando wherever the phone is
                let noon = min(.now, selected.addingTimeInterval(12 * 3600))
                let resort = scope ?? day?.resorts.first
                HStack(spacing: 10) {
                    Button("Add Visit", systemImage: "ticket.fill") {
                        draft = .visit(PocketVisitDraft(resort: resort ?? .disney, date: noon, hint: "For \(PocketRecords.dayText(selected))."))
                    }
                    Button("Add Purchase", systemImage: "cart.fill") {
                        draft = .purchase(PocketPurchaseDraft(resort: resort ?? .disney, date: noon, hint: "For \(PocketRecords.dayText(selected))."))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .font(.subheadline.weight(.semibold))
            }
        }
    }
}

// MARK: - Month

struct PocketMonthGrid: View {
    let month: Date
    let days: [Date: PocketDay]
    var selected: Date? = nil
    let select: (Date) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        let cells = PocketCalendarModel.grid(month: month)
        let today = PocketMath.day(.now)
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(PocketCalendarModel.weekdays().enumerated()), id: \.offset) { _, name in
                    Text(name.short).font(.caption2.weight(.semibold)).pocketQuiet().frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: Self.columns, spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        PocketDayCell(date: date, day: days[date], isSelected: date == selected, isToday: date == today) { select(date) }
                    } else {
                        Color.clear.frame(height: 48).accessibilityHidden(true)
                    }
                }
            }
        }
        // Seven columns can't hold the largest text
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

private struct PocketDayCell: View {
    let date: Date
    let day: PocketDay?
    let isSelected: Bool
    let isToday: Bool
    let tap: () -> Void

    private var spoken: String {
        let name = PocketRecords.formatted(date, .dateTime.month(.wide).day())
        guard let day else { return "\(name), nothing logged" }
        func count(_ n: Int, _ word: String) -> String? { n == 0 ? nil : "\(n) \(word)\(n == 1 ? "" : "s")" }
        return ([name] + day.resorts.map(\.shortName)
                + [count(day.totals.visits, "visit"), count(day.totals.purchases, "purchase"), count(day.totals.rides, "ride")].compactMap { $0 })
            .joined(separator: ", ")
    }

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 3) {
                Text("\(PocketMath.calendar.component(.day, from: date))")
                    .font(.system(.callout, design: .rounded).weight(isToday || isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : isToday ? AnyShapeStyle(PocketPalette.goldText) : AnyShapeStyle(.primary))
                HStack(spacing: 3) {
                    ForEach(day?.resorts ?? []) { resort in
                        // A filled dot for a visit, a ring when there are only purchases or rides
                        let visited = day?.visits.contains { $0.resort == resort.rawValue } ?? false
                        Circle()
                            .strokeBorder(isSelected ? .white : PocketPalette.mark(resort), lineWidth: visited ? 4 : 1.5)
                            .frame(width: 7, height: 7)
                    }
                }
                .frame(height: 8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
                if isSelected { RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).fill(Theme.navy) }
            }
            .overlay {
                if isToday && !isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Year

private struct PocketYearHeatmap: View {
    let days: [Date: PocketDay]
    let year: Int
    let pick: (Int) -> Void
    let open: (Date) -> Void

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    var body: some View {
        let years = PocketCalendarModel.years(days: days)
        let months = PocketCalendarModel.heatYear(year, days: days)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(String(year)).font(Theme.display(22)).accessibilityAddTraits(.isHeader)
                Spacer()
                if years.count > 1 {
                    Picker("Year", selection: Binding(get: { year }, set: pick)) {
                        ForEach(years.contains(year) ? years : (years + [year]).sorted(by: >), id: \.self) { Text(String($0)).tag($0) }
                    }
                }
            }
            let active = months.reduce(0) { $0 + $1.activeDays }
            Text("\(active) \(active == 1 ? "day" : "days") with something logged").font(.subheadline).pocketQuiet()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 14)], spacing: 14) {
                ForEach(months) { month in
                    Button { open(month.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(PocketRecords.formatted(month.id, .dateTime.month(.abbreviated))).font(.caption.weight(.semibold))
                            LazyVGrid(columns: Self.columns, spacing: 2) {
                                ForEach(Array(month.cells.enumerated()), id: \.offset) { _, date in
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(date.map { PocketPalette.heat(PocketCalendarModel.heat(days[$0]?.totals.entries ?? 0)) } ?? .clear)
                                        .aspectRatio(1, contentMode: .fit)
                                }
                            }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(PocketRecords.monthText(month.id)), \(month.activeDays) active days, \(month.entries) entries")
                    .accessibilityHint("Opens the month")
                    .accessibilityAddTraits(.isButton)
                }
            }
            HStack(spacing: 4) {
                Text("Less")
                ForEach(0..<5, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2).fill(PocketPalette.heat(level)).frame(width: 12, height: 12)
                }
                Text("More entries in a day")
            }
            .font(.caption2)
            .pocketQuiet()
            .accessibilityHidden(true)
        }
        .pocketCard()
    }
}
