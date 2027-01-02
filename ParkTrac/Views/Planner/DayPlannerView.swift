import SwiftUI
import SwiftData

/// The sheets My Day opens
enum DaySheet: String, Identifiable {
    case add, ropeDrop, guests, planner, tipBoard, watches, buses
    var id: String { rawValue }
}

/// My Day: what's next, the list you made, and the days ahead. Its rows and the running plan are in
/// `Passholder/Day`; a later day's own page is `FutureDayView`.
struct DayPlannerView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @AppStorage(BusTimes.hotelKey) private var busHotel = ""
    @Environment(WaitTimesViewModel.self) private var waitTimesVM

    @Query(sort: \PlanItem.sortOrder) private var allItems: [PlanItem]
    /// Newest first, so today's are at the front and the rest needn't be read
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var rideLogs: [RideLog]
    @State private var sheet: DaySheet?
    @State private var showRecap = false
    @State private var showTrip = false
    @State private var restReminderDismissed = false
    @State private var showEndPlan = false
    @State private var editMode: EditMode = .inactive
    @State private var walkedMeters: Double?
    /// Siri's "plan my day" request, passed to the Smart Planner once
    @State private var plannerRequest: String?
    /// Smart Planner opened for a future day (Coming up, Plan a Future Day)
    @State private var plannerDay: Date?

    /// True when pushed onto another NavigationStack — skips wrapping in our own.
    private let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var resort: String { appState.selectedResort.rawValue }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    // MARK: Page

    private var content: some View {
        // Read the saved plan and today's rides once per redraw, not at each place they're used
        let group = appState.selectedResort
        let saved = MyDayItems(allItems, resort: resort, today: today)
        let rides = todaysRides
        let plan = ItineraryService.shared.active(for: group)
        return List {
            Section { dateLine.onPage() }
            notices(rides)
            if let plan {
                Section { DayNextStop(resort: group, plan: plan).onPage() }
            } else {
                planCard
            }
            returnPasses(saved.passes)
            if let plan {
                DayRestOfToday(resort: group, plan: plan, sheet: $sheet, asksToEnd: $showEndPlan)
                DayShortWaits(resort: group)
                todaySection(rides)
                // The plan has its own credit for live waits; the buses are Parky's too
                if showsBuses && waitTimesVM.parkyParkIds.isEmpty { Section { DayCredit().onPage() } }
                yourList(saved)
                comingUp(saved.futureDays)
            } else {
                yourList(saved)
                comingUp(saved.futureDays)
                todaySection(rides)
                // With a plan running, the credit is under the plan
                if showsBuses || !waitTimesVM.parkyParkIds.isEmpty { Section { DayCredit().onPage() } }
            }
        }
        .environment(\.editMode, $editMode)
        // A pass leaves the list when marked Done (swipe or button)
        .sensoryFeedback(.success, trigger: saved.passes.count) { old, new in new < old }
        .cardList()
        .pageTitle("My Day") {
            Button { sheet = .add } label: { RoundButtonLabel("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add to plan")
            moreMenu(canReorder: saved.items.count > 1)
        }
        .navigationDestination(isPresented: $showRecap) { DayRecapView(date: .now, resort: appState.selectedResort) }
        .navigationDestination(isPresented: $showTrip) { TripPlannerView() }
        .sheet(item: $sheet, onDismiss: { plannerRequest = nil; plannerDay = nil }) { sheetContent($0) }
        // Siri / thrilltrack://planner
        .onChange(of: DeepLinkRouter.shared.showSmartPlanner, initial: true) { _, show in
            guard show else { return }
            plannerRequest = DeepLinkRouter.shared.plannerRequest
            DeepLinkRouter.shared.plannerRequest = nil
            DeepLinkRouter.shared.showSmartPlanner = false
            sheet = .planner
        }
        .confirmationDialog("End today's plan?", isPresented: $showEndPlan, titleVisibility: .visible) {
            Button("End Plan", role: .destructive) { ItineraryService.shared.end() }
        }
        // Keep the live plan fresh when My Day opens (Wait Times re-plans on every refresh)
        .task {
            ItineraryService.shared.replan(viewModel: waitTimesVM, resort: appState.selectedResort,
                                           location: nil, context: context)
        }
        // Live walking distance, re-polled while My Day is open (cancelled automatically when it closes)
        .task {
            while !Task.isCancelled {
                walkedMeters = await StepCounter.steps(on: .now)?.meters
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    private var showsBuses: Bool { appState.selectedResort == .disney && !busHotel.isEmpty }

    private func moreMenu(canReorder: Bool) -> some View {
        Menu {
            Button { sheet = .planner } label: { Label("Smart Planner", systemImage: "wand.and.stars") }
            Button { sheet = .ropeDrop } label: { Label("Rope Drop Plan", systemImage: "sunrise.fill") }
            Button { showRecap = true } label: { Label("Today's Recap", systemImage: "sparkles.rectangle.stack") }
            if canReorder || editMode == .active {
                Button { toggleReorder() } label: {
                    Label(editMode == .active ? "Done Reordering" : "Reorder Your List", systemImage: "arrow.up.arrow.down")
                }
            }
        } label: { RoundButtonLabel("ellipsis") }
            .accessibilityLabel("More")
    }

    private func toggleReorder() {
        withAnimation { editMode = editMode == .active ? .inactive : .active }
    }

    @ViewBuilder private func sheetContent(_ sheet: DaySheet) -> some View {
        switch sheet {
        case .add:      AddPlanItemView(resort: resort)
        case .ropeDrop: RopeDropPlanView()
        case .guests:   GuestPickerSheet()
        case .planner:  SmartPlannerView(initialRequest: plannerRequest, initialDay: plannerDay)
        case .tipBoard: TipBoardView()
        case .watches:  DayWatchesSheet(resort: appState.selectedResort)
        case .buses:    DayBusesSheet(hotel: busHotel)
        }
    }

    // MARK: Top

    /// "Saturday, January 2", and which day of the trip it is
    private var dateLine: some View {
        HStack(spacing: 8) {
            Text(DayWords.longDay(.now)).type(16).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let trip = tripText {
                Button { showTrip = true } label: {
                    HStack(spacing: 5) {
                        Text(trip).type(15, .semibold).multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right").type(12, .bold).accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.accentText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the Trip Planner")
            }
        }
    }

    private var tripText: String? {
        guard let trip = TripService.shared.trip, let countdown = TripService.shared.countdown else { return nil }
        if case .during(let day, let total) = countdown { return "\(trip.name), day \(day) of \(total)" }
        return countdown.text(tripName: trip.name)
    }

    /// Epic Universe today, and the nudge to take a break
    @ViewBuilder private func notices(_ rides: [RideLog]) -> some View {
        if appState.selectedResort == .universal, let epic = EpicReservationService.shared.reservation(on: EpicDay.key(.now)) {
            Section {
                CardRow(symbol: "ticket.fill", tint: .purple, title: "Epic Universe reservation today", detail: DayWords.names(epic.memberNames)) { EmptyView() }
                    .accessibilityElement(children: .combine)
                    .dayRow()
            }
        }
        if shouldShowRestReminder(rides) {
            Section {
                HStack(spacing: 12) {
                    SoftIcon(symbol: "figure.cooldown")
                    Text(restReminderText).type(15).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Dismiss") { dismissRestReminder() }.type(15, .semibold).buttonStyle(TextButtonStyle())
                }
                .dayRow(top: 8, bottom: 8)
            }
        }
    }

    private var planCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle("Plan today")
                Text("Pick your rides. ThrillTrack puts them in order around waits, meals and shows.")
                    .type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Plan My Day") { sheet = .planner }.buttonStyle(.wideGold)
            }
            .dayRow(top: 16, bottom: 16)
        }
    }

    // MARK: Return times

    @ViewBuilder private func returnPasses(_ passes: [PlanItem]) -> some View {
        if !passes.isEmpty {
            Section {
                ForEach(passes) { pass in
                    DayReturnRow(pass: pass, passName: appState.selectedResort.returnPassNames.section) { finish(pass) }
                        .dayRow()
                        .swipeActions {
                            Button { finish(pass) } label: { Label("Done", systemImage: "checkmark") }.tint(.green)
                        }
                }
            }
        }
    }

    private func finish(_ pass: PlanItem) {
        pass.isDone = true
        context.saveOrReport("Your return time")
        LiveActivityManager.endReturnTime()
    }

    // MARK: Your list

    @ViewBuilder private func yourList(_ saved: MyDayItems) -> some View {
        if saved.items.isEmpty {
            if saved.passes.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle("Your list")
                        Text("Nothing here yet. Add rides, shows or dining and tick them off as you go.")
                            .type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Add to My Day") { sheet = .add }.buttonStyle(.smallQuiet)
                    }
                    .dayRow(top: 14, bottom: 14)
                }
            }
        } else {
            let waits = liveWaits(saved.items)
            Section {
                CardTitle(title: "Your list") {
                    if saved.items.count > 1 || editMode == .active {
                        Button(editMode == .active ? "Done" : "Reorder") { toggleReorder() }
                    }
                }
                .dayTitleRow()
                ForEach(saved.items) { item in
                    DayListRow(item: item, liveWait: item.rideId.flatMap { waits[$0] })
                        .dayRow()
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                UndoDeleteCenter.shared.delete([item], message: "Deleted \u{201C}\(item.title)\u{201D}", in: context)
                            }
                        }
                }
                .onMove { from, to in movePlanItems(saved.items, from: from, to: to) }
            }
        }
    }

    private func liveWaits(_ items: [PlanItem]) -> [String: Int] {
        let wanted = Set(items.compactMap(\.rideId))
        var waits: [String: Int] = [:]
        for ride in waitTimesVM.allRides where wanted.contains(ride.id) { waits[ride.id] = ride.waitMinutes }
        return waits
    }

    private func movePlanItems(_ items: [PlanItem], from: IndexSet, to: Int) {
        var reordered = items
        reordered.move(fromOffsets: from, toOffset: to)
        for (i, item) in reordered.enumerated() { item.sortOrder = i }
        context.saveOrReport("Your new order")
    }

    // MARK: Coming up

    private struct ComingDay: Identifiable {
        let day: Date
        var plan: DayItinerary?
        var count = 0
        var id: Date { day }

        var detail: String {
            guard let plan else { return "\(DayWords.count(count, "thing")) planned" }
            var text = "Plan saved, \(DayWords.count(plan.rides.count, "ride"))"
            if !plan.shows.isEmpty { text += " and \(DayWords.count(plan.shows.count, "show"))" }
            return count > 0 ? text + ", plus \(count) more" : text
        }
    }

    /// Plans saved for later days at this resort, and days with things added by hand
    private func comingDays(_ futureItems: [(day: Date, count: Int)]) -> [ComingDay] {
        let today = today, calendar = Calendar.current
        var days: [Date: ComingDay] = [:]
        for plan in ItineraryService.shared.upcoming where plan.resortRaw == resort && plan.day >= today {
            let day = calendar.startOfDay(for: plan.day)
            days[day, default: ComingDay(day: day)].plan = plan
        }
        for entry in futureItems { days[entry.day, default: ComingDay(day: entry.day)].count = entry.count }
        return days.values.sorted { $0.day < $1.day }
    }

    private func comingUp(_ futureItems: [(day: Date, count: Int)]) -> some View {
        let days = comingDays(futureItems)
        return Section {
            CardTitle(title: "Coming up") {
                Button("Plan a Future Day") {
                    plannerDay = Calendar.current.date(byAdding: .day, value: 1, to: today)
                    sheet = .planner
                }
            }
            .dayTitleRow()
            if days.isEmpty { Text("Nothing planned for later days.").type(15).foregroundStyle(.secondary).dayRow(bottom: 12) }
            ForEach(days) { entry in
                NavigationLink {
                    FutureDayView(day: entry.day, resort: resort)
                } label: {
                    CardRow(symbol: entry.plan == nil ? "calendar" : "checkmark", tint: entry.plan == nil ? Theme.accentText : Theme.gain,
                            title: dayName(entry.day), detail: entry.detail) { EmptyView() }
                }
                .dayRow()
                .swipeActions(edge: .trailing) {
                    if let plan = entry.plan {
                        Button("Delete Plan", role: .destructive) { ItineraryService.shared.removeUpcoming(plan) }
                    }
                }
            }
        }
    }

    private func dayName(_ day: Date) -> String {
        let calendar = Calendar.current
        return calendar.isDateInToday(day) || calendar.isDateInTomorrow(day) ? FutureDay.title(day) : DayWords.longDay(day)
    }

    // MARK: Today so far, watches, guests, car, buses

    private func todaySection(_ rides: [RideLog]) -> some View {
        let group = appState.selectedResort
        let timer = appState.activeTimerStart
        let minutes = StandingTime.minutes(today: rides.map { (posted: $0.waitMinutes, actual: $0.actualWaitMinutes) }, activeTimerStart: nil)
        let walked = walkedText
        let watching = watchedRides(group)
        return Section {
            if !rides.isEmpty || minutes > 0 || timer != nil || walked != nil {
                Button { showRecap = true } label: {
                    DaySoFarRow(rides: rides.count, minutesInLine: minutes, timer: timer, walked: walked)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens today's recap")
                .dayRow()
            }
            if !rides.isEmpty { DayRecordRow(logs: rideLogs, resort: resort, today: today) }
            OnThisDayRow(logs: rideLogs, resort: resort, today: today)
            if !watching.isEmpty {
                Button { sheet = .watches } label: {
                    CardRow(symbol: "bell.fill", title: "Watching \(DayWords.count(watching.count, "ride"))", detail: watching.joined(separator: ", "))
                }
                .buttonStyle(.plain)
                .dayRow()
            }
            guestsRow
            carRow(group)
            if showsBuses {
                Button { sheet = .buses } label: { DayBusesRow(hotel: busHotel) }
                    .buttonStyle(.plain)
                    .dayRow()
            }
        }
    }

    private func watchedRides(_ group: ParkGroup) -> [String] {
        var names: [String: String] = [:]
        var order: [String] = []
        func add(_ id: String, _ name: String) {
            if names[id] == nil { order.append(id) }
            names[id] = name
        }
        for watch in LightningLaneWatchService.shared.watches where watch.isToday && watch.resort == group { add(watch.rideId, watch.rideName) }
        for watch in ReopenWatchService.shared.watches where watch.isToday && watch.resortRaw == group.rawValue { add(watch.rideId, watch.rideName) }
        return order.compactMap { names[$0] }
    }

    private var guestsRow: some View {
        let party = appState.namedPartyMembers, guests = appState.todayGuestNames
        return Button { sheet = .guests } label: {
            if guests.isEmpty {
                CardRow(symbol: "person.2.fill", title: "Add Guests",
                        detail: party.isEmpty ? "Who's coming today" : "\(DayWords.names(party)) \(party.count == 1 ? "is" : "are") already in")
            } else {
                CardRow(symbol: "person.2.fill", title: DayWords.names(party + guests), detail: "Who's coming today")
            }
        }
        .buttonStyle(.plain)
        .dayRow()
    }

    /// Car locator (the sheet lives in ContentView)
    private func carRow(_ group: ParkGroup) -> some View {
        let spot = ParkingService.shared.spot(for: group)
        return Button { DeepLinkRouter.shared.open(.parking) } label: {
            if let spot {
                CardRow(symbol: "car.fill", title: "Your car", detail: carText(spot))
            } else {
                CardRow(symbol: "car.fill", title: "Save Parking Spot", detail: "So you can find your car later")
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(spot == nil ? "" : "Shows your car on a map with walking directions")
        .dayRow()
    }

    private func carText(_ spot: ParkingSpot) -> String {
        let text = spot.summary.isEmpty ? spot.title : spot.summary
        return text.replacingOccurrences(of: " · Row ", with: ", row ").replacingOccurrences(of: " · Level ", with: ", level ")
            .replacingOccurrences(of: " · ", with: ", ")
    }

    private var walkedText: String? {
        guard let walkedMeters, walkedMeters > 0 else { return nil }
        let text = Measurement(value: walkedMeters, unit: UnitLength.meters).formatted(.measurement(width: .wide, usage: .road))
        return "\(text) walked"
    }

    // MARK: Today's rides and the rest reminder

    private static func todayKey() -> String { WaitTimesViewModel.dayString(.now, in: .current) }

    private var isHotRightNow: Bool {
        let currentHour = Calendar.current.component(.hour, from: .now)
        return HeatForecastService.shared.hotHours(for: appState.selectedResort).contains(currentHour)
    }

    /// Today's logged rides at this resort, oldest first
    private var todaysRides: [RideLog] {
        let calendar = Calendar.current
        let today = today
        let resort = resort
        return rideLogs.prefix { $0.riddenAt >= today }
            .filter { calendar.isDateInToday($0.riddenAt) && $0.resort == resort }
            .reversed()
    }

    private func shouldShowRestReminder(_ rides: [RideLog]) -> Bool {
        guard !restReminderDismissed,
              UserDefaults.standard.string(forKey: "restReminderDismissedDay") != Self.todayKey() else { return false }
        return RestReminder.shouldNudge(todaysRideTimes: rides.map(\.riddenAt), isHot: isHotRightNow)
    }

    private var restReminderText: String {
        isHotRightNow
            ? "It's hot out and you've been riding back to back. Grab some water or sit down for a bit."
            : "You've been riding back to back. Maybe grab some water or sit down for a bit."
    }

    private func dismissRestReminder() {
        restReminderDismissed = true
        UserDefaults.standard.set(Self.todayKey(), forKey: "restReminderDismissedDay")
    }
}

// MARK: - Saved items

/// One resort's My Day items, sorted in one pass into what the screen shows.
@MainActor
private struct MyDayItems {
    /// Today's open return passes, soonest first
    private(set) var passes: [PlanItem] = []
    /// Everything else today
    private(set) var items: [PlanItem] = []
    /// Future days with items (added by hand or as a fixed list from the planner)
    let futureDays: [(day: Date, count: Int)]

    init(_ all: [PlanItem], resort: String, today: Date) {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        var future: [Date: Int] = [:]
        for item in all {
            let date = item.date
            guard date >= today, item.resort == resort, !UndoDeleteCenter.shared.isHidden(item) else { continue }
            if date >= tomorrow {
                future[calendar.startOfDay(for: date), default: 0] += 1
            } else if item.kind != "ll" {
                items.append(item)
            } else if !item.isDone {
                passes.append(item)
            }
        }
        passes.sort { ($0.llReturnStart ?? .distantFuture) < ($1.llReturnStart ?? .distantFuture) }
        futureDays = future.map { (day: $0.key, count: $0.value) }.sorted { $0.day < $1.day }
    }
}

// MARK: - Today so far

/// "2 rides so far", with the time in line and the distance walked. Ticks while a wait is being timed.
private struct DaySoFarRow: View {
    let rides: Int
    let minutesInLine: Int
    let timer: Date?
    let walked: String?

    var body: some View {
        if let timer {
            TimelineView(.periodic(from: .now, by: 30)) { clock in
                row(minutesInLine + max(0, Int(clock.date.timeIntervalSince(timer) / 60)))
            }
        } else {
            row(minutesInLine)
        }
    }

    private func row(_ minutes: Int) -> some View {
        let line = minutes > 0 ? "\(DayWords.duration(minutes)) in line" : nil
        let parts = [line, walked].compactMap { $0 }
        return CardRow(symbol: "flag.checkered", title: rides == 0 ? "No rides yet" : "\(DayWords.count(rides, "ride")) so far",
                       detail: parts.joined(separator: ", "))
    }
}

// These read your whole ride history, so they're their own views: only a new ride log or a new day
// makes them go through every ride again, not each redraw of My Day.

/// A callback to a past visit on this same date, a nice thing to notice on a repeat trip.
private struct OnThisDayRow: View {
    let logs: [RideLog]
    let resort: String
    let today: Date

    var body: some View {
        if let memory = OnThisDayMemories.find(logs: logs, resort: resort, today: today) {
            CardRow(symbol: "clock.arrow.circlepath", title: memory.yearsAgo == 1 ? "One year ago today" : "\(memory.yearsAgo) years ago today",
                    detail: text(memory)) { EmptyView() }
                .accessibilityElement(children: .combine)
                .dayRow()
        }
    }

    private func text(_ memory: OnThisDayMemory) -> String {
        var text = DayWords.count(memory.rideCount, "ride")
        if let park = memory.parks.first, memory.parks.count == 1 { text += " at \(ParkLine.name(park))" }
        if let again = memory.repeatRide { text += ", including \(again.name) \(again.count == 2 ? "twice" : "\(again.count) times")" }
        return text
    }
}

/// Today's ride count beats every other day ever logged at this resort.
private struct DayRecordRow: View {
    let logs: [RideLog]
    let resort: String
    let today: Date

    private var isNewRecord: Bool {
        let calendar = Calendar.current
        var ridesPerDay: [Date: Int] = [:]
        for log in logs where log.resort == resort {
            ridesPerDay[calendar.startOfDay(for: log.riddenAt), default: 0] += 1
        }
        let todayCount = ridesPerDay.removeValue(forKey: today) ?? 0
        return RideDayRecord.isNewRecord(todayCount: todayCount, pastDayCounts: Array(ridesPerDay.values))
    }

    var body: some View {
        if isNewRecord {
            CardRow(symbol: "trophy.fill", title: "New personal best", detail: "The most rides you've logged in a day") { EmptyView() }
                .accessibilityElement(children: .combine)
                .dayRow()
        }
    }
}

// MARK: - A row of your list

private struct DayListRow: View {
    let item: PlanItem
    let liveWait: Int?

    @Environment(\.modelContext) private var context

    private func toggleDone() {
        let wasDone = item.isDone
        if !wasDone && item.kind == "aap" {
            // Using an AAP/DAS return means you actually rode it — log it like Rode It! would.
            do {
                try withAnimation { try ReturnTimeLogger.markAccessPassUsed(item, context: context) }
            } catch {
                SaveFailureCenter.shared.report(SaveFailure(item.title, error, hint: "") { toggleDone() })
            }
        } else {
            withAnimation { item.isDone.toggle() }
            context.saveOrReport("Your plan")
        }
        if item.isDone && (item.kind == "ll" || item.kind == "aap") {
            LiveActivityManager.endReturnTime()
        }
    }

    /// "1:15 PM, Magic Kingdom", "Ride, Magic Kingdom"
    private var detail: String {
        let what = item.scheduledTime.map { DayWords.time($0) } ?? DayWords.name(kind: item.kind)
        let park = ParkLine.name(item.parkName)
        return park.isEmpty ? what : "\(what), \(park)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { toggleDone() } label: {
                TickMark(isOn: item.isDone).frame(minWidth: 26, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isDone ? "Mark \(item.title) not done" : "Mark \(item.title) done")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).type(16, .semibold).strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary).lineLimit(2)
                Text(detail).type(13.5).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let liveWait, !item.isDone { WaitSquare(minutes: liveWait, size: 42) }
        }
        .frame(minHeight: 46)
        .sensoryFeedback(.success, trigger: item.isDone) { _, done in done }
    }
}

// MARK: - A return time

private struct DayReturnRow: View {
    let pass: PlanItem
    let passName: String
    let finish: () -> Void

    private var window: String {
        guard let start = pass.llReturnStart else { return passName }
        guard let end = pass.llReturnEnd, end != .distantFuture else { return "\(passName), after \(DayWords.time(start))" }
        let from = DayWords.time(start), to = DayWords.time(end)
        // "5:30 to 6:30 PM", but "11:30 AM to 12:30 PM"
        let sameHalf = from.suffix(2) == to.suffix(2) && from.hasSuffix("M")
        return "\(passName), \(sameHalf ? String(from.dropLast(3)) : from) to \(to)"
    }

    private func minutesLeft(_ now: Date) -> Int? {
        guard let end = pass.llReturnEnd, end != .distantFuture else { return nil }
        return Int((end.timeIntervalSince(now) / 60).rounded(.down))
    }

    private func color(_ minutes: Int?) -> Color {
        guard let minutes else { return Theme.accentText }
        return minutes < 0 ? .gray : minutes < 15 ? Theme.loss : minutes < 30 ? .orange : Theme.accentText
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { clock in
            let left = minutesLeft(clock.date)
            CardRow(symbol: "bolt.fill", tint: color(left), title: pass.title, detail: window) {
                VStack(alignment: .trailing, spacing: 0) {
                    Button("Done", action: finish).type(16, .semibold).buttonStyle(TextButtonStyle())
                    // Far-off times read from the window itself
                    if let left, left < 120 {
                        Text(left < 0 ? "Expired" : "Closes in \(DayWords.duration(left))").type(13, .bold).monospacedDigit()
                            .foregroundStyle(color(left)).lineLimit(1).fixedSize()
                    }
                }
            }
        }
    }
}
