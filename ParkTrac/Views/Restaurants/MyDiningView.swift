import SwiftUI
import SwiftData

/// Which side of My Dining a reservation is on (pure).
enum DiningSchedule {
    /// A mobile order is dated when it was placed, so it's still coming up until its pickup time passes.
    static func isComingUp(date: Date, isCompleted: Bool, isMobileOrder: Bool, pickupWindowEnd: Date?, now: Date = .now) -> Bool {
        guard !isCompleted else { return false }
        return (isMobileOrder ? max(pickupWindowEnd ?? date, date) : date) >= now
    }
}

extension DiningReservation {
    func isComingUp(now: Date = .now) -> Bool {
        DiningSchedule.isComingUp(date: date, isCompleted: isCompleted, isMobileOrder: isMobileOrder, pickupWindowEnd: pickupWindowEnd, now: now)
    }

    /// When you need to be there
    fileprivate var dueDate: Date { isMobileOrder ? pickupWindowEnd ?? date : date }
}

struct MyDiningView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \BucketRestaurant.name) private var all: [BucketRestaurant]
    @Query(sort: \DiningReservation.date) private var allReservations: [DiningReservation]

    @State private var showAddReservation = false
    @State private var showsPast = false
    @State private var showsTried = false
    /// Moves on while the page is open, for the pickup countdown
    @State private var now = Date.now

    private static let pastShown = 2

    var body: some View {
        let resort = appState.selectedResort.rawValue
        let mine = allReservations.filter { $0.resort == resort && !UndoDeleteCenter.shared.isHidden($0) }
        let upcoming = mine.filter { $0.isComingUp(now: now) }.sorted { $0.dueDate < $1.dueDate }
        let past = mine.filter { !$0.isComingUp(now: now) }.sorted { $0.date > $1.date }
        let recent = Array(past.prefix(Self.pastShown))
        let counted = all.filter { $0.resort == resort && $0.countsTowardList }
        let tried = VisitedCount.of(counted, isVisited: \.isVisited)

        List {
            Section {
                CardTitle("Coming up").listRowSeparator(.hidden)
                if upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No reservations coming up.").type(15).foregroundStyle(.secondary)
                        Button("Add a Reservation") { showAddReservation = true }.buttonStyle(.smallGold)
                    }
                    .padding(.bottom, 6)
                } else {
                    ForEach(upcoming) { ReservationRow(reservation: $0, now: now, isUpcoming: true) }
                        .onDelete { delete(upcoming, at: $0) }
                }
            }

            if !past.isEmpty {
                Section {
                    CardTitle(title: "Past") {
                        if past.count > recent.count {
                            Button("See All \(past.count)") { showsPast = true }.accessibilityIdentifier("allPastDining")
                        }
                    }
                    .listRowSeparator(.hidden)
                    ForEach(recent) { ReservationRow(reservation: $0, now: now, isUpcoming: false) }
                        .onDelete { delete(recent, at: $0) }
                }
            }

            Section {
                CardTitle(title: "Restaurants tried") {
                    Button("Open Bucket List") { DeepLinkRouter.shared.open(.bucketList) }
                }
                .listRowSeparator(.hidden)
                Button { showsTried = true } label: { triedCount(tried) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows them by rating")
            }
        }
        .cardList()
        .pageTitle("My Dining") {
            Button { showAddReservation = true } label: { RoundButtonLabel("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add reservation")
        }
        .navigationDestination(isPresented: $showsPast) { PastReservationsListView(resort: resort) }
        .navigationDestination(isPresented: $showsTried) { TriedRestaurantsView(resort: resort) }
        .sheet(isPresented: $showAddReservation) {
            AddReservationSheet(resort: resort).presentationDetents([.large])
        }
        .task {
            while !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: allReservations.count) { now = .now }
    }

    private func triedCount(_ count: VisitedCount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(count.visited)").type(26, .bold, .rounded).monospacedDigit()
                Text("of \(count.total)").type(16).foregroundStyle(.secondary)
                Spacer()
                RowChevron()
            }
            ThinBar(fraction: count.total > 0 ? Double(count.visited) / Double(count.total) : 0)
        }
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func delete(_ list: [DiningReservation], at offsets: IndexSet) {
        deleteReservations(offsets.map { list[$0] }, in: context)
    }
}

@MainActor private func deleteReservations(_ doomed: [DiningReservation], in context: ModelContext) {
    let message = doomed.count == 1 ? "Reservation deleted" : "\(doomed.count) reservations deleted"
    UndoDeleteCenter.shared.delete(doomed, message: message, in: context) {
        LiveActivityManager.syncDiningActivity(context: context)
    }
}

// MARK: - All past reservations

private struct PastReservationsListView: View {
    let resort: String
    @Query(sort: \DiningReservation.date, order: .reverse) private var allReservations: [DiningReservation]
    @Environment(\.modelContext) private var context
    @State private var editMode = EditMode.inactive

    var body: some View {
        let past = allReservations.filter { $0.resort == resort && !$0.isComingUp() && !UndoDeleteCenter.shared.isHidden($0) }
        let isEditing = editMode.isEditing
        List {
            if past.isEmpty {
                Text("No past reservations.").type(15).foregroundStyle(.secondary)
            }
            ForEach(past) { ReservationRow(reservation: $0, now: .now, isUpcoming: false) }
                .onDelete { offsets in deleteReservations(offsets.map { past[$0] }, in: context) }
        }
        .cardList()
        .environment(\.editMode, $editMode)
        .pageTitle("Past Reservations") {
            Button { withAnimation { editMode = isEditing ? .inactive : .active } } label: {
                RoundButtonLabel(isEditing ? "checkmark" : "pencil", isOn: isEditing)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isEditing ? "Done" : "Edit")
        }
    }
}

// MARK: - Reservation row

private struct ReservationRow: View {
    let reservation: DiningReservation
    let now: Date
    let isUpcoming: Bool
    @State private var logDraft: PocketDraft?
    @State private var copied = false

    /// Only while the window's still open: a mobile order past pickup just shows its time like any other row.
    private var minutesLeft: Int? {
        guard reservation.isMobileOrder, let end = reservation.pickupWindowEnd else { return nil }
        return MobileOrderCountdown.minutesRemaining(windowEnd: end, now: now)
    }

    private var when: String {
        let date = reservation.date
        let calendar = Calendar.current
        let isNear = calendar.isDateInToday(date) || calendar.isDateInYesterday(date) || calendar.isDateInTomorrow(date)
        let day = isNear || isUpcoming ? LookBackWords.day(date, now: now) : date.formatted(.dateTime.month(.abbreviated).day().year())
        return "\(day) at \(LookBackWords.time(date))"
    }

    private var detail: String {
        if isUpcoming, reservation.isMobileOrder, let end = reservation.pickupWindowEnd {
            let day = Calendar.current.isDate(end, inSameDayAs: now) ? "" : "\(LookBackWords.day(end, now: now)) at "
            return "Mobile order, pick up by \(day)\(LookBackWords.time(end))"
        }
        return when + (reservation.isMobileOrder ? ", mobile order" : ", party of \(reservation.partySize)")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if isUpcoming { SoftIcon(symbol: reservation.isMobileOrder ? "bag.fill" : "fork.knife") }
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(reservation.restaurantName).type(17, .semibold).lineLimit(2)
                    Text(detail).type(14).foregroundStyle(.secondary)
                }
                if isUpcoming, let minutesLeft { countdown(minutesLeft) }
                if !reservation.confirmationNumber.isEmpty { confirmation }
                if !reservation.notes.isEmpty {
                    Text(reservation.notes).type(14).foregroundStyle(.secondary).lineLimit(2)
                }
                if reservation.date <= now, let resort = ParkGroup(rawValue: reservation.resort) {
                    Button { logDraft = .purchase(.at(reservation, resort: resort)) } label: {
                        Text("Log Cost").type(15, .semibold).foregroundStyle(Theme.accentText).tallTouch()
                    }
                    .buttonStyle(.borderless)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .pocketDraftSheet(item: $logDraft)
    }

    private func countdown(_ minutes: Int) -> some View {
        let end = reservation.pickupWindowEnd ?? now
        let total = end.timeIntervalSince(reservation.date)
        let gone = total > 0 ? max(0, now.timeIntervalSince(reservation.date)) / total : 0
        let color = minutes <= 10 ? Theme.loss : Theme.accentText
        return HStack(spacing: 10) {
            ThinBar(fraction: gone, fill: minutes <= 10 ? Theme.loss : Theme.accent)
            Text("\(minutes) min left").type(15, .bold, .rounded).monospacedDigit().foregroundStyle(color).fixedSize()
        }
    }

    private var confirmation: some View {
        Button {
            UIPasteboard.general.string = reservation.confirmationNumber
            copied = true
        } label: {
            HStack(spacing: 7) {
                Text("Confirmation \(reservation.confirmationNumber)").type(14).foregroundStyle(.secondary)
                Image(systemName: copied ? "checkmark" : "doc.on.doc").type(13, .semibold).foregroundStyle(Theme.accentText)
            }
            .tallTouch()
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Confirmation \(reservation.confirmationNumber)")
        .accessibilityHint(copied ? "Copied" : "Copies the number")
    }
}

private extension View {
    /// A finger-sized target without making the row taller
    func tallTouch() -> some View { padding(.vertical, 12).contentShape(Rectangle()).padding(.vertical, -12) }
}

// MARK: - Restaurants tried, by rating

struct TriedRestaurantsView: View {
    let resort: String
    @Query(sort: \BucketRestaurant.name) private var all: [BucketRestaurant]
    @State private var selected: BucketRestaurant?

    var body: some View {
        let tried = all.filter { $0.isVisited && $0.resort == resort }.sorted(byKey: { $0.averageRating ?? 0 }, >)
        LookBackPage(title: "Restaurants Tried") {
            if tried.isEmpty {
                LookBackEmpty(symbol: "fork.knife", title: "None tried yet", detail: "Mark a restaurant as tried on your Bucket List and it shows here.",
                              button: "Open Bucket List") { DeepLinkRouter.shared.open(.bucketList) }
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(tried) { restaurant in
                        Button { selected = restaurant } label: { row(restaurant) }.buttonStyle(.plain)
                        if restaurant.persistentModelID != tried.last?.persistentModelID { RowDivider(inset: 54) }
                    }
                }
                .cardStyle()
            }
        }
        .sheet(item: $selected) { BucketRestaurantDetailView(restaurant: $0) }
    }

    private func row(_ restaurant: BucketRestaurant) -> some View {
        HStack(spacing: 14) {
            Group {
                if let rating = restaurant.averageRating {
                    Text(String(format: "%.1f", rating)).type(20, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.accentText)
                } else {
                    TickMark(isOn: true)
                }
            }
            .frame(width: 40)
            CardRow(title: restaurant.name, detail: "\(restaurant.park), \(restaurant.category)")
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Add a reservation

struct AddReservationSheet: View {
    let resort: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var restaurantName = ""
    @State private var restaurantPark = ""
    @State private var isAPEligible = true
    @State private var showLocationPicker = false
    @State private var date = Date()
    @State private var partySize = 2
    @State private var confirmationNumber = ""
    @State private var notes = ""
    @State private var isMobileOrder = false
    @State private var pickupWindowEnd = Date().addingTimeInterval(30 * 60)
    @State private var saveFailure: SaveFailure?

    private var subtitle: String {
        let app: String
        switch ParkGroup(rawValue: resort) {
        case .universal: app = "Universal app"
        case .seaworld:  app = "SeaWorld app"
        case .disney, nil: app = "Disney app"
        }
        return "\(isMobileOrder ? "Order" : "Book") it in the \(app) first, then keep it here"
    }

    private var name: String { restaurantName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        SheetPage(title: "Add a Reservation", subtitle: subtitle) {
            CapsulePicker(choices: [(value: false, title: "Table"), (value: true, title: "Mobile Order")], selection: $isMobileOrder.animation())

            Button { showLocationPicker = true } label: {
                CardRow(symbol: isMobileOrder ? "bag.fill" : "fork.knife", title: name.isEmpty ? "Choose a restaurant" : name, detail: restaurantPark)
            }
            .buttonStyle(.plain)
            .cardStyle()

            VStack(spacing: 8) {
                if isMobileOrder {
                    pick("Order placed") { DatePick(label: "Order placed", date: $date, parts: [.date, .hourAndMinute], text: dayAndTime(date)) }
                    RowDivider()
                    pick("Pick up by") { DatePick(label: "Pick up by", date: $pickupWindowEnd, parts: [.date, .hourAndMinute], text: dayAndTime(pickupWindowEnd)) }
                } else {
                    pick("Day") { DatePick(label: "Day", date: $date, text: shortDay(date)) }
                    RowDivider()
                    pick("Time") { DatePick(label: "Time", date: $date, parts: .hourAndMinute) }
                    RowDivider()
                    pick("Party") { RoundStepper(label: "Party", value: $partySize, range: 1...20) }
                }
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 6) {
                TextField("Confirmation number, if you have one", text: $confirmationNumber)
                    .keyboardType(.asciiCapable)
                    .autocorrectionDisabled()
                    .fieldBox()
                if !confirmationNumber.isEmpty { SmallPrint("Confirmation number, if you have one").padding(.leading, 4) }
            }
            TextField("Notes or special requests", text: $notes, axis: .vertical)
                .lineLimit(1...5)
                .padding(.vertical, 14)
                .fieldBox()
        } footer: {
            Button("Save") { save() }
                .buttonStyle(.wideGold)
                .disabled(name.isEmpty)
        }
        .sheet(isPresented: $showLocationPicker) {
            LocationPickerView(
                resort: resort,
                category: "Food",
                selectedPark: $restaurantPark,
                selectedLocation: $restaurantName,
                isAPEligible: $isAPEligible
            )
            .presentationDetents([.large])
        }
        .saveFailureAlert($saveFailure)
    }

    private func pick(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).type(17)
            Spacer(minLength: 8)
            control()
        }
        .frame(minHeight: 44)
    }

    private func shortDay(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func dayAndTime(_ date: Date) -> String {
        let time = LookBackWords.time(date)
        return Calendar.current.isDateInToday(date) ? time : "\(shortDay(date)), \(time)"
    }

    private func save() {
        let res = DiningReservation(
            restaurantName: name,
            resort: resort,
            date: date,
            partySize: partySize,
            confirmationNumber: confirmationNumber.trimmingCharacters(in: .whitespaces),
            notes: notes.trimmingCharacters(in: .whitespaces),
            isMobileOrder: isMobileOrder,
            pickupWindowEnd: isMobileOrder ? pickupWindowEnd : nil
        )
        do {
            try context.insertAndSave(res)
        } catch {
            saveFailure = SaveFailure("Your reservation", error) { save() }
            return
        }
        LiveActivityManager.syncDiningActivity(context: context)
        MealReminders.shared.askPermission()
        dismiss()
    }
}
