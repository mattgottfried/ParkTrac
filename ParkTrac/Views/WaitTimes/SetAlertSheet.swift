import SwiftUI
import SwiftData

struct SetAlertSheet: View {
    let ride: DisplayRide
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    /// The number tapped; nil = the one picked for you
    @State private var tapped: Int?
    @State private var saveFailure: SaveFailure?

    private var waitNow: Int? { ride.isOperating ? ride.waitMinutes : nil }

    /// Only waits below the one now: any other would alert right away
    private var choices: [Int] {
        let all = [10, 15, 20, 30, 45, 60]
        guard let waitNow else { return all }
        return all.filter { $0 < waitNow }
    }

    /// 30, or the nearest below it
    private var threshold: Int? {
        if let tapped, choices.contains(tapped) { return tapped }
        return choices.last { $0 <= 30 }
    }

    var body: some View {
        let chosen = threshold
        RideSheetPage(title: "Wait Alert", subtitle: ride.name + (waitNow.map { ", \($0) min now" } ?? "")) {
            if let chosen {
                VStack(alignment: .leading, spacing: 10) {
                    PageSection("Tell me when it drops to")
                    WrappingRow(spacing: 8) {
                        ForEach(choices, id: \.self) { minutes in
                            ChoiceChip(title: "\(minutes)", isSelected: minutes == chosen) { tapped = minutes }
                                .accessibilityLabel("\(minutes) minutes")
                        }
                    }
                }
                SmallPrint("You'll get one notification, the next time the wait is \(chosen) min or less.")
            } else {
                InlineNotice(text: "The wait is already \(waitNow ?? 0) min. Alerts go down to 10 min, so there's nothing to wait for.")
            }
        } footer: {
            Button("Set Alert") { saveAlert() }
                .buttonStyle(.wideGold)
                .disabled(chosen == nil)
                .accessibilityIdentifier("setAlert")
        }
        .saveFailureAlert($saveFailure)
        .onAppear(perform: pickCurrent)
    }

    /// Changing an alert starts from the one that's set
    private func pickCurrent() {
        guard tapped == nil else { return }
        let rideIds = RideCatalog.feedIds(of: ride.id)
        let alerts = (try? context.fetch(FetchDescriptor<RideAlert>(predicate: #Predicate { rideIds.contains($0.rideId) && $0.isActive }))) ?? []
        tapped = alerts.first?.thresholdMinutes
    }

    private func saveAlert() {
        guard let threshold else { return }
        let parkName = viewModel.currentParks.first { $0.id == ride.parkId }?.name
        let alert = RideAlert(rideId: ride.id, rideName: ride.name, thresholdMinutes: threshold,
                              parkId: ride.parkId, parkName: parkName, resort: appState.selectedResort)
        do {
            let rideIds = RideCatalog.feedIds(of: ride.id)
            let replaced = try context.fetch(FetchDescriptor<RideAlert>(predicate: #Predicate { rideIds.contains($0.rideId) }))
            // The new one first: if it can't be saved, the alert that's already set still stands
            try context.insertAndSave(alert)
            if !replaced.isEmpty {
                for old in replaced { context.delete(old) }
                context.saveOrLog("a replaced wait alert")
            }
        } catch {
            saveFailure = SaveFailure("Your alert", error) { saveAlert() }
            return
        }
        Task {
            await NotificationService.shared.requestAuthorization()
            InstantAlertsService.shared.watchesChanged()
        }
        dismiss()
    }
}
