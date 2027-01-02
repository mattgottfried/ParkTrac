import SwiftUI
import SwiftData

/// Nightly rates while you haven't stayed there; the dates, stars, photos and notes once you have.
struct HotelDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let hotel: HotelStay

    @State private var isVisited: Bool
    @State private var checkIn: Date
    @State private var checkOut: Date
    @State private var datesChanged = false
    @State private var roomType: String
    @State private var ratingOne: Double
    @State private var ratingTwo: Double
    @State private var notes: String
    @State private var savedPhotos: [Data] = []
    @State private var addedPhotos: [Data] = []
    @State private var isLoadingPhotos = false
    @State private var purchase: PocketDraft?
    @State private var showsRates = false
    @State private var isAskingToClose = false
    @State private var isAskingToRemove = false
    @State private var saveFailure: SaveFailure?

    init(hotel: HotelStay) {
        self.hotel = hotel
        let first = hotel.checkIn ?? .now
        _isVisited = State(initialValue: hotel.isVisited)
        _checkIn = State(initialValue: first)
        _checkOut = State(initialValue: hotel.checkOut ?? Self.nextDay(first))
        _roomType = State(initialValue: hotel.roomType)
        _ratingOne = State(initialValue: Double(hotel.mattRating))
        _ratingTwo = State(initialValue: Double(hotel.wifeRating))
        _notes = State(initialValue: hotel.notes)
    }

    private static func nextDay(_ date: Date) -> Date { Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date }

    private var hasChanges: Bool {
        isVisited != hotel.isVisited || datesChanged || isLoadingPhotos || !addedPhotos.isEmpty || notes != hotel.notes
            || roomType != hotel.roomType || Int(ratingOne) != hotel.mattRating || Int(ratingTwo) != hotel.wifeRating
    }

    /// Dates on screen that are (or will be) saved
    private var keepsDates: Bool { datesChanged || !hotel.isVisited }

    private var nights: Int? {
        guard keepsDates || (hotel.checkIn != nil && hotel.checkOut != nil) else { return nil }
        return Calendar.current.dateComponents([.day], from: checkIn, to: checkOut).day
    }

    var body: some View {
        let hasChanges = hasChanges
        let name = HotelKind.fullName(hotel.hotelName)
        let subtitle = BucketText.joined([hotel.resort, hotel.tier])
        let rates = HotelMatch.resort(hotel.resort)
        SheetPage(title: name, subtitle: subtitle,
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }, spacing: isVisited ? 14 : 16) {
            if isVisited { stayedPage(hasRates: rates != nil) } else {
                Text("Not stayed yet").type(17, .semibold)
                if let rates { HotelAvailabilitySection(hotelName: hotel.hotelName, resort: rates) }
            }
        } footer: {
            if isVisited {
                Button(isLoadingPhotos ? "Adding Photos" : "Save", action: save).buttonStyle(.wideGold).disabled(isLoadingPhotos)
            } else {
                Button("We Stayed Here") { withAnimation(.snappy(duration: 0.25)) { isVisited = true } }.buttonStyle(.wideGold)
                if resort != nil { Button("Log Hotel Spending", action: logSpending).buttonStyle(.wideWhite) }
            }
        }
        .onAppear { if savedPhotos.isEmpty { savedPhotos = hotel.photoData } }
        .onChange(of: checkIn) { _, new in
            datesChanged = true
            if checkOut <= new { checkOut = Self.nextDay(new) }
        }
        .onChange(of: checkOut) { _, _ in datesChanged = true }
        .pocketDraftSheet(item: $purchase)
        .sheet(isPresented: $showsRates) {
            if let rates {
                SheetPage(title: name, subtitle: subtitle) { HotelAvailabilitySection(hotelName: hotel.hotelName, resort: rates) }
                    .presentationDetents([.fraction(0.75), .large])
            }
        }
        .confirmationDialog("Remove the tick?", isPresented: $isAskingToRemove, titleVisibility: .visible) {
            Button("Remove Tick", role: .destructive, action: removeTick)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The dates are cleared. Your stars, room type, photos and notes are kept.")
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .bucketSheetSize(isDone: isVisited, title: name, short: rates == nil ? 300 : 730)
    }

    private var resort: ParkGroup? { ParkGroup(rawValue: hotel.resort) }

    @ViewBuilder
    private func stayedPage(hasRates: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BucketDoneRow(title: "Stayed") {
                if let nights { Text(BucketText.nights(nights)).type(17, .bold, .rounded).monospacedDigit() }
            }
            RowDivider()
            HStack(alignment: .top) {
                day("Check in", $checkIn, range: .distantPast ... .distantFuture, isSet: keepsDates || hotel.checkIn != nil)
                Spacer(minLength: 8)
                day("Check out", $checkOut, range: checkIn ... .distantFuture, isSet: keepsDates || hotel.checkOut != nil)
            }
            RowDivider()
            HStack(spacing: 12) {
                Text("Room type").type(16).foregroundStyle(.secondary)
                TextField("Add one", text: $roomType).type(16).multilineTextAlignment(.trailing)
                    .frame(minHeight: 32)
                    .accessibilityLabel("Room type")
            }
        }
        .cardStyle()
        BucketStarsCard(one: $ratingOne, two: $ratingTwo)
        BucketPhotosCard(saved: savedPhotos, added: $addedPhotos, isLoading: $isLoadingPhotos)
        BucketNotesCard(notes: $notes)
        ViewThatFits(in: .horizontal) {
            HStack { links(hasRates: hasRates, isRow: true) }
            VStack(alignment: .leading, spacing: 0) { links(hasRates: hasRates, isRow: false) }
        }
    }

    private func day(_ title: String, _ date: Binding<Date>, range: ClosedRange<Date>, isSet: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).type(13.5).foregroundStyle(.secondary)
            DatePick(label: title, date: date, range: range, text: isSet ? nil : "Add Date").padding(.vertical, -6)
        }
    }

    @ViewBuilder
    private func links(hasRates: Bool, isRow: Bool) -> some View {
        if resort != nil { Button("Log Spending", action: logSpending).buttonStyle(BucketLinkStyle()) }
        if isRow { Spacer(minLength: 8) }
        if hasRates {
            Button("Nightly Rates") { showsRates = true }.buttonStyle(BucketLinkStyle())
            if isRow { Spacer(minLength: 8) }
        }
        Button("Remove Tick") {
            // Not saved yet? Then there's nothing to take back.
            if hotel.isVisited { isAskingToRemove = true } else { withAnimation(.snappy(duration: 0.25)) { isVisited = false } }
        }
        .buttonStyle(BucketLinkStyle(isQuiet: true))
        .disabled(isLoadingPhotos)
    }

    private func logSpending() {
        guard let resort else { return }
        purchase = .purchase(.at(hotel, resort: resort))
    }

    private func save() {
        store(isVisited: true, checkIn: keepsDates ? checkIn : hotel.checkIn, checkOut: keepsDates ? checkOut : hotel.checkOut) { save() }
    }

    private func removeTick() { store(isVisited: false, checkIn: nil, checkOut: nil) { removeTick() } }

    private func store(isVisited: Bool, checkIn: Date?, checkOut: Date?, retry: @escaping @MainActor () -> Void) {
        let stay = (hotel.isVisited, hotel.checkIn, hotel.checkOut, hotel.roomType)
        let words = (hotel.mattRating, hotel.wifeRating, hotel.notes)
        let photos = addedPhotos.isEmpty ? [] : hotel.photoData
        hotel.isVisited = isVisited
        hotel.checkIn = checkIn
        hotel.checkOut = checkOut
        hotel.roomType = roomType
        hotel.mattRating = Int(ratingOne)
        hotel.wifeRating = Int(ratingTwo)
        hotel.notes = notes
        // New photos join the saved ones, which are never encoded again
        if !addedPhotos.isEmpty { hotel.photoData = photos + addedPhotos }
        do {
            try RecordSaving.save(context)
            dismiss()
        } catch {
            // As it was, in case you give up. The sheet keeps what you entered.
            (hotel.isVisited, hotel.checkIn, hotel.checkOut, hotel.roomType) = stay
            (hotel.mattRating, hotel.wifeRating, hotel.notes) = words
            if !addedPhotos.isEmpty { hotel.photoData = photos }
            saveFailure = SaveFailure("Your changes", error, retry: retry)
        }
    }
}

/// Seven nights of availability and the lowest rate for two adults, from a chosen first night
/// (up to ~4 months out) — Parky's daily check of Disney's / Universal's booking sites.
struct HotelAvailabilitySection: View {
    let hotelName: String
    /// "wdw" or "uor"
    let resort: String
    @State private var from = Date.now
    @State private var nights: [HotelNight] = []
    @State private var loaded = false
    @State private var range = Date.now...Date.now.addingTimeInterval(118 * 86_400)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Nightly rates").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                DatePick(label: "First night", date: $from, range: range, text: "From \(from.formatted(Self.style.month(.abbreviated).day()))")
                    .environment(\.timeZone, EpicDay.timeZone)
                    .padding(.vertical, -8)
            }
            if nights.isEmpty {
                Text(loaded ? "No rates for this hotel right now." : "Checking rates").type(16).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(nights) { night in
                        if night.id != nights.first?.id { RowDivider() }
                        row(night)
                    }
                }
            }
            SmallPrint("Lowest rate for two adults, checked daily. Book on \(resort == "uor" ? "Universal's" : "Disney's") site.")
            Link(ParkyCredit.text, destination: ParkyCredit.url).type(13.5, .semibold).foregroundStyle(Theme.accentText)
        }
        .cardStyle()
        .task(id: EpicDay.key(from)) {
            loaded = false
            let found = HotelMatch.nights(for: hotelName, in: await ParkyClient.shared.hotels(resort: resort, date: EpicDay.key(from)))
            guard !Task.isCancelled else { return }
            nights = found
            loaded = true
        }
    }

    private func row(_ night: HotelNight) -> some View {
        HStack(spacing: 8) {
            Text(label(night.night)).type(16).layoutPriority(1)
            Spacer(minLength: 4)
            if night.available {
                if let left = night.roomsLeft, left <= 5 { Text("\(left) left").type(13.5, .semibold).foregroundStyle(Theme.loss).fixedSize() }
                if let room = night.roomType, !room.isEmpty { Text(room).type(13.5).foregroundStyle(.secondary).lineLimit(1) }
                Text(night.rate.map { $0.formatted(.currency(code: "USD").precision(.fractionLength(0))) } ?? "Available")
                    .type(17, .bold, .rounded).monospacedDigit().fixedSize()
                    .frame(minWidth: 46, alignment: .trailing)
            } else {
                Text("Sold Out").type(16, .semibold).foregroundStyle(Theme.loss)
            }
        }
        .frame(minHeight: 37)
        .accessibilityElement(children: .combine)
    }

    private static let style = Date.FormatStyle(timeZone: EpicDay.timeZone)
    private static let nightStyle = style.weekday(.abbreviated).month(.abbreviated).day()

    private func label(_ night: String) -> String { EpicDay.date(night).map { $0.formatted(Self.nightStyle) } ?? night }
}
