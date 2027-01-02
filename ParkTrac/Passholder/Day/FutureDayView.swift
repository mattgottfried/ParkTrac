import SwiftUI
import SwiftData

/// One day's page: what you added by hand, its dining reservations, and its saved plan.
struct FutureDayView: View {
    let day: Date
    let resort: String

    @Environment(\.modelContext) private var context
    @Query private var allItems: [PlanItem]
    @Query private var allDining: [DiningReservation]
    @State private var showAdd = false
    @State private var asksToRemovePlan = false

    init(day: Date, resort: String) {
        self.day = day
        self.resort = resort
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        _allItems = Query(filter: #Predicate<PlanItem> { $0.date >= start && $0.date < end && $0.resort == resort }, sort: \.sortOrder)
        _allDining = Query(filter: #Predicate<DiningReservation> { $0.date >= start && $0.date < end && $0.resort == resort }, sort: \.date)
    }

    private struct Timed: Identifiable {
        let id: PersistentIdentifier
        let time: Date
        let title: String
        let detail: String
        let kind: String
        /// nil = a dining reservation, which is changed in Dining
        let item: PlanItem?
    }

    /// The saved plan for this day, or the one running today
    private var plan: DayItinerary? {
        let calendar = Calendar.current
        if let saved = ItineraryService.shared.upcoming.first(where: { $0.resortRaw == resort && calendar.isDate($0.day, inSameDayAs: day) }) { return saved }
        guard let running = ItineraryService.shared.itinerary, running.resortRaw == resort, calendar.isDate(running.day, inSameDayAs: day) else { return nil }
        return running
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) || calendar.isDateInTomorrow(day) { return FutureDay.title(day) }
        return day.formatted(.dateTime.weekday(.wide))
    }

    private func timed(_ items: [PlanItem]) -> [Timed] {
        var rows: [Timed] = []
        for item in items {
            guard let time = item.scheduledTime ?? item.llReturnStart else { continue }
            let park = ParkLine.name(item.parkName)
            rows.append(Timed(id: item.persistentModelID, time: time, title: item.title,
                              detail: park.isEmpty ? DayWords.name(kind: item.kind) : park, kind: item.kind, item: item))
        }
        for meal in allDining where !UndoDeleteCenter.shared.isHidden(meal) {
            let what = meal.isMobileOrder ? "Mobile order" : "Dining reservation, party of \(meal.partySize)"
            rows.append(Timed(id: meal.persistentModelID, time: meal.date, title: meal.restaurantName, detail: what, kind: "dining", item: nil))
        }
        return rows.sorted { $0.time < $1.time }
    }

    var body: some View {
        let items = allItems.filter { !UndoDeleteCenter.shared.isHidden($0) }
        let timed = timed(items)
        let anytime = items.filter { $0.scheduledTime == nil && $0.llReturnStart == nil }
        let plan = plan
        let isEmpty = timed.isEmpty && anytime.isEmpty && plan == nil
        List {
            Section {
                Text(DayWords.longDay(day)).type(16).foregroundStyle(.secondary).onPage()
            }
            if isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        CardTitle("Nothing planned")
                        Text("Add rides, shows or dining for this day.").type(16).foregroundStyle(.secondary)
                    }
                    .dayRow(top: 14, bottom: 14)
                }
            }
            if !timed.isEmpty {
                Section {
                    ForEach(timed) { row in
                        DayTimeRow(time: DayWords.time(row.time), title: row.title, detail: row.detail) { DayKindSymbol(kind: row.kind) }
                            .dayRow()
                            .swipeActions(edge: .trailing) {
                                if let item = row.item { Button("Delete", role: .destructive) { delete(item) } }
                            }
                    }
                }
            }
            if let plan { planSection(plan) }
            if !anytime.isEmpty {
                Section {
                    CardTitle("Anytime").dayTitleRow()
                    ForEach(anytime) { item in
                        let park = ParkLine.name(item.parkName)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).type(16, .semibold)
                                Text(park.isEmpty ? DayWords.name(kind: item.kind) : park).type(13.5).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            DayKindSymbol(kind: item.kind)
                        }
                        .frame(minHeight: 46)
                        .accessibilityElement(children: .combine)
                        .dayRow()
                        .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { delete(item) } }
                    }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    if !items.isEmpty { SmallPrint("Swipe a row to remove it." + (allDining.isEmpty ? "" : " Change a reservation in Dining.")) }
                    Button("Add to This Day") { showAdd = true }.buttonStyle(.wideGold)
                }
                .padding(.horizontal, 8).padding(.vertical, 6).onPage()
            }
        }
        .cardList()
        .pageTitle(title)
        .sheet(isPresented: $showAdd) { AddPlanItemView(resort: resort, day: day) }
        .confirmationDialog("Remove this plan?", isPresented: $asksToRemovePlan, titleVisibility: .visible) {
            Button("Remove Plan", role: .destructive) { if let plan { ItineraryService.shared.removeUpcoming(plan) } }
        }
    }

    private func delete(_ item: PlanItem) {
        context.delete(item)
        context.saveOrReport("Your deletion")
    }

    // MARK: The saved plan

    private struct PlanRow: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let kind: String
    }

    private func planRows(_ plan: DayItinerary) -> [PlanRow] {
        var rows: [PlanRow] = []
        func add(_ title: String, _ detail: String, _ kind: String) { rows.append(PlanRow(id: rows.count, title: title, detail: detail, kind: kind)) }
        let done = Set(plan.doneIds), skipped = Set(plan.skippedIds)
        for ride in plan.rides where done.contains(ride.id) { add(ride.name, "Ride, done", "ride") }
        for ride in plan.remainingRides { add(ride.name, "Ride", "ride") }
        for ride in plan.rides where skipped.contains(ride.id) && !done.contains(ride.id) { add(ride.name, "Ride, skipped", "ride") }
        for show in plan.shows { add(show.name, "Show", "show") }
        for extra in plan.extras { add(extra.title, "\(DayWords.time(extra.start)), \(DayWords.duration(extra.minutes))", extra.kind) }
        return rows
    }

    private func planSection(_ plan: DayItinerary) -> some View {
        let isRunning = Calendar.current.isDateInToday(plan.day) && ItineraryService.shared.itinerary == plan
        return Section {
            CardTitle(title: isRunning ? "Today's plan" : "Saved plan") {
                if !isRunning { Button("Remove") { asksToRemovePlan = true }.accessibilityLabel("Remove plan") }
            }
            .dayTitleRow()
            if let summary = plan.aiSummary {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accentText)
                    Text(summary).fixedSize(horizontal: false, vertical: true)
                }
                .type(14.5).dayRow()
            }
            ForEach(planRows(plan)) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).type(16, .semibold)
                        Text(row.detail).type(13.5).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    DayKindSymbol(kind: row.kind)
                }
                .frame(minHeight: 46)
                .accessibilityElement(children: .combine)
                .dayRow()
            }
            SmallPrint(isRunning ? "My Day has the times, from live waits." : "On the day it starts by itself in My Day, with times from live waits.").dayRow(top: 8, bottom: 12)
        }
    }
}
