import SwiftUI
import SwiftData

/// A short sheet while you haven't eaten there; the date, stars, photos and notes once you have.
struct BucketRestaurantDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    let restaurant: BucketRestaurant

    @State private var isVisited: Bool
    @State private var visitDate: Date
    @State private var dateChanged = false
    /// Halves are kept until someone taps a star
    @State private var ratingOne: Double
    @State private var ratingTwo: Double
    @State private var notes: String
    @State private var savedPhotos: [Data] = []
    @State private var addedPhotos: [Data] = []
    @State private var isLoadingPhotos = false
    @State private var purchase: PocketDraft?
    @State private var isAskingToClose = false
    @State private var isAskingToRemove = false
    @State private var saveFailure: SaveFailure?

    init(restaurant: BucketRestaurant) {
        self.restaurant = restaurant
        _isVisited = State(initialValue: restaurant.isVisited)
        _visitDate = State(initialValue: restaurant.visitDate ?? .now)
        _ratingOne = State(initialValue: restaurant.mattRating)
        _ratingTwo = State(initialValue: restaurant.wifeRating)
        _notes = State(initialValue: restaurant.notes)
    }

    private var hasChanges: Bool {
        isVisited != restaurant.isVisited || dateChanged || isLoadingPhotos || !addedPhotos.isEmpty || notes != restaurant.notes
            || ratingOne != restaurant.mattRating || ratingTwo != restaurant.wifeRating
    }

    private var resort: ParkGroup? { restaurant.isClosed ? nil : ParkGroup(rawValue: restaurant.resort) }

    private var noticeRoom: CGFloat { (restaurant.isClosed ? 90 : 0) + (restaurant.countsTowardList ? 0 : 110) }

    var body: some View {
        let hasChanges = hasChanges
        SheetPage(title: restaurant.name, subtitle: BucketText.joined([restaurant.park, restaurant.category]),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            if restaurant.isClosed {
                InlineNotice(text: "This restaurant has closed for good. Your rating and notes are kept.", kind: .warning)
            }
            if !restaurant.countsTowardList {
                InlineNotice(text: "Carts, stands and Starbucks don't count toward your Bucket List. Anything you've saved here is kept.")
            }
            if isVisited { triedPage } else { Text("Not tried yet").type(17, .semibold) }
        } footer: {
            if isVisited {
                Button(isLoadingPhotos ? "Adding Photos" : "Save", action: save).buttonStyle(.wideGold).disabled(isLoadingPhotos)
            } else {
                Button("We Ate Here") { withAnimation(.snappy(duration: 0.25)) { isVisited = true } }.buttonStyle(.wideGold)
                if resort != nil { Button("Log a Purchase", action: logPurchase).buttonStyle(.wideWhite) }
            }
        }
        .onAppear { if savedPhotos.isEmpty { savedPhotos = restaurant.photoData } }
        .onChange(of: visitDate) { _, _ in dateChanged = true }
        .pocketDraftSheet(item: $purchase)
        .confirmationDialog("Remove the tick?", isPresented: $isAskingToRemove, titleVisibility: .visible) {
            Button("Remove Tick", role: .destructive, action: removeTick)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The date is cleared. Your stars, photos and notes are kept.")
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .bucketSheetSize(isDone: isVisited, title: restaurant.name, short: 300 + noticeRoom)
    }

    @ViewBuilder
    private var triedPage: some View {
        // Ticked long ago without a date? Then there isn't one until you pick it.
        let hasDate = dateChanged || restaurant.visitDate != nil || !restaurant.isVisited
        BucketDoneRow(title: "Tried") {
            DatePick(label: "Date", date: $visitDate, text: hasDate ? nil : "Add Date")
        }
        .cardStyle()
        BucketStarsCard(one: $ratingOne, two: $ratingTwo)
        BucketPhotosCard(saved: savedPhotos, added: $addedPhotos, isLoading: $isLoadingPhotos)
        BucketNotesCard(notes: $notes)
        HStack {
            if resort != nil { Button("Log a Purchase", action: logPurchase).buttonStyle(BucketLinkStyle()) }
            Spacer(minLength: 8)
            Button("Remove Tick") {
                // Not saved yet? Then there's nothing to take back.
                if restaurant.isVisited { isAskingToRemove = true } else { withAnimation(.snappy(duration: 0.25)) { isVisited = false } }
            }
            .buttonStyle(BucketLinkStyle(isQuiet: true))
            .disabled(isLoadingPhotos)
        }
    }

    private func logPurchase() {
        guard let resort else { return }
        purchase = .purchase(.at(restaurant, resort: resort))
    }

    private func save() {
        store(isVisited: true, date: dateChanged || !restaurant.isVisited ? visitDate : restaurant.visitDate) { save() }
    }

    private func removeTick() { store(isVisited: false, date: nil) { removeTick() } }

    private func store(isVisited: Bool, date: Date?, retry: @escaping @MainActor () -> Void) {
        let before = (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes)
        let photos = addedPhotos.isEmpty ? [] : restaurant.photoData
        restaurant.isVisited = isVisited
        restaurant.visitDate = date
        restaurant.mattRating = ratingOne
        restaurant.wifeRating = ratingTwo
        restaurant.notes = notes
        if !addedPhotos.isEmpty { restaurant.photoData = photos + addedPhotos }
        do {
            try RecordSaving.save(context)
            dismiss()
        } catch {
            // As it was, in case you give up. The sheet keeps what you entered.
            (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes) = before
            if !addedPhotos.isEmpty { restaurant.photoData = photos }
            saveFailure = SaveFailure("Your changes", error, retry: retry)
        }
    }
}

/// Stars for each of you
struct BucketStarsCard: View {
    @Binding var one: Double
    @Binding var two: Double
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 8) {
            StarRatingView(label: appState.raterOneLabel, rating: whole($one), exact: one)
            RowDivider()
            StarRatingView(label: appState.raterTwoLabel, rating: whole($two), exact: two)
        }
        .cardStyle()
    }

    private func whole(_ rating: Binding<Double>) -> Binding<Int> {
        Binding(get: { Int(rating.wrappedValue.rounded()) }, set: { rating.wrappedValue = Double($0) })
    }
}
