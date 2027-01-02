import SwiftData
import SwiftUI

/// On the Bucket List, above the filters. Nothing at all when there's nothing to ask.
struct MealReminderCard: View {
    let restaurants: [BucketRestaurant]
    @Binding var open: MealReminder.Ask?
    @Query private var reservations: [DiningReservation]
    @Query private var purchases: [PurchaseLog]
    @Environment(AppState.self) private var appState
    private var reminders: MealReminders { .shared }

    init(resort: ParkGroup, restaurants: [BucketRestaurant], open: Binding<MealReminder.Ask?>) {
        self.restaurants = restaurants
        _open = open
        _reservations = Query(MealReminders.reservations(at: resort))
        _purchases = Query(MealReminders.purchases(at: resort))
    }

    var body: some View {
        let zone = appState.selectedResort.timeZone
        let meals = MealReminders.meals(reservations, purchases)
        let asks = meals.isEmpty ? [] : MealReminder.asks(meals, places: restaurants.map(MealReminder.Place.init), dismissed: reminders.dismissed,
                                                          now: .now, timeZone: zone)
        VStack(spacing: 0) {
            if !asks.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle("Did you eat here?")
                    // The rest follow as you answer
                    ForEach(asks.prefix(3)) { ask in
                        if ask.id != asks.first?.id { RowDivider() }
                        row(ask, timeZone: zone)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // No shadow: a list row cuts it off
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .padding(.bottom, 14)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("mealReminder")
            }
        }
    }

    private func row(_ ask: MealReminder.Ask, timeZone: TimeZone) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ask.place.name).type(17, .semibold).lineLimit(2)
                Text(MealReminder.why(ask.meal, now: .now, timeZone: timeZone)).type(14).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button { withAnimation(.snappy(duration: 0.25)) { reminders.dismiss(ask) } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("I didn’t eat at \(ask.place.name)")
            Button("Rate It") { open = ask }
                .buttonStyle(.smallGold)
                .accessibilityLabel("Rate \(ask.place.name)")
                .accessibilityIdentifier("rateMeal")
        }
    }
}

/// Opens the meal a notification is about, and its sheet. On the list itself: a row isn't there
/// while you're searching or have scrolled down.
struct MealLink: ViewModifier {
    let resort: ParkGroup
    let restaurants: [BucketRestaurant]
    @Binding var open: MealReminder.Ask?
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    private var router: DeepLinkRouter { .shared }

    func body(content: Content) -> some View {
        content
            .onChange(of: router.rateMeal, initial: true) { _, _ in follow() }
            .onChange(of: resort) { _, _ in follow() }
            // A cold start: the restaurants can arrive after the link
            .onChange(of: restaurants.isEmpty) { _, _ in follow() }
            .sheet(item: $open) { ask in
                if let restaurant = restaurants.first(where: { $0.id == ask.place.id }) {
                    RateMealSheet(ask: ask, restaurant: restaurant).environment(appState)
                }
            }
    }

    private func follow() {
        guard let key = router.rateMeal, MealReminder.resort(ofKey: key) == resort, !restaurants.isEmpty,
              let reservations = try? context.fetch(MealReminders.reservations(at: resort)),
              let purchases = try? context.fetch(MealReminders.purchases(at: resort)) else { return }
        // Already answered, or deleted? Then the list is all there is to show.
        router.rateMeal = nil
        open = MealReminder.everyMeal(MealReminders.meals(reservations, purchases), places: restaurants.map(MealReminder.Place.init),
                                      dismissed: MealReminders.shared.dismissed, now: .now, timeZone: resort.timeZone).first { $0.id == key }
    }
}

/// Stars for each of you, and the restaurant is ticked off.
struct RateMealSheet: View {
    let ask: MealReminder.Ask
    let restaurant: BucketRestaurant
    /// Halves are kept until someone taps a star
    @State private var one: Double
    @State private var two: Double
    @State private var notes: String
    @State private var showsMore = false
    @State private var savedPhotos: [Data] = []
    @State private var photos: [Data] = []
    @State private var isLoadingPhotos = false
    @State private var isAskingToClose = false
    @State private var saveFailure: SaveFailure?
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(ask: MealReminder.Ask, restaurant: BucketRestaurant) {
        self.ask = ask
        self.restaurant = restaurant
        _one = State(initialValue: restaurant.mattRating)
        _two = State(initialValue: restaurant.wifeRating)
        _notes = State(initialValue: restaurant.notes)
    }

    private var hasChanges: Bool {
        one != restaurant.mattRating || two != restaurant.wifeRating || notes != restaurant.notes || !photos.isEmpty || isLoadingPhotos
    }

    var body: some View {
        let hasChanges = hasChanges
        SheetPage(title: ask.place.name, subtitle: MealReminder.place(ask, now: .now, timeZone: appState.selectedResort.timeZone),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            BucketStarsCard(one: $one, two: $two)
            if showsMore {
                BucketPhotosCard(saved: savedPhotos, added: $photos, isLoading: $isLoadingPhotos)
                BucketNotesCard(notes: $notes, prompt: "What did you have?")
            } else {
                Button("Add a note or photo") { withAnimation(.snappy(duration: 0.25)) { showsMore = true } }.buttonStyle(BucketLinkStyle())
            }
        } footer: {
            Button(isLoadingPhotos ? "Adding Photos" : "Save and Tick Off", action: save)
                .buttonStyle(.wideGold)
                .disabled(isLoadingPhotos)
                .accessibilityIdentifier("saveMeal")
            Button("I didn’t eat there") { MealReminders.shared.dismiss(ask); dismiss() }.buttonStyle(BucketLinkStyle(isQuiet: true))
        }
        .onAppear { if savedPhotos.isEmpty { savedPhotos = restaurant.photoData } }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .presentationDetents(showsMore ? [.large] : [.height(470), .large])
    }

    private func save() {
        let before = (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes)
        let oldPhotos = photos.isEmpty ? [] : restaurant.photoData
        restaurant.isVisited = true
        restaurant.visitDate = ask.meal.date
        restaurant.mattRating = one
        restaurant.wifeRating = two
        restaurant.notes = notes
        if !photos.isEmpty { restaurant.photoData = oldPhotos + photos }
        do {
            try RecordSaving.save(context)
        } catch {
            // As it was, in case you give up. The sheet keeps what you entered.
            (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes) = before
            if !photos.isEmpty { restaurant.photoData = oldPhotos }
            saveFailure = SaveFailure("Your rating", error) { save() }
            return
        }
        MealReminders.shared.clearNotification(ask)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
