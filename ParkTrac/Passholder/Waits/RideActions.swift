import SwiftData
import SwiftUI

/// Getting in line, logging the ride, and being told about it. The ride card and the ride page
/// share these, so a button does the same thing in both places.
@MainActor
enum RideActions {
    // MARK: In line

    static func startLine(_ brief: RideBrief, appState: AppState) {
        let start = Date(), ride = brief.ride
        appState.activeTimerRideId = ride.id
        appState.activeTimerStart = start
        appState.timerRideName = ride.name
        appState.timerPostedMinutes = ride.waitMinutes ?? 0
        appState.timerResort = ride.parkId   // the timer keeps the park's id here
        LiveActivityManager.startWaitTimer(rideName: ride.name, parkName: brief.parkName, startedAt: start,
                                           postedMinutes: ride.waitMinutes ?? 0, rideId: ride.id, resortRaw: appState.selectedResort.rawValue)
    }

    /// The main button asks for an alert when a ride is better later. You can still join the line
    /// now, so the timer stays in reach (pure).
    static func offersLineAnyway(_ advice: RideAdvice, timing: String?, id: String) -> Bool {
        if case .later = advice.call { return timing != id }
        return false
    }

    /// Logs the ride with how long you really waited. The timer keeps running if it can't be saved.
    static func finishLine(_ brief: RideBrief, appState: AppState, viewModel: WaitTimesViewModel, context: ModelContext) throws {
        let posted = appState.timerPostedMinutes, resort = appState.selectedResort.rawValue
        let waited = appState.activeTimerStart.map { max(1, Int(Date().timeIntervalSince($0) / 60)) }
        let log = RideLog(rideId: brief.id, rideName: brief.name, parkId: brief.ride.parkId, parkName: brief.parkName, resort: resort, riddenAt: .now,
                          waitMinutes: posted == 0 ? nil : posted, actualWaitMinutes: waited, notes: "",
                          wasGoodTimeDeal: GoodTimeService.shared.deal(for: brief.id) != nil,
                          wasNearRopeDrop: isNearRopeDrop(parkId: brief.ride.parkId, viewModel: viewModel))
        try context.insertAndSave(log)
        appState.clearTimer()
        RideMilestoneService.checkMilestones(rideId: brief.id, rideName: brief.name, resort: resort, context: context)
    }

    /// Within 15 minutes of the park opening, for the Rope Dropper badge
    static func isNearRopeDrop(parkId: String, riddenAt: Date = .now, viewModel: WaitTimesViewModel) -> Bool {
        guard let park = viewModel.currentParks.first(where: { $0.id == parkId }) else { return false }
        let opens = viewModel.schedule(for: park, on: riddenAt).first { !$0.isExtraHours && !$0.isTicketedEvent }?.openingDate
        return RopeDropLogging.isNearOpen(riddenAt: riddenAt, openTime: opens)
    }

    // MARK: Alerts

    /// One alert per ride. The new one is saved first, so if that fails the old one still stands.
    static func setAlert(_ ride: DisplayRide, parkName: String?, at minutes: Int, resort: ParkGroup, context: ModelContext) throws {
        let id = ride.id, ids = RideCatalog.feedIds(of: ride.id)
        let old = try context.fetch(FetchDescriptor<RideAlert>(predicate: #Predicate { ids.contains($0.rideId) }))
        try context.insertAndSave(RideAlert(rideId: id, rideName: ride.name, thresholdMinutes: minutes,
                                            parkId: ride.parkId, parkName: parkName, resort: resort))
        if !old.isEmpty {
            for alert in old { context.delete(alert) }
            context.saveOrLog("a replaced wait alert")
        }
        Task {
            await NotificationService.shared.requestAuthorization()
            InstantAlertsService.shared.watchesChanged()
        }
    }

    static func clearAlert(_ rideId: String, context: ModelContext) throws {
        let ids = RideCatalog.feedIds(of: rideId)
        let set = try context.fetch(FetchDescriptor<RideAlert>(predicate: #Predicate { ids.contains($0.rideId) && $0.isActive }))
        for alert in set { alert.isActive = false }
        do {
            try RecordSaving.save(context)
        } catch {
            for alert in set { alert.isActive = true }   // still set, so don't say otherwise
            throw error
        }
        InstantAlertsService.shared.watchesChanged()
    }
}

// MARK: - The main button

/// The one thing to do about a ride: get in line, say you're on, or be told when it's time.
struct RideMainButton: View {
    let brief: RideBrief
    let screen: MapScreenState
    /// Full width on the ride page
    var isWide = false

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.modelContext) private var context
    @State private var asksToSwitch = false
    @State private var saveFailure: SaveFailure?

    enum Job: Equatable {
        case getInLine, on, logged, tellAt(Int), toldAt, tellWhenBack, toldWhenBack

        var isTold: Bool { self == .toldAt || self == .toldWhenBack }
        var isDone: Bool { self == .logged || isTold }
    }

    static func job(for brief: RideBrief, isTiming: Bool, isLogged: Bool) -> Job {
        if isTiming { return .on }
        if isLogged { return .logged }
        switch brief.advice.call {
        case .later:
            return brief.alertAt != nil ? .toldAt : .tellAt(brief.advice.alertAt ?? 30)
        case .down, .closed:
            return brief.isWatchingReopen ? .toldWhenBack : .tellWhenBack
        case .go, .unsure, .lastChance, .open, .unposted, .noSignal:
            return .getInLine
        }
    }

    private var job: Job {
        Self.job(for: brief, isTiming: appState.activeTimerRideId == brief.id, isLogged: screen.justLogged.contains(brief.id))
    }

    private func label(_ job: Job) -> String {
        switch job {
        case .getInLine:             return "I’m in Line"
        case .on:                    return "I’m On"
        case .logged:                return "Logged"
        case .tellAt(let minutes):   return isWide ? "Tell Me When It Drops" : "Tell Me at \(minutes) min"
        case .tellWhenBack:          return brief.ride.status == "DOWN" ? "Tell Me When It’s Back" : "Tell Me When It Opens"
        case .toldAt, .toldWhenBack: return "We’ll Tell You"
        }
    }

    var body: some View {
        let job = job
        Button { act(job) } label: {
            Text(label(job))
                .type(isWide ? 17 : 15, .bold)
                .padding(.horizontal, isWide ? 12 : 20)
                .frame(maxWidth: isWide ? .infinity : nil)
                .contentTransition(.opacity)
        }
        .buttonStyle(WaitsButtonStyle(isQuiet: job.isDone, height: isWide ? 52 : 44))
        .disabled(job == .logged)
        .sensoryFeedback(.success, trigger: job) { (_: Job, new: Job) -> Bool in new.isDone || new == .on }
        .accessibilityHint(job.isTold ? "Turns the alert off" : "")
        .accessibilityIdentifier("rideMainButton")
        .confirmationDialog("Stop timing \(appState.timerRideName)?", isPresented: $asksToSwitch, titleVisibility: .visible) {
            Button("Get in Line Here") { RideActions.startLine(brief, appState: appState) }
            Button("Keep Timing It", role: .cancel) {}
        } message: {
            Text("You can be in one line at a time.")
        }
        .saveFailureAlert($saveFailure)
    }

    private func act(_ job: Job) {
        do {
            switch job {
            case .getInLine:
                if appState.activeTimerRideId == nil { RideActions.startLine(brief, appState: appState) } else { asksToSwitch = true }
            case .on:
                try RideActions.finishLine(brief, appState: appState, viewModel: viewModel, context: context)
                screen.noteLogged(brief.id)
            case .logged:
                break
            case .tellAt(let minutes):
                try RideActions.setAlert(brief.ride, parkName: brief.parkName, at: minutes, resort: appState.selectedResort, context: context)
            case .toldAt:
                try RideActions.clearAlert(brief.id, context: context)
            case .tellWhenBack:
                ReopenWatchService.shared.add(ride: brief.ride, parkName: brief.parkName, resort: appState.selectedResort)
            case .toldWhenBack:
                ReopenWatchService.shared.remove(rideId: brief.id)
            }
        } catch {
            saveFailure = SaveFailure(job == .on ? "Your ride" : "Your alert", error, hint: job == .on ? "The timer is still running." : "") { act(job) }
        }
    }
}

/// Long-press on a ride, in the card deck and the list
struct RideMenu: View {
    let brief: RideBrief
    let screen: MapScreenState
    @Environment(AppState.self) private var appState

    var body: some View {
        Button(brief.isMustDo ? "Remove from Must-Do" : "Add to Must-Do", systemImage: brief.isMustDo ? "star.slash" : "star") { appState.toggleWish(brief.id) }
        Button("Add to My Day", systemImage: "calendar.badge.plus") { screen.rideAction = .addToPlan(brief.ride) }
        Button("Set Wait Alert", systemImage: "bell.badge") { screen.rideAction = .alert(brief.ride) }
        Button("Details & Rode It", systemImage: "info.circle") { screen.openRideId = brief.id }
        // Switching lines is asked about on the ride's page
        if appState.activeTimerRideId == nil, RideActions.offersLineAnyway(brief.advice, timing: nil, id: brief.id) {
            Button("I’m in Line", systemImage: "stopwatch") { RideActions.startLine(brief, appState: appState) }
        }
        if appState.activeTimerRideId == brief.id {
            Button("Stop the Line Timer", systemImage: "stopwatch", role: .destructive) { appState.clearTimer() }
        }
    }
}
