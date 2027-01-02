import SwiftUI
import SwiftData

struct SetAlertSheet: View {
    let ride: DisplayRide
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @State private var threshold = 30
    @State private var saveFailure: SaveFailure?

    var body: some View {
        NavigationStack {
            Form {
                Section("Notify me when wait drops to:") {
                    Picker("Threshold", selection: $threshold) {
                        ForEach([10, 15, 20, 30, 45, 60], id: \.self) { m in
                            Text("\(m) minutes").tag(m)
                        }
                    }
                    .pickerStyle(.wheel)
                }
                Section {
                    Text("You'll get a notification the next time \(ride.name)'s wait drops to \(threshold) minutes or less.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Set Alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set Alert") { saveAlert() }
                }
            }
            .saveFailureAlert($saveFailure)
        }
        .presentationDetents([.medium])
    }

    private func saveAlert() {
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
