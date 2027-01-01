import SwiftData
import SwiftUI

/// The visits, purchases and rides behind a number: a chart bar, a record, a search result.
struct PocketEntriesView: View {
    let title: String
    let selection: PocketBook.Selection
    @State private var draft: PocketDraft?

    var body: some View {
        PocketReader { book in
            let ledger = book.ledger(selection)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if ledger.isEmpty {
                        EmptyStateCard(title: "Nothing here now", detail: "These entries were deleted or moved.", symbol: "tray")
                    } else {
                        PocketTotalsCard(totals: ledger.totals)
                        ForEach(ledger.days().values.sorted { $0.id > $1.id }) { day in
                            Text(PocketRecords.formatted(day.id, .dateTime.weekday(.wide).month(.wide).day().year()))
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            PocketDayEntries(day: day, book: book, draft: $draft)
                        }
                    }
                }
                .padding(Theme.Space.gutter)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
        .pocketDraftSheet(item: $draft)
    }
}

/// Value, spending and counts for any set of entries
struct PocketTotalsCard: View {
    let totals: PocketTotals

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PocketGrid(minimum: 96) {
                PocketMetric(value: .amount(totals.value), label: "Pass value, est.")
                PocketMetric(value: .amount(totals.spent), label: "Spent")
                PocketMetric(value: .text("\(totals.visits)"), label: totals.visits == 1 ? "Visit" : "Visits")
                PocketMetric(value: .text("\(totals.rides)"), label: totals.rides == 1 ? "Ride" : "Rides")
            }
            if totals.value > 0 {
                PocketText("Tickets \(pocketMoney(totals.gate)), parking \(pocketMoney(totals.parking)), discounts \(pocketMoney(totals.discounts)).")
                    .font(.footnote)
                    .pocketQuiet()
            }
        }
        .animation(.snappy, value: totals)
        .pocketCard()
    }
}

/// One day's entries in the order they happened, each with its own menu: edit, log again, delete.
struct PocketDayEntries: View {
    let day: PocketDay
    let book: PocketBook
    @Binding var draft: PocketDraft?

    private enum Row: Identifiable {
        case visit(PocketVisit), purchase(PocketPurchase), ride(PocketRide)

        var id: String {
            switch self {
            case .visit(let row):    return "v\(row.ref)"
            case .purchase(let row): return "p\(row.ref)"
            case .ride(let row):     return "r\(row.ref)"
            }
        }
        var date: Date {
            switch self {
            case .visit(let row):    return row.date
            case .purchase(let row): return row.date
            case .ride(let row):     return row.date
            }
        }
    }

    var body: some View {
        let rows = (day.visits.map(Row.visit) + day.purchases.map(Row.purchase) + day.rides.map(Row.ride)).sorted { $0.date < $1.date }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Divider().padding(.leading, 44) }
                switch row {
                case .visit(let visit):       PocketVisitRow(visit: visit, book: book, draft: $draft)
                case .purchase(let purchase): PocketPurchaseRow(purchase: purchase, book: book, draft: $draft)
                case .ride(let ride):         PocketRideRow(ride: ride, log: book.rides[ride.ref])
                }
            }
        }
        .pocketCard(padding: 12)
    }
}

/// Icon, two lines, an amount, and the same actions from the ••• button or a long press
private struct PocketEntryRow<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var amount: Double? = nil
    var amountNote: String? = nil
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                PocketText(detail).font(.caption).pocketQuiet()
                if let amountNote { PocketText(amountNote).font(.caption).foregroundStyle(Theme.gain) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let amount {
                PocketAmount(value: amount).font(.system(.subheadline, design: .rounded).weight(.semibold))
            }
            Menu { actions } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(title)")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu { actions }
    }
}

private struct PocketVisitRow: View {
    let visit: PocketVisit
    let book: PocketBook
    @Binding var draft: PocketDraft?
    @Environment(\.modelContext) private var context

    private var detail: String {
        var parts: [String] = []
        if visit.gate > 0, !visit.holders.isEmpty {
            parts.append(visit.holders.count == 1 ? "Ticket \(pocketMoney(visit.gate)), \(book.holderName(visit.holders[0]))"
                                                  : "Ticket \(pocketMoney(visit.gate)) for each of \(visit.holders.count) passes")
        }
        if visit.parkingTotal > 0 { parts.append("\(visit.parkingType.isEmpty ? "Parking" : "\(visit.parkingType) parking") \(pocketMoney(visit.parkingTotal))") }
        return parts.isEmpty ? "Visit" : parts.joined(separator: " · ")
    }

    var body: some View {
        let saving = book.visits[visit.ref]
        PocketEntryRow(symbol: "ticket.fill", tint: ParkGroup(rawValue: visit.resort).map(PocketPalette.mark) ?? Theme.accent,
                       title: visit.place.isEmpty ? "Visit" : visit.place, detail: detail, amount: visit.value) {
            Button("Edit", systemImage: "pencil") { draft = .editVisit(saving) }
            if let resort = ParkGroup(rawValue: visit.resort) {
                Button("Log This Again Today", systemImage: "arrow.clockwise") {
                    draft = .visit(PocketVisitDraft(resort: resort, park: visit.place, parkingType: visit.parkingType, holders: saving.holders,
                                                    hint: "Same park, passes and parking as \(PocketRecords.dayText(PocketMath.day(visit.date))). The ticket price is today's."))
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                UndoDeleteCenter.shared.delete([saving], message: "Deleted visit", in: context)
            }
        }
    }
}

private struct PocketPurchaseRow: View {
    let purchase: PocketPurchase
    let book: PocketBook
    @Binding var draft: PocketDraft?
    @Environment(\.modelContext) private var context

    var body: some View {
        let log = book.purchases[purchase.ref]
        let discount = book.ledger.discount(purchase)
        let who = book.holders.count > 1 && discount > 0 ? [book.holderName(purchase.holder)] : []
        PocketEntryRow(symbol: purchase.category == "Food" ? "fork.knife" : purchase.category == "Merchandise" ? "bag.fill" : "cart.fill",
                       tint: Theme.accent, title: purchase.place.isEmpty ? purchase.category : purchase.place,
                       detail: ([purchase.category, PocketRecords.formatted(purchase.date, .dateTime.hour().minute())] + who).joined(separator: " · "),
                       // A benefit logged on its own cost nothing
                       amount: purchase.amount == 0 && discount > 0 ? nil : purchase.amount,
                       amountNote: discount > 0 ? "Saved \(purchase.isConfirmed ? "" : "about ")\(pocketMoney(discount))" : nil) {
            Button("Edit", systemImage: "pencil") { draft = .editPurchase(log) }
            Button("Log Again", systemImage: "arrow.clockwise") { draft = .again(log) }
            Button("Delete", systemImage: "trash", role: .destructive) {
                UndoDeleteCenter.shared.delete([log], message: "Deleted purchase", in: context)
            }
        }
    }
}

private struct PocketRideRow: View {
    let ride: PocketRide
    let log: RideLog
    @Environment(\.modelContext) private var context

    var body: some View {
        PocketEntryRow(symbol: "figure.jumprope", tint: Theme.teal, title: ride.name,
                       detail: "\(ride.park) · \(PocketRecords.formatted(ride.date, .dateTime.hour().minute()))") {
            if !ride.rideId.isEmpty {
                Button("Open Ride", systemImage: "arrow.up.right.square") { PocketRouter.shared.leave(for: .ride(id: ride.rideId)) }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                UndoDeleteCenter.shared.delete([log], message: "Deleted “\(ride.name)”", in: context)
            }
        }
    }
}
