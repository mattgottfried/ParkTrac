import SwiftUI
import SwiftData

// MARK: - Scheduled slot (output of the algorithm)

struct ScheduledSlot: Identifiable {
    let id = UUID()
    let title: String
    let kind: String          // "ride" | "show" | "dining"
    let rideId: String?
    let parkName: String
    let startTime: Date
    let estimatedWaitMinutes: Int
    let totalDurationMinutes: Int  // wait + ride + walk
    /// Walking here from the stop before, at the start of the slot
    var walkMinutes = 0

    /// When you get in line, or when the show or meal starts
    var lineTime: Date { startTime.addingTimeInterval(Double(walkMinutes) * 60) }
}

// MARK: - Smart Planner View

struct SmartPlannerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Environment(WaitTimesViewModel.self) private var viewModel
    /// From Siri ("Plan my day in ThrillTrack") or a deep link — run once the rides load
    var initialRequest: String? = nil
    /// Start on another day (My Day → "Plan a Future Day")
    var initialDay: Date? = nil

    /// The day being planned (today, or up to 60 days ahead)
    @State private var planDay: Date = Calendar.current.startOfDay(for: .now)
    private var isFuture: Bool { !Calendar.current.isDateInToday(planDay) }
    private var planWeekday: Int { Calendar.current.component(.weekday, from: planDay) }

    /// Optional extras for Apple Intelligence ("dinner at 6:30, snack break at 3")
    @State private var notes = ""
    /// Apple Intelligence's explanation of the plan
    @State private var aiSummary: String?
    /// Shown when Apple Intelligence couldn't plan and ThrillTrack's planner did
    @State private var planNote: String?
    /// Genie-style interests (fill open time in the live plan)
    @State private var interests: Set<Interest> = []
    /// Apple Intelligence's ride order (ids) and the meals/breaks it read from the notes
    @State private var aiOrderIds: [String] = []
    @State private var aiExtras: [DayItinerary.Extra] = []
    private static let interestsKey = "plannerInterests"
    @State private var unscheduled: [String] = []
    @State private var selectedRideIds: Set<String> = []
    @State private var selectedShowIds: Set<String> = []
    @State private var startTime: Date = .now
    @State private var schedule: [ScheduledSlot] = []
    @State private var phase: Phase = .picking

    // Changing the plan after it's made ("keep rides close together")
    private struct Refinement: Identifiable {
        let id = UUID()
        let request: String
        let reply: String
    }
    /// What the last plan was built from, so it can be re-timed in a new order
    @State private var lastRides: [PlanRide] = []
    @State private var lastFixed: [FixedEvent] = []
    @State private var lastEnd: Date?
    @State private var lastInput: PlannerAI.PlanInput?
    @State private var refinements: [Refinement] = []
    @State private var refineText = ""
    @State private var isRefining = false
    /// Minutes walked between stops in the current plan
    @State private var walkTotal = 0
    @State private var waitTotal = 0
    @State private var saveFailure: SaveFailure?

    private enum Phase { case picking, generating, result }

    private var parkName: String {
        viewModel.filterPark?.name ?? viewModel.currentParks.first?.name ?? ""
    }

    private var parkOpenTime: Date? {
        guard let park = viewModel.filterPark ?? viewModel.currentParks.first else { return nil }
        return viewModel.schedule(for: park, on: FutureDay.noon(planDay))
            .first { !$0.isExtraHours && !$0.isTicketedEvent }?
            .openingDate
    }

    private func effectiveStartTime() -> Date {
        let open = parkOpenTime ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: planDay) ?? planDay
        return isFuture ? open : max(open, .now)
    }

    /// Today: rides running now. Another day: every ride in the park (tonight they may all be closed).
    private var availableRides: [DisplayRide] {
        isFuture
            ? viewModel.filteredRides.filter { $0.status != "REFURBISHMENT" }
            : viewModel.filteredRides.filter { $0.isOperating && $0.waitMinutes != nil }
    }

    private var availableShows: [DisplayShow] {
        isFuture ? viewModel.currentShows.filter { !$0.showtimes.isEmpty } : viewModel.currentShows.filter { $0.nextShowtime != nil }
    }

    /// When a show plays on the planned day: today its next showing; another day, today's
    /// schedule moved onto that day (show schedules repeat day to day), first one after the start.
    private func showTime(_ show: DisplayShow) -> Date? {
        guard isFuture else { return show.nextShowtime }
        return show.showtimes.compactMap(\.startDate)
            .compactMap { FutureDay.moving($0, to: planDay) }
            .filter { $0 >= startTime }
            .min()
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .picking:    pickingView
                case .generating: generatingView
                case .result:     resultView
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: PickPage.self) { page in
                Group {
                    switch page {
                    case .rides:
                        PickRidesPage(groups: rideGroups, showsWaits: !isFuture, creditsParky: showsParkyWaits,
                                      mustDos: appState.wishList, picked: $selectedRideIds)
                    case .shows:
                        PickShowsPage(shows: availableShows.map { ShowChoice(id: $0.id, name: $0.name, time: showTime($0)) },
                                      picked: $selectedShowIds)
                    case .interests:
                        PickInterestsPage(picked: $interests)
                    }
                }
                .safeAreaPadding(.top, 16)
                .background(Theme.canvas.ignoresSafeArea())
            }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.canvas)
        .saveFailureAlert($saveFailure)
        .task(id: planDay) {
            await ParkyStore.shared.loadPredictions(parkIds: viewModel.currentParks.map(\.id), day: planDay)
        }
        .task {
            viewModel.selectedGroup = appState.selectedResort
            viewModel.filterPark = nil   // pick from every park at the resort
            await viewModel.loadAllParks()
            if let initialDay { planDay = Calendar.current.startOfDay(for: initialDay) }
            startTime = effectiveStartTime()
            let savedInterests = (UserDefaults.standard.stringArray(forKey: Self.interestsKey) ?? []).compactMap(Interest.init(rawValue:))
            interests = Set(ItineraryService.shared.active(for: appState.selectedResort)?.interests ?? savedInterests)
            pickMustDos()
            // Siri: "Plan my day" — pick the rides/shows it names, then plan straight away
            if let initialRequest, !initialRequest.trimmingCharacters(in: .whitespaces).isEmpty {
                notes = initialRequest
                addNamedPicks(from: initialRequest)
                if !selectedRideIds.isEmpty || !selectedShowIds.isEmpty { await generate() }
            }
        }
        .onChange(of: viewModel.filterPark?.id) { _, _ in
            startTime = effectiveStartTime()
        }
        .onChange(of: planDay) { _, _ in
            startTime = effectiveStartTime()
            selectedShowIds = []
            // Tonight's closed rides can be planned on another day
            if selectedRideIds.isEmpty { pickMustDos() }
        }
    }

    private func pickMustDos() {
        for ride in availableRides where appState.wishList.contains(ride.id) { selectedRideIds.insert(ride.id) }
    }

    /// Whether any wait on screen came from Parky, which has to be credited
    private var showsParkyWaits: Bool { viewModel.currentParks.contains { viewModel.parkyParkIds.contains($0.id) } }

    /// The rides to pick from, park by park
    private var rideGroups: [RideGroup] {
        let byPark = Dictionary(grouping: availableRides, by: \.parkId)
        return viewModel.currentParks.compactMap { park in
            guard let rides = byPark[park.id], !rides.isEmpty else { return nil }
            return RideGroup(id: park.id, park: Self.shortName(park.name), rides: rides)
        }
    }

    /// "Disney's Hollywood Studios" → "Hollywood Studios"
    private static func shortName(_ park: String) -> String {
        let name = ParkLine.name(park)
        return name.hasPrefix("Disney's ") ? String(name.dropFirst("Disney's ".count)) : name
    }

    // MARK: - Picking phase

    private var pickingView: some View {
        SheetPage(title: "Smart Planner", subtitle: "Pick rides and shows, get them in order", onClose: { dismiss() }, spacing: 14) {
            whenCard
            if isFuture {
                SmallPrint("Waits are estimates from typical \(planDay.formatted(.dateTime.weekday(.wide)))s, from your visits and everyone's recorded waits. Show times are copied from today's schedule.")
            }
            if !viewModel.currentParks.isEmpty { parkChips }
            ridesCard
            moreCard
            if PlannerAI.isAvailable {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Anything else?").type(15).foregroundStyle(.secondary)
                    TextField("Dinner at 6:30, Rise right before close", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.vertical, 12)
                        .fieldBox()
                        .accessibilityLabel("Anything else, optional")
                    SmallPrint("Apple Intelligence plans around this, your dining reservations and your shows, all on this iPhone.")
                }
            }
            if !isFuture, showsParkyWaits { ParkyLine() }
        } footer: {
            Button("Make My Plan") { Task { await generate() } }
                .buttonStyle(.wideGold)
                .disabled(selectedRideIds.isEmpty && selectedShowIds.isEmpty)
                .accessibilityIdentifier("makePlan")
        }
    }

    private var whenCard: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let last = Calendar.current.date(byAdding: .day, value: 60, to: .now) ?? .now
        let earliest: Date = isFuture ? .distantPast : min(.now, startTime)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Day").type(13).foregroundStyle(.secondary)
                DatePick(label: "Day", date: $planDay, range: today...last,
                         text: isFuture ? planDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) : "Today")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text("Start").type(13).foregroundStyle(.secondary)
                DatePick(label: "Start time", date: $startTime, parts: .hourAndMinute, range: earliest ... .distantFuture)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardStyle(padding: 14)
    }

    private var parkChips: some View {
        ChipRow {
            ForEach(viewModel.currentParks) { park in
                let isOn = viewModel.filterPark?.id == park.id
                ChoiceChip(title: Self.shortName(park.name), isSelected: isOn) {
                    // Tapping the chosen park again goes back to every park
                    viewModel.filterPark = isOn ? nil : park
                    selectedRideIds = []
                    selectedShowIds = []
                    pickMustDos()
                }
            }
        }
    }

    /// Must-Dos and whatever else is picked; the rest are a tap away
    private var ridesCard: some View {
        let rides = availableRides
        let mustDos = appState.wishList
        let shown = rides.filter { mustDos.contains($0.id) } + rides.filter { !mustDos.contains($0.id) && selectedRideIds.contains($0.id) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Rides").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(selectedRideIds.count) picked").type(15, .semibold).foregroundStyle(.secondary)
            }
            if viewModel.isLoading {
                HStack(spacing: 10) {
                    ThinkingOrb(size: 12)
                    Text("Loading wait times").type(15).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
            } else if rides.isEmpty {
                Text("No rides are running right now. Pick another day to plan ahead.")
                    .type(15).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
            } else {
                if shown.isEmpty {
                    Text("Nothing picked yet.").type(15).foregroundStyle(.secondary).frame(minHeight: 44)
                }
                ForEach(shown) { ride in
                    PickRow(title: ride.name, isMustDo: mustDos.contains(ride.id), isOn: selectedRideIds.contains(ride.id),
                            detail: isFuture ? nil : ride.waitMinutes.map { "\($0) min" }) {
                        selectedRideIds.formSymmetricDifference([ride.id])
                    }
                }
                RowDivider().padding(.top, 4)
                NavigationLink(value: PickPage.rides) {
                    HStack {
                        Text("See All Rides").type(16, .semibold).foregroundStyle(Theme.accentText)
                        Spacer()
                        RowChevron()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .cardStyle()
    }

    private var moreCard: some View {
        let shows = availableShows
        return VStack(spacing: 7) {
            if !shows.isEmpty {
                NavigationLink(value: PickPage.shows) {
                    CardRow(symbol: "theatermasks.fill", title: "Shows", detail: showsDetail(shows))
                }
                RowDivider(inset: 48)
            }
            NavigationLink(value: PickPage.interests) {
                CardRow(symbol: "heart.fill", title: "Interests", detail: interestsDetail)
            }
        }
        .buttonStyle(.plain)
        .cardStyle(padding: 14)
    }

    private func showsDetail(_ shows: [DisplayShow]) -> String {
        let picked = shows.filter { selectedShowIds.contains($0.id) }
        guard let first = picked.first else { return "None picked" }
        guard picked.count == 1 else { return NameList.format(picked.map(\.name)) }
        guard let time = showTime(first) else { return first.name }
        return "\(first.name), \(time.formatted(date: .omitted, time: .shortened))"
    }

    private var interestsDetail: String {
        let picked = Interest.allCases.filter { interests.contains($0) }.map(\.label)
        return picked.isEmpty ? "None picked" : picked.joined(separator: ", ")
    }

    // MARK: - Generating phase

    private var generatingView: some View {
        SheetPage(title: "Smart Planner", onClose: { dismiss() }) {
            VStack(spacing: 18) {
                ThinkingOrb(size: 28)
                Text(PlannerAI.isAvailable ? "Apple Intelligence is planning your day" : "Putting your day in order")
                    .type(16).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 360)
        }
    }

    // MARK: - Result phase

    private var resultView: some View {
        SheetPage(title: isFuture ? "Your \(planDay.formatted(.dateTime.weekday(.wide))) Plan" : "Your Plan for Today",
                  subtitle: resultSubtitle, onClose: { dismiss() }, spacing: 14) {
            summaryCard
            if !unscheduled.isEmpty {
                InlineNotice(text: "Didn't fit before the park closes: \(unscheduled.joined(separator: ", "))", kind: .warning)
            }
            if !schedule.isEmpty { stopsCard }
            changeSection
            SmallPrint(isFuture
                       ? "Save Plan keeps it in My Day under Coming Up. On \(planDay.formatted(.dateTime.weekday(.wide))) it starts by itself and updates with live waits."
                       : "Start Plan updates all day from where you are and live waits. Rides you log drop off.")
            if resultCreditsParky { ParkyLine() }
        } footer: {
            Button(isFuture ? "Save Plan" : "Start Plan") { startPlan() }
                .buttonStyle(.wideGold)
            HStack {
                Button("Save as a Fixed List") { saveToMyDay() }
                    .foregroundStyle(Theme.accentText)
                Spacer()
                Button("Start Over") {
                    schedule = []
                    phase = .picking
                }
                .foregroundStyle(.secondary)
            }
            .type(16, .semibold)
            .buttonStyle(PlainWords())
        }
    }

    private var resultSubtitle: String {
        let day = planDay.formatted(.dateTime.month(.wide).day())
        let parks = Set(schedule.filter { $0.kind == "ride" }.map(\.parkName))
        let park = viewModel.filterPark?.name ?? (parks.count == 1 ? parks.first : nil)
        return park.map { "\(Self.shortName($0)), \(day)" } ?? day
    }

    private var resultCreditsParky: Bool {
        showsParkyWaits || lastRides.contains { !ParkyStore.shared.predicted(rideId: $0.id, day: planDay).isEmpty }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                figure("\(schedule.filter { $0.kind == "ride" }.count)", "Rides")
                figure(Self.duration(waitTotal), "In line")
                figure(Self.duration(walkTotal), "Walking")
            }
            RowDivider()
            if let aiSummary {
                note("sparkles", Theme.accentText, aiSummary)
            } else {
                SmallPrint("Rides go where they're usually shortest, with walking time between them. Shows, reservations and meals stay at their set times.")
            }
            if let planNote { note("exclamationmark.triangle.fill", .orange, planNote) }
            if !isFuture, let rain = RainForecastService.shared.headline(for: appState.selectedResort) {
                note("cloud.rain.fill", Theme.upcoming, "\(rain.replacingOccurrences(of: "–", with: " to ")), indoor rides planned then")
            }
            if !isFuture, let heat = HeatForecastService.shared.headline(for: appState.selectedResort) {
                note("sun.max.fill", .orange, "\(heat.replacingOccurrences(of: "–", with: " to ")), indoor rides planned then")
            }
        }
        .cardStyle(padding: 14)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).type(20, .bold, .rounded).monospacedDigit().contentTransition(.numericText())
            Text(label).type(13).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func note(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .type(14.5)
    }

    /// "3 hr 45 min"
    private static func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    private var stopsCard: some View {
        VStack(spacing: 2) {
            ForEach(Array(schedule.enumerated()), id: \.element.id) { index, slot in
                if index > 0 { RowDivider(inset: PlanRowMetrics.inset) }
                StopRow(slot: slot, symbol: kindIcon(slot.kind), showsWalk: index > 0)
                if index < schedule.count - 1 {
                    gapRow(after: slot, before: schedule[index + 1])
                }
            }
        }
        .cardStyle(padding: 14)
    }

    // MARK: - Names in Siri's request

    /// Tick any ride or show named in the text (Siri's "plan my day …")
    private func addNamedPicks(from text: String) {
        let c = PlanConstraints.fromPlainText(text, rideNames: availableRides.map(\.name),
                                              showNames: availableShows.map(\.name))
        for ride in availableRides where c.mustRide.contains(ride.name) { selectedRideIds.insert(ride.id) }
        for show in availableShows where c.includeShows.contains(show.name) { selectedShowIds.insert(show.id) }
    }

    // MARK: - Algorithm

    /// Latest regular closing time on the planned day for the park being planned
    private var parkCloseTime: Date? {
        let closings = (viewModel.filterPark ?? viewModel.currentParks.first).map { park in
            viewModel.schedule(for: park, on: FutureDay.noon(planDay))
                .filter { !$0.isTicketedEvent }
                .compactMap(\.closingDate)
        } ?? []
        return FutureDay.closeTime(closings: closings, day: planDay, start: startTime)
    }

    @MainActor
    private func generate() async {
        phase = .generating
        // Another day: everyone's typical waits for that weekday
        if isFuture {
            await CommunityHistoryService.shared.load(parkIds: viewModel.currentParks.map(\.id), weekday: planWeekday)
        }

        let rides = availableRides.filter { selectedRideIds.contains($0.id) }
        let shows = availableShows.filter { selectedShowIds.contains($0.id) }

        // Each ride's expected wait by hour: this phone's history, else live wait × park curve
        let history = await WaitHistoryStore.shared.samples(for: Set(rides.map(\.id)), days: RideProfile.historyDays)

        let planRides = rides.map { ride -> PlanRide in
            let park = viewModel.currentParks.first { $0.id == ride.parkId }?.name ?? parkName
            var curve: [Int: Double] = [:]
            for hour in RideProfile.dayHours {
                curve[hour] = CommunityBaselineService.shared.adjustedHourlyAvg(for: park, hour: hour)
            }
            return PlanRide(id: ride.id, name: ride.name, parkName: park,
                            latitude: ride.coordinate?.latitude, longitude: ride.coordinate?.longitude,
                            waitByHour: RideProfile.waitsByHour(samples: history[ride.id] ?? [],
                                                                currentWait: ride.waitMinutes, parkCurve: curve,
                                                                community: isFuture
                                                                    ? CommunityHistoryService.shared.waitsByHour(
                                                                        rideId: ride.id, parkId: ride.parkId, weekday: planWeekday)
                                                                    : CommunityHistoryService.shared.waitsByHour(
                                                                        rideId: ride.id, parkId: ride.parkId),
                                                                predicted: ParkyStore.shared.predicted(rideId: ride.id, day: planDay),
                                                                pinCurrentHour: !isFuture),
                            isIndoor: RideMetadata.isIndoor(name: ride.name, resort: appState.selectedResort),
                            outagesPerDay: ParkyStore.shared.reliability[ride.id]?.outagesPerDay ?? 0)
        }
        // Rain and heat: outdoor rides move out of the wet/hot hours (same fix either way — get inside)
        let wetHours: Set<Int> = isFuture ? [] :
            RainForecastService.shared.wetHours(for: appState.selectedResort)
                .union(HeatForecastService.shared.hotHours(for: appState.selectedResort))

        // Fixed: chosen shows, today's dining reservations, meals/breaks from the request
        var fixed = shows.compactMap { show -> FixedEvent? in
            showTime(show).map { FixedEvent(title: show.name, kind: "show", start: $0, minutes: 25, parkName: parkName) }
        }
        let resortRaw = appState.selectedResort.rawValue
        let dining = (try? modelContext.fetch(FetchDescriptor<DiningReservation>())) ?? []
        fixed += dining
            .filter { $0.resort == resortRaw && !$0.isCompleted && Calendar.current.isDate($0.date, inSameDayAs: planDay)
                && $0.date > startTime }
            .map { FixedEvent(title: "Dining: \($0.restaurantName)", kind: "dining", start: $0.date, minutes: 75, parkName: parkName) }

        let end = parkCloseTime
        aiSummary = nil
        planNote = nil
        aiOrderIds = []
        aiExtras = []
        lastRides = planRides
        lastFixed = fixed
        lastEnd = end
        lastInput = nil
        refinements = []
        var plan = DayPlanBuilder.build(rides: planRides, fixed: fixed, start: startTime, end: end, wetHours: wetHours)

        // Apple Intelligence orders the picks; ThrillTrack times them
        if PlannerAI.isAvailable {
            let areas = PlanAreas.assign(planRides)
            let aiRides: [PlannerAI.PlanInput.Ride] = planRides.map {
                PlannerAI.PlanInput.Ride(name: $0.name, waitsByHour: $0.waitByHour,
                                         isMustDo: appState.wishList.contains($0.id), isIndoor: $0.isIndoor,
                                         area: areas[$0.id])
            }
            let aiShows: [PlannerAI.PlanInput.Fixed] = fixed.filter { $0.kind == "show" }.map {
                PlannerAI.PlanInput.Fixed(title: $0.title, time: $0.start)
            }
            let aiDining: [PlannerAI.PlanInput.Fixed] = fixed.filter { $0.kind == "dining" }.map {
                PlannerAI.PlanInput.Fixed(title: $0.title.replacingOccurrences(of: "Dining: ", with: ""), time: $0.start)
            }
            let input = PlannerAI.PlanInput(rides: aiRides, shows: aiShows, dining: aiDining,
                                            start: startTime, end: end, notes: notes,
                                            interests: Interest.allCases.filter { interests.contains($0) }.map(\.label),
                                            rainHours: Array(wetHours))
            lastInput = input
            do {
                let ai = try await PlannerAI.plan(input)
                let extras = PlannerAI.groundedExtras(ai.extraEvents, notes: notes).compactMap { e -> FixedEvent? in
                    guard let at = PlanConstraints.date(e.time, on: startTime) else { return nil }
                    return FixedEvent(title: e.title, kind: PlanConstraints.eventKind(for: e.title),
                                      start: at, minutes: e.minutes, parkName: parkName)
                }
                let ordered = PlannerAI.resolveOrder(ai.order, rides: planRides)
                plan = DayPlanBuilder.build(ordered: ordered, fixed: fixed + extras, start: startTime, end: end)
                aiSummary = ai.summary.isEmpty ? nil : ai.summary
                aiOrderIds = ordered.map(\.id)
                aiExtras = extras.map { DayItinerary.Extra(title: $0.title, kind: $0.kind, start: $0.start, minutes: $0.minutes) }
                interests.formUnion(Interest.from(ai.interests))
            } catch {
                planNote = "Apple Intelligence couldn't plan this one, so ThrillTrack's planner did."
            }
        }
        show(plan)
        phase = .result
    }

    private func show(_ plan: DayPlan) {
        schedule = plan.stops.map { stop in
            ScheduledSlot(title: stop.title, kind: stop.kind, rideId: stop.rideId, parkName: stop.parkName,
                          startTime: stop.start, estimatedWaitMinutes: stop.waitMinutes,
                          totalDurationMinutes: stop.totalMinutes, walkMinutes: stop.walkMinutes)
        }
        unscheduled = plan.unscheduled
        walkTotal = plan.stops.dropFirst().reduce(0) { $0 + $1.walkMinutes }
        waitTotal = plan.totalWaitMinutes
    }

    // MARK: - Change the plan

    /// The rides in the order they're planned now (ones that didn't fit last)
    private var currentOrder: [PlanRide] {
        let planned = schedule.compactMap(\.rideId)
        let byId = Dictionary(lastRides.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let inPlan = planned.compactMap { byId[$0] }
        return inPlan + lastRides.filter { !planned.contains($0.id) }
    }

    /// Re-time the picks in a new order and keep it as the plan's order
    private func apply(_ order: [PlanRide], extras: [FixedEvent]) {
        let plan = DayPlanBuilder.build(ordered: order, fixed: lastFixed + extras, start: startTime, end: lastEnd)
        aiOrderIds = order.map(\.id)
        aiExtras = extras.map { DayItinerary.Extra(title: $0.title, kind: $0.kind, start: $0.start, minutes: $0.minutes) }
        show(plan)
    }

    private var currentExtras: [FixedEvent] {
        aiExtras.map { FixedEvent(title: $0.title, kind: $0.kind, start: $0.start, minutes: $0.minutes, parkName: parkName) }
    }

    private func quickChange(_ label: String, _ reorder: ([PlanRide]) -> [PlanRide]) {
        let beforeWalk = walkTotal
        let beforeWait = waitTotal
        apply(reorder(currentOrder), extras: currentExtras)
        let parts = [walkReply(before: beforeWalk), waitReply(before: beforeWait)].filter { !$0.isEmpty }
        refinements.append(Refinement(request: label, reply: parts.joined(separator: " ")))
    }

    private func walkReply(before: Int) -> String {
        if walkTotal < before { return "Walking cut from about \(before) to \(walkTotal) min." }
        if walkTotal > before { return "Walking is now about \(walkTotal) min (was \(before))." }
        return "Walking stays about \(walkTotal) min."
    }

    /// Only mentioned when it actually changed — most reorderings don't touch standby time at all.
    private func waitReply(before: Int) -> String {
        if waitTotal < before { return "Standby time cut from about \(before) to \(waitTotal) min." }
        if waitTotal > before { return "Standby time is now about \(waitTotal) min (was \(before))." }
        return ""
    }

    /// "Shortest Waits": let the wait-driven planner order them
    private func shortestWaitsOrder(_ order: [PlanRide]) -> [PlanRide] {
        let greedy = DayPlanBuilder.build(rides: order, fixed: lastFixed + currentExtras, start: startTime, end: lastEnd)
        let ids = greedy.stops.compactMap(\.rideId)
        let byId = Dictionary(order.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byId[$0] } + order.filter { !ids.contains($0.id) }
    }

    /// Apple Intelligence rewrites the order from what the guest typed
    @MainActor
    private func refine() async {
        let request = refineText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, let input = lastInput else { return }
        isRefining = true
        defer { isRefining = false }
        let before = walkTotal
        let beforeWait = waitTotal
        let requests = refinements.map(\.request) + [request]
        do {
            let ai = try await PlannerAI.refine(input, currentOrder: currentOrder.map(\.name),
                                                walkMinutes: walkTotal, requests: requests)
            var order = PlannerAI.resolveOrder(ai.order, rides: lastRides)
            // The model can't measure walks — when walking is the ask, tidy the route it chose
            if PlanOrdering.wantsLessWalking(request) { order = PlanOrdering.lessWalking(order) }
            let extras = PlannerAI.groundedExtras(ai.extraEvents,
                                                  notes: ([notes] + requests).joined(separator: ". "))
                .compactMap { e -> FixedEvent? in
                    guard let at = PlanConstraints.date(e.time, on: startTime) else { return nil }
                    return FixedEvent(title: e.title, kind: PlanConstraints.eventKind(for: e.title),
                                      start: at, minutes: e.minutes, parkName: parkName)
                }
            apply(order, extras: extras.isEmpty ? currentExtras : extras)
            if !ai.summary.isEmpty { aiSummary = ai.summary }
            refinements.append(Refinement(request: request,
                                          reply: [ai.summary, walkReply(before: before), waitReply(before: beforeWait)]
                                              .filter { !$0.isEmpty }.joined(separator: " ")))
            refineText = ""
        } catch {
            refinements.append(Refinement(request: request,
                                          reply: "Apple Intelligence couldn't change the plan this time. Try other words."))
        }
    }

    @ViewBuilder
    private var changeSection: some View {
        ChipRow {
            ChoiceChip(title: "Less Walking", isSelected: false) {
                quickChange("Less walking") { PlanOrdering.lessWalking($0) }
            }
            ChoiceChip(title: "Must-Dos First", isSelected: false) {
                quickChange("Must-Dos first") { PlanOrdering.mustDosFirst($0, mustDo: appState.wishList) }
            }
            ChoiceChip(title: "Short Waits", isSelected: false) {
                quickChange("Short waits") { shortestWaitsOrder($0) }
            }
        }
        .disabled(isRefining || lastRides.isEmpty)
        .opacity(isRefining || lastRides.isEmpty ? 0.5 : 1)
        if !refinements.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(refinements) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(r.request).type(16, .semibold)
                        Text(r.reply).type(14).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .cardStyle(padding: 14)
        }
        if lastInput != nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    TextField("Ask for a change", text: $refineText, axis: .vertical)
                        .lineLimit(1...4)
                        .submitLabel(.send)
                        .onSubmit { Task { await refine() } }
                        .padding(.vertical, 12)
                    if isRefining {
                        ThinkingOrb(size: 12)
                    } else {
                        let isBlank = refineText.trimmingCharacters(in: .whitespaces).isEmpty
                        Button {
                            Task { await refine() }
                        } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 26)).foregroundStyle(Theme.accentText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isBlank)
                        .opacity(isBlank ? 0.5 : 1)
                        .accessibilityLabel("Send to Apple Intelligence")
                        .padding(.trailing, -8)
                    }
                }
                .fieldBox()
                SmallPrint("Like \u{201C}keep rides close together\u{201D}, \u{201C}TRON last\u{201D} or \u{201C}lunch at noon\u{201D}.")
            }
        }
    }

    // MARK: - Start the live plan (Genie-style)

    private func startPlan() {
        let rides = availableRides.filter { selectedRideIds.contains($0.id) }
            .map { DayItinerary.Pick(id: $0.id, name: $0.name, parkId: $0.parkId) }
        let shows = availableShows.filter { selectedShowIds.contains($0.id) }
            .map { DayItinerary.Pick(id: $0.id, name: $0.name, parkId: $0.parkId) }
        let chosen = Interest.allCases.filter { interests.contains($0) }
        UserDefaults.standard.set(chosen.map(\.rawValue), forKey: Self.interestsKey)
        let plan = DayItinerary(
            day: Calendar.current.startOfDay(for: planDay), resortRaw: appState.selectedResort.rawValue,
            rides: rides, shows: shows, interests: chosen, notes: notes,
            aiOrder: aiOrderIds, aiSummary: aiSummary, extras: aiExtras)
        // Another day: keep it until then (My Day → Coming Up)
        if isFuture {
            ItineraryService.shared.saveUpcoming(plan)
            dismiss()
            return
        }
        ItineraryService.shared.start(plan)
        ItineraryService.shared.replan(viewModel: viewModel, resort: appState.selectedResort,
                                       location: nil, context: modelContext)
        dismiss()
    }

    // MARK: - Save to My Day

    private func saveToMyDay() {
        let maxOrder = (try? modelContext.fetch(FetchDescriptor<PlanItem>()))?.map(\.sortOrder).max() ?? 0
        let items = schedule.enumerated().map { i, slot in
            PlanItem(
                date: Calendar.current.startOfDay(for: planDay),
                scheduledTime: slot.lineTime,   // the time the plan shows
                title: slot.title,
                kind: slot.kind,
                rideId: slot.rideId,
                parkName: slot.parkName,
                resort: appState.selectedResort.rawValue,
                sortOrder: maxOrder + i + 1
            )
        }
        do {
            try modelContext.insertAndSave(items)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your plan", error) { saveToMyDay() }
        }
    }

    // MARK: - Helpers

    private func slotEndTime(_ slot: ScheduledSlot) -> Date {
        slot.startTime.addingTimeInterval(Double(slot.totalDurationMinutes) * 60)
    }

    /// Free time between two consecutive stops, with a nearby short-wait ride suggested to fill it.
    @ViewBuilder
    private func gapRow(after slot: ScheduledSlot, before next: ScheduledSlot) -> some View {
        let gap = PlanGapFinder.Gap(start: slotEndTime(slot), end: next.startTime)
        if gap.minutes >= PlanGapFinder.minGapMinutes {
            let plannedIds = Set(schedule.compactMap(\.rideId))
            let candidates = lastRides
                .filter { !plannedIds.contains($0.id) }
                .map { (name: $0.name, waitMinutes: $0.wait(at: gap.start)) }
            let suggestion = PlanGapFinder.fill(gap: gap, candidates: candidates)
            RowDivider(inset: PlanRowMetrics.inset)
            HStack(spacing: 10) {
                Image(systemName: "clock").type(16, .semibold).foregroundStyle(Theme.gain)
                    .frame(width: PlanRowMetrics.time, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Self.duration(gap.minutes)) free").type(16, .semibold).foregroundStyle(Theme.gain)
                    if let suggestion {
                        Text("Try \(suggestion.name), about \(suggestion.waitMinutes) min wait")
                            .type(13.5).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 46)
            .accessibilityElement(children: .combine)
        }
    }

    private func kindIcon(_ kind: String) -> String {
        switch kind {
        case "ride":   return "figure.jumprope"
        case "show":   return "theatermasks.fill"
        case "dining": return "fork.knife"
        case "break":  return "cup.and.saucer.fill"
        default:       return "note.text"
        }
    }
}

// MARK: - Pieces

/// The pages behind the rows on the first screen
private enum PickPage: Hashable { case rides, shows, interests }

private struct RideGroup: Identifiable {
    let id: String
    let park: String
    let rides: [DisplayRide]
}

private struct ShowChoice: Identifiable {
    let id: String
    let name: String
    let time: Date?
}

private enum PlanRowMetrics {
    static let time: CGFloat = 76
    static let inset: CGFloat = 86
}

/// Parky has to be credited wherever its waits show
private struct ParkyLine: View {
    var body: some View {
        Link(ParkyCredit.text, destination: ParkyCredit.url).type(13.5, .semibold).foregroundStyle(Theme.accentText)
    }
}

/// Words you can tap, in the color they're given
private struct PlainWords: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minHeight: 44).contentShape(Rectangle()).opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// One stop of the finished plan
private struct StopRow: View {
    let slot: ScheduledSlot
    let symbol: String
    let showsWalk: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(slot.lineTime.formatted(date: .omitted, time: .shortened))
                .type(15, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.accentText)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: PlanRowMetrics.time, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.title.replacingOccurrences(of: "Dining: ", with: "")).type(16, .semibold).lineLimit(2)
                if showsWalk, slot.walkMinutes > 0 {
                    Text("\(slot.walkMinutes) min walk").type(13.5).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if slot.kind == "ride" {
                WaitSquare(minutes: slot.estimatedWaitMinutes, size: 38)
            } else {
                Image(systemName: symbol).type(16, .semibold).foregroundStyle(Theme.accentText).frame(width: 38)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
    }
}

/// A ride or show with a gold tick
private struct PickRow: View {
    let title: String
    var isMustDo = false
    let isOn: Bool
    var detail: String?
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 24))
                    .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                Text(title).type(15.5, .semibold).lineLimit(2).multilineTextAlignment(.leading)
                if isMustDo {
                    Image(systemName: "star.fill").type(13).foregroundStyle(Theme.accent).accessibilityLabel("Must-Do")
                }
                Spacer(minLength: 4)
                if let detail { Text(detail).type(14).monospacedDigit().foregroundStyle(.secondary) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct PickRidesPage: View {
    let groups: [RideGroup]
    let showsWaits: Bool
    let creditsParky: Bool
    let mustDos: Set<String>
    @Binding var picked: Set<String>

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                SmallPrint(showsWaits ? "Waits are what's posted now." : "Your plan uses typical waits for that day.")
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        CardTitle(group.park)
                        ForEach(group.rides) { ride in
                            PickRow(title: ride.name, isMustDo: mustDos.contains(ride.id), isOn: picked.contains(ride.id),
                                    detail: showsWaits ? ride.waitMinutes.map { "\($0) min" } : nil) {
                                picked.formSymmetricDifference([ride.id])
                            }
                        }
                    }
                    .cardStyle()
                }
                if showsWaits, creditsParky { ParkyLine() }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .pageTitle("Rides")
    }
}

private struct PickShowsPage: View {
    let shows: [ShowChoice]
    @Binding var picked: Set<String>

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(shows) { show in
                    PickRow(title: show.name, isOn: picked.contains(show.id),
                            detail: show.time?.formatted(date: .omitted, time: .shortened)) {
                        picked.formSymmetricDifference([show.id])
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .pageTitle("Shows")
    }
}

private struct PickInterestsPage: View {
    @Binding var picked: Set<Interest>

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WrappingRow {
                    ForEach(Interest.allCases) { interest in
                        ChoiceChip(title: interest.label, symbol: interest.systemImage, isSelected: picked.contains(interest)) {
                            picked.formSymmetricDifference([interest])
                        }
                    }
                }
                SmallPrint("Your plan suggests rides like these when they're short.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .pageTitle("Interests")
    }
}
