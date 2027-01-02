import SwiftUI
import SwiftData

struct BookReturnTimeSheet: View {
    let ride: DisplayRide
    let parkGroup: ParkGroup
    let parkName: String

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @State private var passKind: PassKind = .ll
    @State private var returnStart = Date()
    /// The time filled in from the wait now, until it's changed
    @State private var filledIn: Date?
    @State private var trackNextBooking = false
    @State private var nextBookingAt = Date().addingTimeInterval(5400)
    @State private var saveFailure: SaveFailure?

    /// Commonly-cited modern Lightning Lane re-booking interval (90 min),
    /// presented as an editable estimate — not asserted as authoritative.
    private static let nextBookingInterval: TimeInterval = 90 * 60

    private var isOpenEnded: Bool { passKind == .das || passKind == .aap || passKind == .rap }

    private var returnEnd: Date {
        isOpenEnded
            ? .distantFuture
            : returnStart.addingTimeInterval(3600)
    }

    enum PassKind: String, Identifiable {
        case ll          = "Lightning Lane"
        case das         = "DAS"
        case expressNow  = "Express Now"
        case aap         = "AAP"
        case rap         = "RAP"
        var id: Self { self }
    }

    private var availableKinds: [PassKind] {
        switch parkGroup {
        case .disney:
            var kinds: [PassKind] = []
            if appState.hasLightningLane { kinds.append(.ll) }
            if appState.hasDAS { kinds.append(.das) }
            return kinds
        case .universal:
            var kinds: [PassKind] = []
            if appState.universalExpressType == .expressNow { kinds.append(.expressNow) }
            if appState.hasAAP { kinds.append(.aap) }
            return kinds
        case .seaworld:
            // Quick Queue has no return times, so only RAP (without it the Return button is hidden)
            return appState.hasRAP ? [.rap] : []
        }
    }

    /// "Disney app"
    private var appName: String {
        switch parkGroup {
        case .disney:    return "Disney app"
        case .universal: return "Universal app"
        case .seaworld:  return "SeaWorld app"
        }
    }

    private var startDetail: String? {
        guard isOpenEnded, let wait = ride.waitMinutes, filledIn == returnStart else { return nil }
        return "From the \(wait) min wait now"
    }

    /// Where the time came from, and the reminder that's coming (none for a time that's already here)
    private var explanation: String {
        let source = passKind == .rap ? "For a time you've already been given at the ride entrance." : "For a time you've already booked in the \(appName)."
        if isOpenEnded { return returnStart > .now ? source + " We'll remind you when it opens." : source }
        return source + " We'll remind you 10 minutes before it closes."
    }

    var body: some View {
        let kinds = availableKinds
        RideSheetPage(title: "Return Time", subtitle: ride.name) {
            if kinds.count > 1 {
                CapsulePicker(choices: kinds.map { (value: $0, title: $0.rawValue) }, selection: $passKind)
            }
            VStack(spacing: 0) {
                RideSheetRow(title: "You can ride from", detail: startDetail) {
                    DatePick(label: "You can ride from", date: $returnStart, parts: .hourAndMinute)
                }
                RowDivider()
                RideSheetRow(title: "Until", value: isOpenEnded ? "Park close" : returnEnd.formatted(date: .omitted, time: .shortened))
            }
            .rideSheetCard()
            if !isOpenEnded { nextBooking }
            SmallPrint(explanation)
            if passKind == .expressNow { SmallPrint("You can use Express Now once per ride.") }
            if trackNextBooking && !isOpenEnded {
                SmallPrint("The next booking time is an estimate. Check it in the \(appName).")
            }
        } footer: {
            Button("Save Return Time") { save() }
                .buttonStyle(.wideGold)
                .accessibilityIdentifier("saveReturnTime")
        }
        .saveFailureAlert($saveFailure)
        .onAppear {
            // With no pass set up in Settings, this resort's own name for a timed return
            passKind = availableKinds.first ?? (parkGroup == .universal ? .expressNow : .ll)
            applyDefaultReturn()
            nextBookingAt = returnStart.addingTimeInterval(Self.nextBookingInterval)
        }
        .onChange(of: passKind) { _, _ in applyDefaultReturn() }
        .onChange(of: returnStart) { _, newValue in
            // Keep the estimate in step with the return time until the
            // user opts in — once enabled, their edits are preserved.
            if !trackNextBooking {
                nextBookingAt = newValue.addingTimeInterval(Self.nextBookingInterval)
            }
        }
    }

    private var nextBooking: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $trackNextBooking.animation()) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Count down to my next booking").type(17)
                    Text("About 90 min after this return opens").type(13.5).foregroundStyle(.secondary)
                }
            }
            .tint(Theme.gain)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            if trackNextBooking {
                RowDivider()
                RideSheetRow(title: "Next booking") {
                    DatePick(label: "Next booking", date: $nextBookingAt, parts: .hourAndMinute)
                }
            }
        }
        .rideSheetCard()
    }

    /// DAS/AAP return times come from the current standby wait (per-pass rule in
    /// `AccessPass.returnDelayMinutes`); timed passes default to now. Either is editable.
    private func applyDefaultReturn() {
        switch passKind {
        case .aap: returnStart = AccessPass.aap.estimatedReturn(postedWait: ride.waitMinutes)
        case .das: returnStart = AccessPass.das.estimatedReturn(postedWait: ride.waitMinutes)
        case .rap: returnStart = AccessPass.rap.estimatedReturn(postedWait: ride.waitMinutes)
        case .ll, .expressNow: returnStart = Date()
        }
        filledIn = returnStart
    }

    private func save() {
        // PlanItem + Live Activity + reminder (return-open for DAS/AAP, closing-soon for timed)
        do {
            try ReturnTimeLogger.log(
                passLabel: passKind.rawValue,
                isOpenEnded: isOpenEnded,
                rideId: ride.id,
                rideName: ride.name,
                parkName: parkName,
                resort: parkGroup.rawValue,
                returnStart: returnStart,
                returnEnd: returnEnd,
                context: context
            )
        } catch {
            saveFailure = SaveFailure("Your return time", error) { save() }
            return
        }
        // Optional concurrent "next booking eligibility" countdown (LL / Express
        // Now only). Runs alongside the return-time activity — ActivityKit
        // supports multiple concurrent activities from one app.
        if trackNextBooking && !isOpenEnded && nextBookingAt > .now {
            LiveActivityManager.startNextBooking(rideName: ride.name, eligibleAt: nextBookingAt,
                                                 resortRaw: parkGroup.rawValue)
        }
        dismiss()
    }
}
