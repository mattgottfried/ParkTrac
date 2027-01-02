import SwiftData
import SwiftUI

/// A ride's page, over the map with the ride in gold above it
struct RidePage: View {
    let screen: MapScreenState
    /// The map's day or night, which the page is outside of
    let palette: WaitsPalette
    @Environment(AppState.self) private var appState

    var body: some View {
        if let brief = screen.board.brief(screen.openRideId) {
            // Another ride is another page: its own logs, from the top
            RidePageContent(brief: brief, screen: screen, resort: appState.selectedResort, palette: palette).id(brief.id)
        }
    }
}

private struct RidePageContent: View {
    enum Sheet: String, Identifiable { case log, alert, plan, returnTime, lightning; var id: String { rawValue } }

    let brief: RideBrief
    let screen: MapScreenState
    let resort: ParkGroup
    let palette: WaitsPalette

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    /// Your logs of this ride
    @Query private var logs: [RideLog]
    /// Rides at this resort with both the posted and the real wait
    @Query private var timedLogs: [RideLog]
    /// Return times and plans saved for this ride and not used yet
    @Query private var items: [PlanItem]
    /// The hour picked on the curve; nil is now
    @State private var picked: Int?
    @State private var sheet: Sheet?
    @State private var downFor: Int?
    @State private var saveFailure: SaveFailure?
    @State private var asksToSwitch = false

    private var ride: DisplayRide { brief.ride }

    init(brief: RideBrief, screen: MapScreenState, resort: ParkGroup, palette: WaitsPalette) {
        self.brief = brief
        self.palette = palette
        self.screen = screen
        self.resort = resort
        // Every id and name this ride has had: older records keep the ones they were saved with
        let ids = RideCatalog.feedIds(of: brief.id), optionalIds = ids.map(Optional.some), raw = resort.rawValue
        let names = RideCatalog.ride(feedId: brief.id)?.names ?? [brief.name]
        // The database picks out the few records this page needs, so it opens quickly
        _logs = Query(filter: #Predicate<RideLog> { ids.contains($0.rideId) || ($0.resort == raw && names.contains($0.rideName)) })
        _timedLogs = Query(filter: #Predicate<RideLog> { $0.resort == raw && $0.waitMinutes != nil && $0.actualWaitMinutes != nil })
        _items = Query(filter: #Predicate<PlanItem> { optionalIds.contains($0.rideId) && !$0.isDone })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                HStack(spacing: 16) {
                    WaitBadge(advice: brief.advice, size: .page)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(brief.advice.headline).type(25, .bold).lineLimit(2).minimumScaleFactor(0.8)
                        Text(reason).type(15.5).foregroundStyle(WaitsPalette.soft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 14)
                .accessibilityElement(children: .combine)

                curve
                buttons.padding(.top, 16)
                lineAnyway
                actions.padding(.top, 18)
                chips.padding(.top, 18)
                extras
                if viewModel.parkyParkIds.contains(ride.parkId) || ParkyStore.shared.reliability[ride.id] != nil {
                    Link(ParkyCredit.text, destination: ParkyCredit.url).type(12).foregroundStyle(WaitsPalette.soft).padding(.top, 16)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onNavy(palette)
        // Its own sheets, outside the navy, look like the rest of the app
        .task(id: ride.status) {
            guard ride.status == "DOWN" else { downFor = nil; return }
            downFor = await WaitHistoryStore.shared.prediction(rideId: ride.id, parkGroup: resort, parkName: brief.parkName, currentStatus: ride.status).closureElapsedMinutes
        }
        .sheet(item: $sheet) { sheetContent($0).likeTheMap(palette) }
        .saveFailureAlert($saveFailure)
    }

    private var reason: String {
        guard case .down = brief.advice.call, let downFor, downFor > 0 else { return brief.advice.reason }
        return "Down for \(downFor) min so far. " + brief.advice.reason
    }

    // MARK: Top

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(brief.name).type(25, .bold, .serif).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(ParkLine.name(brief.parkName) + (brief.walk.map { ", \($0) min walk" } ?? "")).type(14.5).foregroundStyle(WaitsPalette.soft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { appState.toggleWish(brief.id) } label: { RoundIcon(name: brief.isMustDo ? "star.fill" : "star", isOn: brief.isMustDo) }
                .background(palette.raised, in: Circle())
                .accessibilityLabel(brief.isMustDo ? "Remove from Must-Do" : "Add to Must-Do")
            Button { screen.openRideId = nil } label: { RoundIcon(name: "xmark") }
                .background(palette.raised, in: Circle())
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeRide")
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .sensoryFeedback(.selection, trigger: brief.isMustDo)
    }

    // MARK: Today's line

    private var schedule: [ParkScheduleDay] {
        viewModel.currentParks.first { $0.id == ride.parkId }.map { viewModel.todaySchedule(for: $0) } ?? []
    }

    private var day: [RideAdvice.Hour] {
        let opens = schedule.filter { !$0.isTicketedEvent && !$0.isExtraHours }.compactMap(\.openingDate).min()
        let first = opens.map { Calendar.current.component(.hour, from: $0) } ?? 9, last = RideBoard.lastHour(schedule, now: WaitClock.now)
        let waits = RideOutlooks.shared.hours[ride.id] ?? [:]
        return first > last ? [] : (first...last).compactMap { hour in waits[hour].map { .init(hour: hour, wait: $0) } }
    }

    @ViewBuilder private var curve: some View {
        let day = day, now = WaitClock.hour
        if day.count >= 3, brief.advice.call != .closed {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Waits today").type(14.5, .semibold)
                    Spacer()
                    Text(WaitCurve.reading(day, picked: picked, now: now, current: brief.advice.wait)).type(14.5, .semibold).monospacedDigit().foregroundStyle(WaitsPalette.gold)
                }
                .accessibilityHidden(true)
                WaitCurve(hours: day, now: now, best: brief.bestHour, picked: $picked)
            }
            .padding(.top, 18)
        }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 10) {
            RideMainButton(brief: brief, screen: screen, isWide: true)
            Button { sheet = .log } label: { Text("Rode It").type(17, .semibold).padding(.horizontal, 20) }
                .buttonStyle(WaitsButtonStyle(isQuiet: true, height: 52))
                .accessibilityIdentifier("rodeIt")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// For a ride that's better later: joining the line now is still up to you
    @ViewBuilder private var lineAnyway: some View {
        if RideActions.offersLineAnyway(brief.advice, timing: appState.activeTimerRideId, id: ride.id) {
            Button {
                if appState.activeTimerRideId == nil { RideActions.startLine(brief, appState: appState) } else { asksToSwitch = true }
            } label: {
                Text("In line already? Start the timer")
                    .type(14.5, .semibold)
                    .foregroundStyle(WaitsPalette.gold)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lineAnyway")
            .confirmationDialog("Stop timing \(appState.timerRideName)?", isPresented: $asksToSwitch, titleVisibility: .visible) {
                Button("Get in Line Here") { RideActions.startLine(brief, appState: appState) }
                Button("Keep Timing It", role: .cancel) {}
            } message: {
                Text("You can be in one line at a time.")
            }
        }
    }

    private var actions: some View {
        let today = items.filter { Calendar.current.isDateInToday($0.date) }
        let booked = today.first { $0.kind == "ll" || $0.kind == "aap" }, isPlanned = today.contains { $0.kind == "ride" }
        return HStack(alignment: .top, spacing: 4) {
            if showsReturnPass {
                action(resort.returnPassNames.section, "bolt", value: returnPassValue, isOn: LightningLaneWatchService.shared.watch(for: ride.id) != nil) { sheet = .lightning }
            }
            if brief.alertAt == nil {
                action("Wait alert", "bell", value: "Off") { sheet = .alert }
            } else {
                Menu {
                    Button("Change", systemImage: "slider.horizontal.3") { sheet = .alert }
                    Button("Turn Off", systemImage: "bell.slash", role: .destructive, action: turnOffAlert)
                } label: { face("Wait alert", "bell.fill", value: "At \(brief.alertAt ?? 0) min", isOn: true) }
            }
            action("My Day", "calendar", value: isPlanned ? "Added" : "Add", isOn: isPlanned) { sheet = .plan }
            // Quick Queue has no return times; at SeaWorld only RAP does
            if resort != .seaworld || appState.hasRAP {
                action("Return time", "clock", value: booked?.llReturnStart.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Save", isOn: booked != nil) { sheet = .returnTime }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Plain Universal Express has no return time to book or watch for
    private var showsReturnPass: Bool {
        (ride.multiPass != nil || ride.singlePass != nil) && ReturnTimeAvailability.showsReturnTime(resort: resort, expressType: appState.universalExpressType)
    }

    private var returnPassValue: String {
        if LightningLaneWatchService.shared.watch(for: ride.id) != nil { return "Watching" }
        guard let pass = ride.multiPass ?? ride.singlePass else { return "" }
        switch pass.state {
        case .available:       return pass.returnStart.map { $0.formatted(date: .omitted, time: .shortened) } ?? "Available"
        case .temporarilyFull: return "Full for now"
        case .soldOut:         return "Sold out"
        case .unknown:         return "See times"
        }
    }

    private func action(_ name: String, _ symbol: String, value: String, isOn: Bool = false, act: @escaping () -> Void) -> some View {
        Button(action: act) { face(name, symbol, value: value, isOn: isOn) }.buttonStyle(.plain)
    }

    private func face(_ name: String, _ symbol: String, value: String, isOn: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isOn ? WaitsPalette.onGold : WaitsPalette.ink)
                .frame(width: 48, height: 48)
                .background(isOn ? WaitsPalette.gold : palette.raised, in: Circle())
                .padding(.bottom, 3)
            Text(name).type(13, .semibold).foregroundStyle(WaitsPalette.ink)
            Text(value).type(12.5).foregroundStyle(WaitsPalette.soft)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
    }

    private func turnOffAlert() {
        do { try RideActions.clearAlert(ride.id, context: context) } catch {
            saveFailure = SaveFailure("Your change", error, hint: "The alert is still on.") { turnOffAlert() }
        }
    }

    // MARK: Facts

    private var chips: some View {
        WrappingRow(spacing: 8) {
            ForEach(facts, id: \.self) { fact in
                Text(fact).type(13.5).padding(.horizontal, 12).padding(.vertical, 6).background(palette.raised, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
        }
    }

    private var facts: [String] {
        var facts: [String] = []
        switch viewModel.waitTrends[ride.id] {
        case .rising:  facts.append("Getting longer just now")
        case .falling: facts.append("Getting shorter just now")
        case nil:      break
        }
        if let info = RideMetadata.info(for: ride.name, resort: resort) {
            facts.append(HeightFormat.inches(info).map { "\($0) in to ride" } ?? (info.isHeightConfirmed ? "Any height" : "Height not confirmed"))
            facts.append(info.thrill.rawValue)
            if let indoors = info.indoors { facts.append(indoors ? "Indoors" : "Outdoors") }
        }
        if let single = ride.singleRiderWait, ride.isOperating {
            facts.append("Single rider \(single) min")
        } else if RideMetadata.hasSingleRider(name: ride.name, resort: resort) {
            facts.append("Single rider line")
        }
        let logs = logs.filter { $0.isOf(rideId: ride.id, named: ride.name) }
        if !logs.isEmpty {
            let first = FirstRidden.date(logs.map(\.riddenAt)).map { ", first \($0.formatted(.dateTime.month(.wide).year()))" } ?? ""
            facts.append("Ridden \(logs.count == 1 ? "once" : "\(logs.count) times")\(first)")
        }
        if let real = realWait {
            facts.append("You usually wait \(abs(real)) min \(real < 0 ? "less" : "more")")
        }
        if let record = ParkyStore.shared.reliability[ride.id] { facts.append("Running \(Int(record.uptimePct.rounded()))% of the time") }
        facts += RideSensory.flags(for: ride.name).labels
        return facts
    }

    /// Your own timed waits against the posted ones: minutes more (or less, below zero)
    private var realWait: Int? {
        guard ride.isOperating, let posted = ride.waitMinutes, posted > 0 else { return nil }
        let timed = timedLogs.compactMap { log in
            log.waitMinutes.flatMap { posted in log.actualWaitMinutes.map { WaitReality.Timed(rideId: log.rideId, posted: posted, actual: $0) } }
        }
        guard let adjustment = WaitReality.adjustment(for: ride.id, timed: timed), adjustment.isWorthShowing(posted: posted) else { return nil }
        return adjustment.actual(posted: posted) - posted
    }

    // MARK: Ways in

    @ViewBuilder private var extras: some View {
        if let other = alternate {
            block {
                switch other {
                case .singleRider:
                    blockTitle("There’s a single rider line")
                    blockText("It’s usually much shorter, but you won’t sit together. Ask at the entrance.")
                case .similarRide(let name, let wait):
                    blockTitle("Or try \(name)")
                    blockText("A similar ride with a \(wait) min wait right now.")
                    if let found = viewModel.allRides.first(where: { $0.parkId == ride.parkId && $0.name == name }) {
                        Button { screen.openRideId = found.id } label: { Text("See It").type(15, .bold).padding(.horizontal, 20) }
                            .buttonStyle(WaitsButtonStyle(isQuiet: true)).padding(.top, 4)
                    }
                }
            }
        }
        // DAS / AAP / RAP: get the time there, then log the return here in one tap
        if let pass = AccessPass.held(at: resort), ride.isOperating { block { accessPass(pass) } }
    }

    private var alternate: AlternateRideSuggestion.Kind? {
        AlternateRideSuggestion.suggest(
            rideName: ride.name, waitMinutes: ride.waitMinutes, isOperating: ride.isOperating,
            candidates: viewModel.allRides.filter { $0.parkId == ride.parkId && $0.id != ride.id }
                .map { (name: $0.name, waitMinutes: $0.waitMinutes, isOperating: $0.isOperating) },
            resort: resort)
    }

    @ViewBuilder private func accessPass(_ pass: AccessPass) -> some View {
        blockTitle(pass.label)
        if let saved = items.first(where: { $0.kind == "aap" && Calendar.current.isDateInToday($0.date) }), let start = saved.llReturnStart {
            blockText("Return saved for \(start.formatted(date: .omitted, time: .shortened)). You’ll get a reminder when it opens. Mark it done in My Day after you ride.")
        } else {
            blockText("\(pass.isBookedInApp ? "Book now" : "Take your RAP sheet to the ride entrance now") to return \(pass.returnPhrase(postedWait: ride.waitMinutes)).")
            HStack(spacing: 8) {
                if pass.isBookedInApp {
                    Button { pass.bookingApp.open() } label: { Text("Book in \(pass.bookingAppName)").type(15, .semibold).padding(.horizontal, 16) }
                        .buttonStyle(WaitsButtonStyle(isQuiet: true))
                }
                Button { logAccessPass(pass) } label: { Text(pass.isBookedInApp ? "I Booked It" : "I Got a Time").type(15, .bold).padding(.horizontal, 16) }
                    .buttonStyle(WaitsButtonStyle())
            }
            .padding(.top, 4)
        }
    }

    private func logAccessPass(_ pass: AccessPass) {
        do {
            _ = try ReturnTimeLogger.logAccessPassNow(pass, rideId: ride.id, rideName: ride.name, parkName: brief.parkName, resort: resort,
                                                  postedWait: ride.waitMinutes, context: context)
        } catch {
            saveFailure = SaveFailure("Your return time", error, hint: "") { logAccessPass(pass) }
        }
    }

    private func block<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.top, 14)
    }
    private func blockTitle(_ text: String) -> some View { Text(text).type(16.5, .semibold) }
    private func blockText(_ text: String) -> some View { Text(text).type(14.5).foregroundStyle(WaitsPalette.soft).fixedSize(horizontal: false, vertical: true) }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .log:
            LogRideSheet(ride: ride, parkName: brief.parkName, resort: resort.rawValue).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        case .alert:
            SetAlertSheet(ride: ride)
        case .plan:
            AddPlanItemView(resort: resort.rawValue, prefillRide: ride, prefillPark: brief.parkName)
        case .returnTime:
            BookReturnTimeSheet(ride: ride, parkGroup: resort, parkName: brief.parkName).presentationDetents([.medium]).presentationDragIndicator(.visible)
        case .lightning:
            NavigationStack {
                ScrollView { LightningLaneSection(ride: ride, parkName: brief.parkName, resort: resort).padding(20) }
                    .navigationTitle(resort.returnPassNames.section)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.sheet = nil } } }
            }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

/// Left to right, onto as many rows as it takes
struct WrappingRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = place(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.map { $0.frame.maxX }.max() ?? 0, height: rows.map { $0.frame.maxY }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for item in place(subviews, in: bounds.width) {
            subviews[item.index].place(at: CGPoint(x: bounds.minX + item.frame.minX, y: bounds.minY + item.frame.minY), proposal: ProposedViewSize(item.frame.size))
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> [(index: Int, frame: CGRect)] {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        return subviews.indices.map { index in
            let wanted = subviews[index].sizeThatFits(.unspecified)
            let size = wanted.width > width ? subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) : wanted
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            defer { x += size.width + spacing; row = max(row, size.height) }
            return (index, CGRect(origin: CGPoint(x: x, y: y), size: size))
        }
    }
}
