import PhotosUI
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
                    Text("Did you eat here?").font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                    // The rest follow as you answer
                    ForEach(asks.prefix(3)) { ask in
                        if ask.id != asks.first?.id { Divider() }
                        row(ask, timeZone: zone)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, 12)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("mealReminder")
            }
        }
    }

    private func row(_ ask: MealReminder.Ask, timeZone: TimeZone) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ask.place.name).font(.body.weight(.semibold)).lineLimit(2)
                Text(MealReminder.why(ask.meal, now: .now, timeZone: timeZone)).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button { withAnimation(.snappy(duration: 0.25)) { reminders.dismiss(ask) } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("I didn’t eat at \(ask.place.name)")
            Button { open = ask } label: {
                Text("Rate It").font(.subheadline.weight(.bold)).foregroundStyle(WaitsPalette.onGold)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.gold, in: Capsule())
            }
            .accessibilityLabel("Rate \(ask.place.name)")
            .accessibilityIdentifier("rateMeal")
        }
        .buttonStyle(.plain)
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
    @State private var one: Int
    @State private var two: Int
    @State private var notes: String
    @State private var showsMore = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var photos: [Data] = []
    @State private var isLoadingPhotos = false
    @State private var saveFailure: SaveFailure?
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(ask: MealReminder.Ask, restaurant: BucketRestaurant) {
        self.ask = ask
        self.restaurant = restaurant
        _one = State(initialValue: Int(restaurant.mattRating.rounded()))
        _two = State(initialValue: Int(restaurant.wifeRating.rounded()))
        _notes = State(initialValue: restaurant.notes)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ask.place.name).font(Theme.display(26)).accessibilityAddTraits(.isHeader)
                    Text(MealReminder.place(ask, now: .now, timeZone: appState.selectedResort.timeZone)).foregroundStyle(.secondary)
                }
                VStack(spacing: 18) {
                    StarRatingView(label: appState.raterOneLabel, rating: $one)
                    Divider()
                    StarRatingView(label: appState.raterTwoLabel, rating: $two)
                }
                .cardStyle()
                if showsMore {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("What did you have?", text: $notes, axis: .vertical).lineLimit(2...5)
                        Divider()
                        PhotosPicker(selection: $picked, matching: .images) {
                            Label(photos.isEmpty ? "Add photos" : "\(photos.count) photo\(photos.count == 1 ? "" : "s") added", systemImage: "photo.badge.plus")
                                .frame(minHeight: 30)
                        }
                    }
                    .cardStyle()
                } else {
                    Button { withAnimation(.snappy(duration: 0.25)) { showsMore = true } } label: {
                        Text("Add a note or photo").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                Button(action: save) {
                    Text(isLoadingPhotos ? "Adding Photos" : "Save and Tick Off").font(.headline).foregroundStyle(WaitsPalette.onGold)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Theme.gold, in: Capsule())
                }
                .disabled(isLoadingPhotos)
                .accessibilityIdentifier("saveMeal")
                Button { MealReminders.shared.dismiss(ask); dismiss() } label: {
                    Text("I didn’t eat there").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .background(Theme.canvas)
        }
        .task(id: picked) { await load() }
        .saveFailureAlert($saveFailure)
        .presentationDetents(showsMore ? [.large] : [.height(470), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.canvas)
    }

    private func load() async {
        isLoadingPhotos = !picked.isEmpty
        var loaded: [Data] = []
        for item in picked {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                  let small = image.jpegData(compressionQuality: 0.7) else { continue }
            loaded.append(small)
        }
        guard !Task.isCancelled else { return }
        photos = loaded
        isLoadingPhotos = false
    }

    private func save() {
        let before = (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes, restaurant.photoData)
        restaurant.isVisited = true
        restaurant.visitDate = ask.meal.date
        // Keep half stars nobody touched
        if one != Int(restaurant.mattRating.rounded()) { restaurant.mattRating = Double(one) }
        if two != Int(restaurant.wifeRating.rounded()) { restaurant.wifeRating = Double(two) }
        restaurant.notes = notes
        if !photos.isEmpty { restaurant.photoData = before.5 + photos }
        do {
            try RecordSaving.save(context)
        } catch {
            // As it was, in case you give up. The sheet keeps what you entered.
            (restaurant.isVisited, restaurant.visitDate, restaurant.mattRating, restaurant.wifeRating, restaurant.notes) = (before.0, before.1, before.2, before.3, before.4)
            if !photos.isEmpty { restaurant.photoData = before.5 }
            saveFailure = SaveFailure("Your rating", error) { save() }
            return
        }
        MealReminders.shared.clearNotification(ask)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
