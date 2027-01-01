import SwiftUI
import SwiftData

struct DayPlannerView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @AppStorage(BusTimes.hotelKey) private var busHotel = ""
    @Environment(WaitTimesViewModel.self) private var waitTimesVM

    @Query(sort: \PlanItem.sortOrder) private var allItems: [PlanItem]
    /// Newest first, so today's are at the front and the rest needn't be read
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var rideLogs: [RideLog]
    @State private var showAddSheet = false
    @State private var showRecap = false
    @State private var showRopeDrop = false
    @State private var showGuestPicker = false
    @State private var showSmartPlanner = false
    @State private var showTipBoard = false
    @State private var restReminderDismissed = false
    @State private var showEndPlan = false
    @State private var walkedMeters: Double?
    /// Siri's "plan my day" request, passed to the Smart Planner once
    @State private var plannerRequest: String?
    /// Smart Planner opened for a future day (Coming Up → Plan a Future Day)
    @State private var plannerDay: Date?
    @State private var crowdHistory = CrowdHistoryService.shared

    /// True when pushed onto another NavigationStack (e.g. from Stats) — skips wrapping in our own.
    private let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    /// Plans saved for future days at this resort
    private var upcomingPlans: [DayItinerary] {
        ItineraryService.shared.upcoming.filter { $0.resortRaw == resort && $0.day >= today }
    }

    /// Plans and items for days ahead, plus a way to plan one
    private func comingUpSection(_ futureItemDays: [(day: Date, count: Int)]) -> some View {
        let upcomingPlans = upcomingPlans
        return Section {
            ForEach(upcomingPlans, id: \.day) { plan in
                VStack(alignment: .leading, spacing: 3) {
                    Label(FutureDay.title(plan.day), systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                    Text(upcomingSummary(plan))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", role: .destructive) { ItineraryService.shared.removeUpcoming(plan) }
                }
            }
            ForEach(futureItemDays, id: \.day) { entry in
                NavigationLink {
                    FutureDayView(day: entry.day, resort: resort)
                } label: {
                    HStack {
                        Label(FutureDay.title(entry.day), systemImage: "calendar")
                        Spacer()
                        Text("\(entry.count) item\(entry.count == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button {
                plannerDay = Calendar.current.date(byAdding: .day, value: 1, to: today)
                showSmartPlanner = true
            } label: {
                Label("Plan a Future Day", systemImage: "calendar.badge.plus")
            }
        } header: {
            Text("Coming Up")
        } footer: {
            if !upcomingPlans.isEmpty {
                Text("A saved plan becomes Next Up on its day and re-plans from live waits.")
            }
        }
    }

    /// "8 rides · 2 shows · starts at park open"
    private func upcomingSummary(_ plan: DayItinerary) -> String {
        var parts = ["\(plan.rides.count) ride\(plan.rides.count == 1 ? "" : "s")"]
        if !plan.shows.isEmpty { parts.append("\(plan.shows.count) show\(plan.shows.count == 1 ? "" : "s")") }
        parts.append(plan.aiSummary == nil ? "Smart plan" : "Planned with Apple Intelligence")
        return parts.joined(separator: " · ")
    }
    private var resort: String { appState.selectedResort.rawValue }

    private func liveWait(for item: PlanItem) -> Int? {
        guard let rideId = item.rideId, !rideId.isEmpty else { return nil }
        return waitTimesVM.allRides.first(where: { $0.id == rideId })?.waitMinutes
    }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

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
            ? "It's hot out and you've been riding back to back — grab water or sit down for a bit."
            : "That's 4 rides back to back — maybe grab water or sit down for a bit."
    }

    private func dismissRestReminder() {
        restReminderDismissed = true
        UserDefaults.standard.set(Self.todayKey(), forKey: "restReminderDismissedDay")
    }

    /// Only shown once there's something to report — a quiet morning with no rides yet stays silent.
    private func standingTimeText(_ timedRides: [(posted: Int?, actual: Int?)]) -> String? {
        let minutes = StandingTime.minutes(today: timedRides, activeTimerStart: appState.activeTimerStart)
        guard minutes > 0 else { return nil }
        let text = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
        return "You've stood in line \(text) today"
    }

    /// Live running total from the pedometer, alongside standing time — only shown once there's
    /// something to report (same spirit as `standingTimeText`).
    private var walkedDistanceText: String? {
        guard let walkedMeters, walkedMeters > 0 else { return nil }
        let text = Measurement(value: walkedMeters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        return "You've walked ~\(text) today"
    }

    /// Free time between two consecutive live-plan stops, with a nearby short-wait ride suggested
    /// to fill it — reuses `PlanGapFinder`, same as the Smart Planner's own result list.
    @ViewBuilder
    private func liveGapRow(after stop: PlannedStop, before next: PlannedStop, plannedStops: [PlannedStop]) -> some View {
        let gap = PlanGapFinder.Gap(start: stop.end, end: next.start)
        if gap.minutes >= PlanGapFinder.minGapMinutes {
            let plannedIds = Set(plannedStops.compactMap(\.rideId))
            let candidates = waitTimesVM.allRides
                .filter { $0.isOperating && !plannedIds.contains($0.id) }
                .compactMap { ride -> (name: String, waitMinutes: Int)? in
                    ride.waitMinutes.map { (ride.name, $0) }
                }
            let suggestion = PlanGapFinder.fill(gap: gap, candidates: candidates)
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.blue)
                    .frame(width: 64, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(gap.minutes) min free")
                        .font(.caption.weight(.semibold)).foregroundStyle(.blue)
                    if let suggestion {
                        Text("Try \(suggestion.name) — ~\(suggestion.waitMinutes)m wait")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Which of a multi-resort trip's resorts looks least crowded today.
    @ViewBuilder
    private func bestParkTodayCard(_ trip: Trip) -> some View {
        if let best = BestParkToday.pick(resorts: trip.resorts, level: { resort in
            guard let data = crowdHistory.days(for: resort) else { return nil }
            return CrowdHistory.level(for: .now, resort: resort, data: data)
        }) {
            Section {
                Label("\(best.resort.shortName) looks \(best.level.rawValue.lowercased()) today — the quieter pick of your trip",
                      systemImage: best.level.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(best.level.color)
            }
            .task {
                for resort in trip.resorts { await crowdHistory.refreshIfNeeded(resort: resort) }
            }
        }
    }

    /// Navy hero: today's date, rides logged so far, the Smart Planner and the day at a glance.
    private func dayHero(rideCount: Int, plan: MyDayItems) -> some View {
        let partySize = 1 + appState.namedPartyMembers.count + appState.todayGuestNames.count
        return HeroCard(
            eyebrow: "\(appState.selectedResort.shortName) · Today",
            title: Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()),
            figure: "\(rideCount)",
            figureCaption: rideCount == 1 ? "ride today" : "rides today",
            pills: [
                HeroPill(value: "\(plan.items.count)", label: "Planned"),
                HeroPill(value: "\(plan.passes.count)", label: "Return Passes"),
                HeroPill(value: "\(partySize)", label: "In Party"),
            ]
        ) {
            Button { showSmartPlanner = true } label: {
                HeroButtonLabel(title: "Smart Planner", systemImage: "wand.and.stars")
            }
            .buttonStyle(.jelly(ripple: .white, radius: 14))
        }
    }

    private var content: some View {
        // Read the saved plan and today's rides once per redraw, not at each place they're used
        let saved = MyDayItems(allItems, resort: resort, today: today)
        let (llPasses, planItems) = (saved.passes, saved.items)
        let todaysRides = todaysRides
        let timedRides = todaysRides.map { (posted: $0.waitMinutes, actual: $0.actualWaitMinutes) }
        return List {
            Section {
                dayHero(rideCount: todaysRides.count, plan: saved)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if appState.selectedResort == .universal, let epic = EpicReservationService.shared.reservation(on: EpicDay.key(.now)) {
                Section {
                    Label("Epic Universe reservation today · \(NameList.format(epic.memberNames))", systemImage: "ticket.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.purple)
                }
            }
            OnThisDaySection(logs: rideLogs, resort: resort, today: today)
            if appState.activeTimerStart != nil {
                Section {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        if let text = standingTimeText(timedRides) {
                            Label(text, systemImage: "hourglass")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if let text = standingTimeText(timedRides) {
                Section {
                    Label(text, systemImage: "hourglass")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let text = walkedDistanceText {
                Section {
                    Label(text, systemImage: "figure.walk")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if !todaysRides.isEmpty {
                DayRecordSection(logs: rideLogs, resort: resort, today: today)
            }
            if shouldShowRestReminder(todaysRides) {
                Section {
                    HStack {
                        Label(restReminderText, systemImage: "figure.cooldown")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Dismiss") { dismissRestReminder() }
                            .font(.caption)
                    }
                }
            }
            if let trip = TripService.shared.trip, trip.resorts.count > 1 {
                bestParkTodayCard(trip)
            }
            // Genie-style live plan (started from the Smart Planner)
            if let plan = ItineraryService.shared.active(for: appState.selectedResort) {
                Section {
                    NextUpCard(resort: appState.selectedResort)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    if let summary = plan.aiSummary {
                        Label(summary, systemImage: "apple.intelligence")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    let liveStops = ItineraryService.shared.live?.stops ?? []
                    ForEach(Array(liveStops.enumerated()), id: \.offset) { index, stop in
                        HStack(spacing: 12) {
                            Text(stop.start, style: .time)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .frame(width: 64, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stop.title).font(.subheadline)
                                if stop.kind == "ride" {
                                    Text("~\(stop.waitMinutes) min wait" + (stop.walkMinutes > 0 ? " · \(stop.walkMinutes) min walk" : ""))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            if let rideId = stop.rideId {
                                Button("Done") { ItineraryService.shared.markDone(rideId) }.tint(.green)
                                Button("Skip") { ItineraryService.shared.skip(rideId) }.tint(.gray)
                            }
                        }

                        if index < liveStops.count - 1 {
                            liveGapRow(after: stop, before: liveStops[index + 1], plannedStops: liveStops)
                        }
                    }
                    if let unscheduled = ItineraryService.shared.live?.unscheduled, !unscheduled.isEmpty {
                        Text("Won't fit before close: \(unscheduled.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Button { showTipBoard = true } label: {
                        Label("Tip Board", systemImage: "list.star")
                    }
                    Button("End Today's Plan", role: .destructive) { showEndPlan = true }
                } header: {
                    Text("Today's Plan · Updates Live")
                } footer: {
                    Text("Re-plans from where you are with live waits. Rides you log with Rode It! drop off automatically. Shared with your other devices.")
                }
            }

            // Upcoming / current trip countdown (Trip Planner)
            if let countdown = TripService.shared.countdownText {
                NavigationLink {
                    TripPlannerView()
                } label: {
                    Label(countdown, systemImage: "airplane")
                        .font(.subheadline.weight(.semibold))
                }
            }

            if !llPasses.isEmpty {
                Section {
                    ForEach(llPasses) { pass in
                        LLPassRow(pass: pass)
                            .swipeActions {
                                Button {
                                    pass.isDone = true
                                    context.saveOrReport("Your return time")
                                    LiveActivityManager.endReturnTime()
                                } label: {
                                    Label("Done", systemImage: "checkmark")
                                }
                                .tint(.green)
                            }
                    }
                } header: {
                    Label(passSectionTitle, systemImage: "bolt.fill")
                        .foregroundStyle(.yellow)
                }
            }

            // Lightning Lane watches (notify-only; set from a ride's detail sheet)
            let watches = LightningLaneWatchService.shared.watches.filter(\.isToday)
            if !watches.isEmpty {
                Section {
                    ForEach(watches) { watch in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(watch.rideName).font(.subheadline.weight(.medium))
                                Text("Alert if a return opens \(watch.windowText)")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let ll = waitTimesVM.allRides.first(where: { $0.id == watch.rideId })?.multiPass {
                                Text(ll.shortText)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ll.isAvailable ? Color.orange : Color.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .swipeActions {
                            Button("Stop", role: .destructive) {
                                LightningLaneWatchService.shared.remove(id: watch.id)
                            }
                        }
                    }
                } header: {
                    Label("Watching for Lightning Lane", systemImage: "bell.badge.fill")
                        .foregroundStyle(.orange)
                } footer: {
                    Text("Book in the Disney app when an alert arrives. Swipe to stop watching.")
                }
            }

            // Reopen watches (set from a down/closed ride's detail sheet)
            let reopenWatches = ReopenWatchService.shared.watches.filter(\.isToday)
            if !reopenWatches.isEmpty {
                Section {
                    ForEach(reopenWatches) { watch in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(watch.rideName).font(.subheadline.weight(.medium))
                            Text("Alert when it's operating again")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .swipeActions {
                            Button("Stop", role: .destructive) {
                                ReopenWatchService.shared.remove(rideId: watch.rideId)
                            }
                        }
                    }
                } header: {
                    Label("Watching for Reopen", systemImage: "bell.and.waves.left.and.right")
                        .foregroundStyle(.green)
                }
            }

            // Who's Coming section
            Section {
                if !appState.namedPartyMembers.isEmpty {
                    Label(NameList.format(appState.namedPartyMembers), systemImage: "person.2.fill")
                }
                if appState.todayGuestNames.isEmpty {
                    Button { showGuestPicker = true } label: {
                        Label("Add Guests", systemImage: "person.badge.plus")
                    }
                } else {
                    HStack {
                        Label("With \(NameList.format(appState.todayGuestNames))", systemImage: "person.badge.plus")
                        Spacer()
                        Button("Edit") { showGuestPicker = true }
                            .font(.caption)
                    }
                }
            } header: {
                ListSectionHeader(title: "Who's Coming?")
            }

            // Car locator (sheet lives in ContentView)
            Section {
                if let spot = ParkingService.shared.spot(for: appState.selectedResort) {
                    Button { DeepLinkRouter.shared.open(.parking) } label: {
                        HStack {
                            Label(spot.summary.isEmpty ? spot.title : spot.summary, systemImage: "car.fill")
                                .lineLimit(2)
                            Spacer()
                            Text("Saved \(spot.savedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityHint("Shows your car on a map with walking directions")
                } else {
                    Button { DeepLinkRouter.shared.open(.parking) } label: {
                        Label("Save Parking Spot", systemImage: "car")
                    }
                }
            } header: {
                ListSectionHeader(title: "Parking")
            }

            if appState.selectedResort == .disney, !busHotel.isEmpty {
                NextBusSection(hotel: busHotel)
            }

            if planItems.isEmpty && llPasses.isEmpty {
                ContentUnavailableView {
                    Label("No Plans Yet", systemImage: "calendar.badge.plus")
                } description: {
                    Text("Add rides, shows, or dining — or let Smart Planner build a day for you.")
                } actions: {
                    Button("Add to Plan") { showAddSheet = true }
                        .buttonStyle(.borderedProminent)
                    Button("Smart Planner") { showSmartPlanner = true }
                        .buttonStyle(.bordered)
                }
            } else if !planItems.isEmpty {
                Section {
                    ForEach(planItems) { item in
                        PlanItemRow(item: item, liveWait: liveWait(for: item))
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) {
                                    UndoDeleteCenter.shared.delete([item], message: "Deleted \u{201C}\(item.title)\u{201D}", in: context)
                                }
                            }
                    }
                    .onMove { from, to in movePlanItems(planItems, from: from, to: to) }
                } header: {
                    ListSectionHeader(title: "Today's Plan", count: planItems.count)
                }
            }

            comingUpSection(saved.futureDays)
        }
        // A pass leaves the list when marked Done (swipe or button)
        .sensoryFeedback(.success, trigger: llPasses.count) { old, new in new < old }
        .canvasBackground()
        .navigationTitle("My Day")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                HStack(spacing: 4) {
                    Button { showSmartPlanner = true } label: {
                        Image(systemName: "wand.and.stars")
                    }
                    .accessibilityLabel("Smart Planner")
                    Button { showRopeDrop = true } label: {
                        Image(systemName: "sunrise.fill")
                    }
                    .accessibilityLabel("Rope Drop Plan")
                    Button { showAddSheet = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add to plan")
                    Button { showRecap = true } label: {
                        Image(systemName: "sparkles.rectangle.stack")
                    }
                    .accessibilityLabel("Today's recap")
                }
            }
            ToolbarItem(placement: .navigationBarLeading) {
                EditButton()
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddPlanItemView(resort: resort)
        }
        .sheet(isPresented: $showRopeDrop) {
            RopeDropPlanView()
        }
        .sheet(isPresented: $showRecap) {
            NavigationStack {
                DayRecapView(date: .now, resort: appState.selectedResort)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showRecap = false } }
                    }
            }
        }
        .sheet(isPresented: $showGuestPicker) {
            GuestPickerSheet()
        }
        .sheet(isPresented: $showSmartPlanner, onDismiss: { plannerRequest = nil; plannerDay = nil }) {
            SmartPlannerView(initialRequest: plannerRequest, initialDay: plannerDay)
        }
        // Siri / thrilltrack://planner
        .onChange(of: DeepLinkRouter.shared.showSmartPlanner, initial: true) { _, show in
            guard show else { return }
            plannerRequest = DeepLinkRouter.shared.plannerRequest
            DeepLinkRouter.shared.plannerRequest = nil
            DeepLinkRouter.shared.showSmartPlanner = false
            showSmartPlanner = true
        }
        .sheet(isPresented: $showTipBoard) {
            TipBoardView()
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

    private var passSectionTitle: String {
        appState.selectedResort.returnPassNames.section
    }

    private func movePlanItems(_ items: [PlanItem], from: IndexSet, to: Int) {
        var reordered = items
        reordered.move(fromOffsets: from, toOffset: to)
        for (i, item) in reordered.enumerated() { item.sortOrder = i }
        context.saveOrReport("Your new order")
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

// MARK: - Rows that read your whole ride history

// Their own views, so only a new ride log or a new day makes them go through every ride again —
// not each redraw of My Day.

/// A callback to a past visit on this same date — a nice thing to notice on a repeat AP trip.
private struct OnThisDaySection: View {
    let logs: [RideLog]
    let resort: String
    let today: Date

    var body: some View {
        if let memory = OnThisDayMemories.find(logs: logs, resort: resort, today: today) {
            Section {
                Label(text(memory), systemImage: "clock.arrow.circlepath")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func text(_ memory: OnThisDayMemory) -> String {
        let yearWord = memory.yearsAgo == 1 ? "One year ago today" : "\(memory.yearsAgo) years ago today"
        var text = "\(yearWord), you logged \(memory.rideCount) ride\(memory.rideCount == 1 ? "" : "s")"
        if let park = memory.parks.first, memory.parks.count == 1 { text += " at \(park)" }
        if let repeatRide = memory.repeatRide { text += ", including \(repeatRide.name) × \(repeatRide.count)" }
        return text + "."
    }
}

/// "New personal best" — today's ride count beats every other day ever logged at this resort.
private struct DayRecordSection: View {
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
            Section {
                Label("New personal best — most rides you've ever logged in a day!", systemImage: "trophy.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.yellow)
            }
        }
    }
}

// MARK: - Plan Item Row

private struct PlanItemRow: View {
    let item: PlanItem
    let liveWait: Int?

    @Environment(\.modelContext) private var context

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()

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

    private var kindIcon: String {
        switch item.kind {
        case "ride":   return "figure.jumprope"
        case "show":   return "theatermasks.fill"
        case "dining": return "fork.knife"
        case "ll":     return "bolt.fill"
        default:       return "note.text"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { toggleDone() } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(item.isDone ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isDone ? "Mark \(item.title) not done" : "Mark \(item.title) done")

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                HStack(spacing: 6) {
                    Image(systemName: kindIcon).font(.caption2).foregroundStyle(.secondary)
                    if let t = item.scheduledTime {
                        Text(Self.timeFmt.string(from: t)).font(.caption2).foregroundStyle(.secondary)
                    }
                    if !item.parkName.isEmpty {
                        Text(item.parkName).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            // Live wait time badge
            if let wait = liveWait, !item.isDone {
                Text("\(wait)m")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(waitColor(wait), in: Capsule())
            }
        }
        .padding(.vertical, 2)
        .sensoryFeedback(.success, trigger: item.isDone) { _, done in done }
    }

    private func waitColor(_ minutes: Int) -> Color {
        if minutes < 30 { return .green }
        if minutes < 60 { return Color(red: 1, green: 0.75, blue: 0) }
        return .red
    }
}

// MARK: - LL Pass Row

private struct LLPassRow: View {
    let pass: PlanItem

    @Environment(\.modelContext) private var context

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f
    }()

    private var windowText: String {
        guard let start = pass.llReturnStart else { return pass.title }
        if let end = pass.llReturnEnd, end != .distantFuture {
            return "\(Self.timeFmt.string(from: start)) – \(Self.timeFmt.string(from: end))"
        }
        return "After \(Self.timeFmt.string(from: start))"
    }

    private var urgencyColor: Color {
        guard let end = pass.llReturnEnd, end != .distantFuture else { return .blue }
        let mins = Int(end.timeIntervalSinceNow / 60)
        if mins < 0 { return Color.secondary }
        if mins < 15 { return .red }
        if mins < 30 { return .orange }
        return .green
    }

    private func timeUntilClose(_ now: Date) -> String? {
        guard let end = pass.llReturnEnd, end != .distantFuture else { return nil }
        let secs = end.timeIntervalSince(now)
        if secs < 0 { return "Expired" }
        let mins = Int(secs / 60)
        return mins < 60 ? "Closes in \(mins)m" : "Closes in \(mins/60)h \(mins%60)m"
    }

    var body: some View {
        HStack(spacing: 0) {
            // Urgency stripe
            Rectangle()
                .fill(urgencyColor)
                .frame(width: 4)

            HStack(spacing: 10) {
                Image(systemName: "bolt.fill").foregroundStyle(.yellow)

                VStack(alignment: .leading, spacing: 2) {
                    Text(pass.title).font(.subheadline.weight(.semibold))
                    Text(windowText).font(.caption).foregroundStyle(.secondary)
                }

                Spacer()

                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    if let label = timeUntilClose(ctx.date) {
                        Text(label)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(urgencyColor)
                    }
                }

                Button("Done") {
                    pass.isDone = true
                    context.saveOrReport("Your return time")
                    LiveActivityManager.endReturnTime()
                }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(.green)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

// MARK: - A future day's items

/// My Day items saved for a later day — review, delete, or add more.
struct FutureDayView: View {
    let day: Date
    let resort: String

    @Environment(\.modelContext) private var context
    @Query(sort: \PlanItem.sortOrder) private var allItems: [PlanItem]
    @State private var showAdd = false

    private var items: [PlanItem] {
        allItems
            .filter { $0.resort == resort && Calendar.current.isDate($0.date, inSameDayAs: day) }
            .sorted { ($0.scheduledTime ?? .distantFuture) < ($1.scheduledTime ?? .distantFuture) }
    }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("Nothing Planned", systemImage: "calendar",
                                       description: Text("Add rides, shows or dining for this day."))
            }
            ForEach(items) { item in
                HStack(spacing: 12) {
                    Text(item.scheduledTime.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Anytime")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline)
                        if !item.parkName.isEmpty {
                            Text(item.parkName).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onDelete { offsets in
                for i in offsets { context.delete(items[i]) }
                context.saveOrReport("Your deletion")
            }
        }
        .navigationTitle(FutureDay.title(day))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add to this day")
            }
        }
        .sheet(isPresented: $showAdd) {
            AddPlanItemView(resort: resort, day: day)
        }
    }
}

/// "Buses from Pop Century": the next bus to each park from your Disney resort hotel, refreshed
/// every minute while My Day is open (Parky, from Disney's own bus tracking).
struct NextBusSection: View {
    let hotel: String
    @State private var next: [BusTimes.Next] = []
    @State private var loaded = false

    var body: some View {
        Section {
            if next.isEmpty {
                Text(loaded ? "No buses predicted right now." : "Checking buses…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(next.prefix(5)) { bus in
                Label(BusTimes.line(bus), systemImage: "bus.fill")
                    .font(.subheadline)
            }
            Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption2)
        } header: {
            Text("Buses from \(hotel.replacingOccurrences(of: "Disney's ", with: ""))")
        }
        .task(id: hotel) {
            while !Task.isCancelled {
                next = BusTimes.next(stops: await ParkyClient.shared.buses(hotel: hotel))
                loaded = true
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
