import SwiftUI

/// Trip countdown and pre-trip checklist. Reached from Stats and
/// from the countdown card in My Day. Syncs to both phones through iCloud.
struct TripPlannerView: View {
    @Environment(AppState.self) private var appState
    @State private var trips = TripService.shared

    @State private var newItem = ""
    @State private var showDeleteConfirm = false
    @FocusState private var addFocused: Bool

    var body: some View {
        List {
            if let trip = trips.trip {
                hero(trip).onPage()
                links(trip)
                details(trip)
                checklist(trip)
            } else {
                EmptyStateCard(title: "No trip planned",
                               detail: "Add your trip for a countdown, a checklist you can both tick off, and prices by day.",
                               symbol: "airplane", action: (label: "Plan Orlando Trip", run: startOrlandoTrip))
                    .onPage()
            }
        }
        .cardList()
        .scrollDismissesKeyboard(.interactively)
        .pageTitle("Trip Planner") {
            if trips.trip != nil {
                Menu {
                    Button("Delete Trip", systemImage: "trash", role: .destructive) { showDeleteConfirm = true }
                } label: {
                    RoundButtonLabel("ellipsis")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("tripMore")
            }
        }
        .confirmationDialog("Delete this trip?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Trip", role: .destructive) { trips.save(nil) }
        } message: {
            Text("Removes the dates and checklist from both phones.")
        }
    }

    // MARK: Countdown

    private func hero(_ trip: Trip) -> some View {
        let status = TripCountdown.status(start: trip.startDate, end: trip.endDate)
        return HeroPanel {
            Text(trip.name).type(15, .semibold).foregroundStyle(Theme.gold)
            switch status {
            case .upcoming(let days) where days == 1:
                big("Tomorrow", "")
            case .upcoming(let days):
                big("\(days) days", "to go")
            case .during(let day, let total):
                big("Day \(day)", "of \(total)")
                ThinBar(fraction: Double(day) / Double(max(total, 1)), fill: Theme.gold, track: .white.opacity(0.2))
            case .over:
                big("Trip complete", "")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func big(_ figure: String, _ rest: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(figure).type(42, .bold, .rounded).monospacedDigit()
            if !rest.isEmpty { Text(rest).type(20).opacity(0.75) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    // MARK: Pages

    private func links(_ trip: Trip) -> some View {
        Section {
            NavigationLink { VacationCalendarView(trip: trip) } label: {
                CardRow(symbol: "calendar", title: "Vacation Calendar", detail: "What's planned each day") { EmptyView() }
            }
            if !ParkyParks.parks(for: appState.selectedResort).isEmpty {
                NavigationLink { PassPriceCalendarView(trip: trip) } label: {
                    CardRow(symbol: "bolt.fill", title: "\(appState.selectedResort.returnPassNames.section) Prices",
                            detail: "Each park, each day left") { EmptyView() }
                }
            }
        }
        .listRowBackground(Theme.card)
    }

    // MARK: Details

    private func details(_ trip: Trip) -> some View {
        Section {
            Text("Trip details").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                .listRowSeparator(.hidden, edges: .all)
            HStack(spacing: 12) {
                Text("Name").type(16)
                TextField("Trip name", text: binding(\.name, trip))
                    .type(16, .semibold)
                    .foregroundStyle(Theme.accentText)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
            }
            HStack(spacing: 8) {
                Text("Dates").type(16)
                Spacer(minLength: 4)
                DatePick(label: "Starts", date: startDate(trip), text: dayText(trip.startDate))
                Text("to").type(15).foregroundStyle(.secondary)
                DatePick(label: "Ends", date: binding(\.endDate, trip), range: trip.startDate ... .distantFuture, text: dayText(trip.endDate))
            }
            WrappingRow {
                ForEach(ParkGroup.allCases) { resort in
                    let isOn = trip.resorts.contains(resort)
                    ChoiceChip(title: resort.tabName, isSelected: isOn) {
                        trips.update { $0.setResort(resort, included: !isOn) }
                    }
                    // A trip always has at least one resort
                    .disabled(trip.resorts == [resort])
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Theme.card)
    }

    private func dayText(_ day: Date) -> String { day.formatted(.dateTime.month(.abbreviated).day()) }

    /// Starting after the trip ends moves the end along
    private func startDate(_ fallback: Trip) -> Binding<Date> {
        Binding(
            get: { (trips.trip ?? fallback).startDate },
            set: { day in trips.update { $0.startDate = day; $0.endDate = max($0.endDate, day) } }
        )
    }

    // MARK: Checklist

    /// What's left first, then what's done
    private func checklist(_ trip: Trip) -> some View {
        let left = trip.checklist.filter { !$0.isDone }
        let done = trip.checklist.filter(\.isDone)
        return Section {
            HStack(alignment: .firstTextBaseline) {
                Text("Before we go").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer()
                if !trip.checklist.isEmpty {
                    Text("\(done.count) of \(trip.checklist.count) done").type(15, .semibold).foregroundStyle(.secondary)
                }
            }
            .listRowSeparator(.hidden, edges: .top)
            ForEach(left) { checkRow($0) }
                .onDelete { remove($0, from: left) }
                .onMove { from, to in reorder(left, from, to) { $0 + done } }
            addRow
            ForEach(done) { checkRow($0) }
                .onDelete { remove($0, from: done) }
                .onMove { from, to in reorder(done, from, to) { left + $0 } }
        } footer: {
            Text("Shared with your other devices on the same iCloud account. Swipe to delete, hold and drag to reorder.")
                .type(13.5)
        }
        .listRowBackground(Theme.card)
    }

    private func checkRow(_ item: Trip.ChecklistItem) -> some View {
        Button {
            withAnimation {
                trips.update { t in
                    if let i = t.checklist.firstIndex(where: { $0.id == item.id }) { t.checklist[i].isDone.toggle() }
                }
            }
        } label: {
            HStack(spacing: 12) {
                TickMark(isOn: item.isDone)
                Text(item.title).type(16, .medium)
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                    .strikethrough(item.isDone)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
    }

    private var addRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus").type(17, .bold).foregroundStyle(Theme.accentText).frame(width: 26).accessibilityHidden(true)
            TextField("Add item", text: $newItem, prompt: Text("Add Something").foregroundStyle(Theme.accentText))
                .type(16, .semibold)
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(addItem)
            if !newItem.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Add", action: addItem).type(16, .semibold).buttonStyle(TextButtonStyle())
            }
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .onTapGesture { addFocused = true }
    }

    private func remove(_ offsets: IndexSet, from items: [Trip.ChecklistItem]) {
        let ids = Set(offsets.map { items[$0].id })
        trips.update { $0.checklist.removeAll { ids.contains($0.id) } }
    }

    private func reorder(_ items: [Trip.ChecklistItem], _ from: IndexSet, _ to: Int, whole: ([Trip.ChecklistItem]) -> [Trip.ChecklistItem]) {
        var moved = items
        moved.move(fromOffsets: from, toOffset: to)
        trips.update { $0.checklist = whole(moved) }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<Trip, T>, _ fallback: Trip) -> Binding<T> {
        Binding(
            get: { (trips.trip ?? fallback)[keyPath: keyPath] },
            set: { value in trips.update { $0[keyPath: keyPath] = value } }
        )
    }

    private func addItem() {
        let title = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        trips.update { $0.checklist.append(.init(title: title)) }
        newItem = ""
        addFocused = true
    }

    private func startOrlandoTrip() {
        // Placeholder dates a week out — adjust them above
        let start = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let end = Calendar.current.date(byAdding: .day, value: 4, to: start) ?? start
        trips.save(Trip(name: "Orlando", startDate: start, endDate: end,
                        resortsRaw: Trip.defaultResorts.map(\.rawValue), checklist: []))
    }
}
