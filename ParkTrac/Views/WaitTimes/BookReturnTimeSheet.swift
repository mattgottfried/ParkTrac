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
        var icon: String {
            switch self {
            case .ll, .expressNow: return "bolt.fill"
            case .das, .aap, .rap: return "figure.roll"
            }
        }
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

    var body: some View {
        NavigationStack {
            Form {
                if availableKinds.count > 1 {
                    Section {
                        Picker("Pass type", selection: $passKind) {
                            ForEach(availableKinds) { kind in
                                Label(kind.rawValue, systemImage: kind.icon).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }

                Section {
                    DatePicker("Return time", selection: $returnStart, displayedComponents: .hourAndMinute)
                    if !isOpenEnded {
                        HStack {
                            Text("Closes")
                            Spacer()
                            Text(returnStart.addingTimeInterval(3600), style: .time)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(ride.name)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if isOpenEnded {
                            Text("\(passKind.rawValue) return times are valid until park close — no expiry window.")
                        } else {
                            Text("Your window closes 1 hour after the return time. You'll get a notification 10 minutes before it closes.")
                        }
                        if passKind == .expressNow {
                            Text("Express Now allows one use per ride.")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.caption)
                }

                if !isOpenEnded {
                    Section {
                        Toggle("Track next booking eligibility", isOn: $trackNextBooking)
                        if trackNextBooking {
                            DatePicker("Eligible at", selection: $nextBookingAt, displayedComponents: .hourAndMinute)
                        }
                    } footer: {
                        if trackNextBooking {
                            Text("Estimated next Lightning Lane booking time (default: 90 min after your return time). This is an estimate — always verify eligibility in the official app.")
                                .font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Log Return Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .saveFailureAlert($saveFailure)
            .onAppear {
                passKind = availableKinds.first ?? .ll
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
