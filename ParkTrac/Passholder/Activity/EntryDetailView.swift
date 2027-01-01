import SwiftUI
import SwiftData

/// Edit, repeat and delete for any entry, wherever it's listed.
@MainActor
enum EntryActions {
    static func delete(_ key: String, in context: ModelContext) {
        guard let id = RecordKeys.shared.identifier(for: key) else { return }
        switch id.entityName {
        case "VisitSaving":       delete(VisitSaving.self, id, "Visit deleted", in: context)
        case "PurchaseLog":       delete(PurchaseLog.self, id, "Purchase deleted", in: context)
        case "RideLog":           delete(RideLog.self, id, "Ride deleted", in: context)
        case "DiningReservation": delete(DiningReservation.self, id, "Reservation deleted", in: context)
        case "HotelStay":
            // The hotel stays on the Bucket List: only this stay goes
            guard let hotel = find(HotelStay.self, id, in: context) else { return }
            let before = (hotel.checkIn, hotel.checkOut)
            hotel.isVisited = false
            hotel.checkIn = nil
            hotel.checkOut = nil
            func putBack() { hotel.isVisited = true; hotel.checkIn = before.0; hotel.checkOut = before.1 }
            do {
                try RecordSaving.save(context)
                LogCenter.shared.didSave("Stay removed", detail: hotel.hotelName) { putBack(); try RecordSaving.save(context) }
            } catch {
                putBack()
                SaveFailureCenter.shared.report(SaveFailure("Your change", error, hint: "The stay is still there.") { delete(key, in: context) })
            }
        default: break
        }
    }

    /// Opens the same form with everything filled in, dated now: one tap to log it again
    static func duplicate(_ key: String, in context: ModelContext) {
        guard let id = RecordKeys.shared.identifier(for: key) else { return }
        if let visit = find(VisitSaving.self, id, in: context) {
            LogCenter.shared.open(.visit, prefill: LogPrefill(resort: visit.resort, park: visit.parkName))
        } else if let purchase = find(PurchaseLog.self, id, in: context) {
            let again = repeating(purchase)
            LogCenter.shared.open(again.action, prefill: again.prefill)
        }
    }

    /// The form and starting point for the same thing again, whatever kind of entry it was
    static func repeating(_ purchase: PurchaseLog) -> (action: LogAction, prefill: LogPrefill) {
        if purchase.isSavingOnly {
            return (.saving, LogPrefill(resort: purchase.resort, park: purchase.park.isEmpty ? nil : purchase.park, location: purchase.note,
                                        category: purchase.category, amount: Money.from(purchase.discountAmount ?? 0),
                                        holder: PassHolders.key(purchase.passHolder)))
        }
        return (LogAction(category: purchase.category), draft(purchase).again)
    }

    static func refund(_ purchase: PurchaseLog) {
        LogCenter.shared.open(LogAction(category: purchase.category), prefill: draft(purchase).refund)
    }

    private static func draft(_ purchase: PurchaseLog) -> PurchaseDraft {
        PurchaseDraft(editing: purchase, legacyRate: SavingsStore.shared.legacyRate(for: purchase))
    }

    static func find<T: PersistentModel>(_ type: T.Type, _ id: PersistentIdentifier, in context: ModelContext) -> T? {
        guard id.entityName == String(describing: type) else { return nil }
        // Anything on screen is already loaded, so the fetch is only a fallback
        return context.registeredModel(for: id) ?? (try? context.fetch(FetchDescriptor<T>()))?.first { $0.persistentModelID == id }
    }

    private static func delete<T: PersistentModel>(_ type: T.Type, _ id: PersistentIdentifier, _ message: String, in context: ModelContext) {
        guard let model = find(type, id, in: context) else { return }
        withAnimation { UndoDeleteCenter.shared.delete([model], message: message, in: context) }
    }
}

/// Everything about one entry, and how its value was worked out.
struct EntryDetailView: View {
    let key: String
    @Environment(\.modelContext) private var context

    var body: some View {
        Group {
            if let id = RecordKeys.shared.identifier(for: key), !UndoDeleteCenter.shared.hiddenIds.contains(id) {
                if let visit = EntryActions.find(VisitSaving.self, id, in: context) { VisitEntryView(visit: visit) }
                else if let purchase = EntryActions.find(PurchaseLog.self, id, in: context) { PurchaseEntryView(purchase: purchase) }
                else if let ride = EntryActions.find(RideLog.self, id, in: context) { RideEntryView(ride: ride) }
                else if let hotel = EntryActions.find(HotelStay.self, id, in: context) { HotelEntryView(hotel: hotel) }
                else if let reservation = EntryActions.find(DiningReservation.self, id, in: context) { ReservationEntryView(reservation: reservation) }
                else { gone }
            } else {
                gone
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Delete is the last row, and the saved message would cover it
        .contentMargins(.bottom, 84, for: .scrollContent)
    }

    private var gone: some View {
        ContentUnavailableView("Deleted", systemImage: "trash", description: Text("This entry is no longer here."))
    }
}

private extension View {
    /// Edit, in the corner of every entry, so it's there without scrolling.
    func editButton(_ edit: @escaping () -> Void) -> some View {
        toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit", action: edit).accessibilityIdentifier("editEntry") } }
    }
}

/// Repeat and Delete: the same two at the bottom of every entry.
private struct EntryButtons: View {
    let key: String
    var canRepeat = true
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Section {
            if canRepeat { Button("Log It Again", systemImage: "plus.square.on.square") { EntryActions.duplicate(key, in: context) } }
            Button("Delete", systemImage: "trash", role: .destructive) {
                EntryActions.delete(key, in: context)
                dismiss()
            }
            .accessibilityIdentifier("deleteEntry")
        }
    }
}

private struct EntryHeader: View {
    let title: String
    let date: Date
    let detail: String
    let amount: String
    let amountLabel: String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).displayFont(26, relativeTo: .title)
                Text([date.formatted(date: .long, time: .shortened), detail].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(amount).figureFont(34, relativeTo: .largeTitle).monospacedDigit()
                    Text(amountLabel).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Visit

private struct VisitEntryView: View {
    let visit: VisitSaving
    @State private var isEditing = false
    private let store = SavingsStore.shared

    var body: some View {
        let holders = visit.holders, drivers = visit.parkingValue > 0 ? visit.parkingHolders : []
        let gate = Money.from(visit.gateValue), parking = Money.from(visit.parkingValue)
        List {
            EntryHeader(title: visit.parkName.isEmpty ? "Park Visit" : visit.parkName, date: visit.date,
                        detail: ParkGroup(rawValue: visit.resort)?.shortName ?? visit.resort,
                        amount: Money.text(gate * Decimal(holders.count) + parking * Decimal(drivers.count)), amountLabel: "in value")
            Section {
                FigureRow(title: "Admission", value: Money.text(gate * Decimal(holders.count)),
                          detail: holders.count > 1 ? "\(Money.text(gate)) × \(holders.count) passes" : nil)
                Text(valuation).font(.subheadline).foregroundStyle(.secondary)
                if visit.publishedPrice > 0, Money.from(visit.publishedPrice) != gate {
                    FigureRow(title: "Single-Day Price That Day", value: Money.text(Money.from(visit.publishedPrice)))
                }
                if !drivers.isEmpty {
                    FigureRow(title: visit.parkingType.isEmpty ? "Parking" : "\(visit.parkingType) Parking", value: Money.text(parking * Decimal(drivers.count)),
                              detail: drivers.count > 1 ? "\(Money.text(parking)) × \(drivers.count) cars" : "One car")
                }
                CertaintyLabel(isConfirmed: false)
            } header: {
                Text("How It Adds Up")
            }
            Section {
                LabeledContent(holders.count > 1 ? "Passes Used" : "Pass Used", value: NameList.format(holders.map(store.name)))
                if !visit.typedNote.isEmpty { LabeledContent("Note", value: visit.typedNote) }
            }
            EntryButtons(key: RecordKeys.shared.key(visit))
        }
        .canvasBackground()
        .navigationTitle("Visit")
        .editButton { isEditing = true }
        .sheet(isPresented: $isEditing) { EditSheet { VisitLogView(editing: visit, onDone: $0) } }
    }

    private var valuation: String {
        switch AdmissionMethod(rawValue: visit.admissionMethod) ?? .legacy {
        case .legacy, .custom: return visit.gateValue > 0 ? "The amount you entered." : "No ticket value was entered."
        case .published:       return "That day's single-day ticket price."
        case .multiDay:        return "A multi-day ticket's price per day."
        case .excluded:        return "Not counted. A second park on the same day, or your choice."
        case .unknown:         return "No price was known when this was logged. Edit it to add one."
        }
    }
}

/// An edit form in its own sheet.
private struct EditSheet<Form: View>: View {
    @ViewBuilder let form: (_ onDone: @escaping () -> Void) -> Form
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            form { dismiss() }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(Theme.accentText)
        .interactiveDismissDisabled()
    }
}

// MARK: - Purchase

private struct PurchaseEntryView: View {
    let purchase: PurchaseLog
    @State private var isEditing = false
    @State private var showsReceipt = false
    @State private var saveFailure: SaveFailure?
    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared

    var body: some View {
        let entry = purchase.ledgerEntry
        let value = store.book.discount(of: entry)
        List {
            EntryHeader(title: purchase.title, date: purchase.date,
                        detail: [purchase.park, ParkGroup(rawValue: purchase.resort)?.shortName ?? purchase.resort].filter { !$0.isEmpty }.joined(separator: " · "),
                        amount: Money.text(purchase.isSavingOnly ? value.amount : entry.paid),
                        amountLabel: purchase.isSavingOnly ? "saved" : purchase.isRefund ? "refunded" : "paid")
            Section {
                if purchase.isSavingOnly {
                    Text("A benefit with nothing bought.").font(.subheadline)
                } else {
                    FigureRow(title: "Before Discount", value: Money.text(original(entry, value.amount)))
                    FigureRow(title: "Discount", value: Money.text(-value.amount), detail: rateText(entry, value.amount), valueColor: value.amount > 0 ? Theme.gain : .primary)
                    extra("Tax", purchase.taxAmount)
                    extra("Tip", purchase.tipAmount)
                    extra("Items With No Discount", purchase.ineligibleAmount)
                    FigureRow(title: purchase.isRefund ? "Refunded" : "Paid", value: Money.text(entry.paid), isStrong: true)
                }
                if value.amount != 0 {
                    CertaintyLabel(isConfirmed: value.certainty == .confirmed)
                    if value.certainty == .estimated, purchase.category != SpendCategory.parking {
                        Button("It Matches My Receipt", systemImage: "checkmark.seal") { confirm() }.accessibilityIdentifier("confirmDiscount")
                    }
                }
            } header: {
                Text("How It Adds Up")
            }
            Section {
                LabeledContent("Category", value: purchase.category)
                LabeledContent("Pass Used", value: store.name(for: PassHolders.key(purchase.passHolder)))
                if !tier.isEmpty { LabeledContent("Pass Then", value: tier) }
                if !purchase.memo.isEmpty { LabeledContent("Note", value: purchase.memo) }
                if purchase.hasReceipt { Button("View Receipt", systemImage: "doc.text.image") { showsReceipt = true } }
            }
            if !purchase.isRefund, !purchase.isSavingOnly, purchase.category != SpendCategory.parking {
                Section { Button("Log a Refund", systemImage: "arrow.uturn.backward") { EntryActions.refund(purchase) } }
            }
            EntryButtons(key: RecordKeys.shared.key(purchase))
        }
        .canvasBackground()
        .navigationTitle(purchase.category)
        .editButton { isEditing = true }
        .sheet(isPresented: $isEditing) {
            EditSheet { done in
                if purchase.isSavingOnly { SavingLogView(editing: purchase, onDone: done) }
                else if purchase.category == SpendCategory.parking { ParkingLogView(editing: purchase, onDone: done) }
                else { PurchaseLogView(action: LogAction(category: purchase.category), editing: purchase, onDone: done) }
            }
        }
        .sheet(isPresented: $showsReceipt) { ReceiptView(data: purchase.receiptData) }
        .saveFailureAlert($saveFailure)
    }

    private var tier: String {
        let raw = purchase.passTierRaw.isEmpty
            ? store.book.pass(resort: purchase.resort, holder: PassHolders.key(purchase.passHolder), on: purchase.date)?.tierRaw ?? "" : purchase.passTierRaw
        return ParkGroup(rawValue: purchase.resort).map { PassDetails.tierName(raw, resort: $0) } ?? raw
    }

    private func original(_ entry: LedgerPurchase, _ discount: Decimal) -> Decimal {
        purchase.listAmount.map(Money.from) ?? entry.paid + discount
    }

    private func rateText(_ entry: LedgerPurchase, _ discount: Decimal) -> String? {
        guard discount != 0 else { return "None" }
        if let rate = purchase.discountRate, rate > 0 { return "\(Money.percent(Decimal(Int((rate * 1000).rounded())) / 1000)) off" }
        let rate = store.book.pass(resort: entry.resort, holder: entry.holder, on: entry.date)?.rate(for: entry.category) ?? 0
        return rate > 0 ? "\(Money.percent(rate)) off" : nil
    }

    @ViewBuilder
    private func extra(_ title: String, _ amount: Double) -> some View {
        if amount > 0 { FigureRow(title: title, value: Money.text(Money.from(amount))) }
    }

    private func confirm() {
        let before = PurchaseSnapshot(purchase), purchase = purchase, context = context
        var draft = PurchaseDraft(editing: purchase, legacyRate: store.legacyRate(for: purchase))
        draft.isConfirmed = true
        do {
            try ActivityLogger.updatePurchase(purchase, with: draft, in: context)
            LogCenter.shared.didSave("Discount confirmed", detail: purchase.title) {
                before.restore(purchase)
                try RecordSaving.save(context)
            }
        } catch {
            saveFailure = SaveFailure("This discount", error, hint: "It's still marked as estimated.") { confirm() }
        }
    }
}

private struct ReceiptView: View {
    let data: Data?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let data, let image = UIImage(data: data) {
                    ScrollView([.vertical, .horizontal]) { Image(uiImage: image).resizable().scaledToFit().containerRelativeFrame(.horizontal) }
                        .accessibilityLabel("Receipt photo")
                } else {
                    ContentUnavailableView("Receipt Unavailable", systemImage: "doc.text.image")
                }
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Ride

private struct RideEntryView: View {
    let ride: RideLog
    @State private var isEditing = false

    var body: some View {
        List {
            EntryHeader(title: ride.rideName, date: ride.riddenAt, detail: ride.parkName,
                        amount: ride.actualWaitMinutes.map { "\($0) min" } ?? ride.waitMinutes.map { "\($0) min" } ?? "–",
                        amountLabel: ride.actualWaitMinutes != nil ? "waited" : "posted wait")
            if let data = ride.photoData, let image = UIImage(data: data) {
                Section { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Ride photo") }
            }
            if !ride.notes.isEmpty { Section { LabeledContent("Note", value: ride.notes) } }
            EntryButtons(key: RecordKeys.shared.key(ride), canRepeat: false)
        }
        .canvasBackground()
        .navigationTitle("Ride")
        .editButton { isEditing = true }
        .sheet(isPresented: $isEditing) { EditSheet { RideEditForm(ride: ride, onDone: $0) } }
    }
}

private struct RideEditForm: View {
    let ride: RideLog
    let onDone: () -> Void
    @Environment(\.modelContext) private var context
    @State private var date: Date
    @State private var posted: Int
    @State private var waited: Int
    @State private var notes: String
    @State private var errorText: String?

    init(ride: RideLog, onDone: @escaping () -> Void) {
        self.ride = ride
        self.onDone = onDone
        _date = State(initialValue: ride.riddenAt)
        _posted = State(initialValue: ride.waitMinutes ?? 0)
        _waited = State(initialValue: ride.actualWaitMinutes ?? 0)
        _notes = State(initialValue: ride.notes)
    }

    var body: some View {
        Form {
            Section(ride.rideName) {
                DatePicker("When", selection: $date, in: ...Date.now)
                Stepper("Posted wait: \(posted == 0 ? "None" : "\(posted) min")", value: $posted, in: 0...300, step: 5)
                Stepper("You waited: \(waited == 0 ? "Not timed" : "\(waited) min")", value: $waited, in: 0...300)
                TextField("Note", text: $notes, axis: .vertical)
            }
            if let errorText { InlineNotice(text: errorText, kind: .error) }
        }
        .canvasBackground()
        .navigationTitle("Edit Ride")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) } }
    }

    private func save() {
        let before = (ride.riddenAt, ride.waitMinutes, ride.actualWaitMinutes, ride.notes), ride = ride, context = context
        func putBack() { (ride.riddenAt, ride.waitMinutes, ride.actualWaitMinutes, ride.notes) = before }
        ride.riddenAt = date
        ride.waitMinutes = posted > 0 || ride.waitMinutes == 0 ? posted : nil
        ride.actualWaitMinutes = waited > 0 ? waited : nil
        ride.notes = notes
        do {
            try RecordSaving.save(context)
            LogCenter.shared.didSave("Ride updated", detail: ride.rideName) { putBack(); try RecordSaving.save(context) }
            onDone()
        } catch {
            putBack()
            errorText = SaveFailure("This ride", error).message
        }
    }
}

// MARK: - Hotel stay

private struct HotelEntryView: View {
    let hotel: HotelStay
    @State private var showsHotel = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            EntryHeader(title: hotel.hotelName, date: hotel.checkIn ?? .now, detail: hotel.tier,
                        // No check-out date, no number of nights
                        amount: hotel.nightsStayed.map { "\($0)" } ?? "Hotel stay",
                        amountLabel: hotel.nightsStayed.map { $0 == 1 ? "night" : "nights" } ?? "")
            Section {
                if let out = hotel.checkOut { LabeledContent("Checked Out", value: out.formatted(date: .long, time: .omitted)) }
                if !hotel.notes.isEmpty { LabeledContent("Note", value: hotel.notes) }
                Button("Log What You Spent", systemImage: LogAction.hotel.symbol) {
                    LogCenter.shared.open(.hotel, prefill: LogPrefill(resort: hotel.resort, location: hotel.hotelName))
                }
                Button("Edit Dates, Ratings and Photos", systemImage: "pencil") { showsHotel = true }
            }
            Section {
                Button("Remove This Stay", systemImage: "trash", role: .destructive) {
                    EntryActions.delete(RecordKeys.shared.key(hotel), in: context)
                    dismiss()
                }
            }
        }
        .canvasBackground()
        .navigationTitle("Hotel Stay")
        .sheet(isPresented: $showsHotel) { HotelDetailView(hotel: hotel) }
    }
}

// MARK: - Reservation

private struct ReservationEntryView: View {
    let reservation: DiningReservation
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            EntryHeader(title: reservation.restaurantName, date: reservation.date, detail: ParkGroup(rawValue: reservation.resort)?.shortName ?? "",
                        amount: "\(reservation.partySize)", amountLabel: reservation.partySize == 1 ? "person" : "people")
            Section {
                if !reservation.confirmationNumber.isEmpty { LabeledContent("Confirmation", value: reservation.confirmationNumber).textSelection(.enabled) }
                if !reservation.notes.isEmpty { LabeledContent("Note", value: reservation.notes) }
                Button("Log What You Spent", systemImage: LogAction.dining.symbol) {
                    LogCenter.shared.open(.dining, prefill: LogPrefill(resort: reservation.resort, location: reservation.restaurantName, date: min(reservation.date, .now)))
                }
                NavigationLink(value: AppRoute.dining) { Label("All Dining", systemImage: "fork.knife") }
            }
            Section {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    EntryActions.delete(RecordKeys.shared.key(reservation), in: context)
                    dismiss()
                }
            }
        }
        .canvasBackground()
        .navigationTitle("Reservation")
    }
}
