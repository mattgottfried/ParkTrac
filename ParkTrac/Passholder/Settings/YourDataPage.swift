import SwiftUI
import SwiftData

/// How the storage did this launch, in words
enum StorageWords {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// For the row in Settings
    static var summary: String {
        switch PersistenceController.storageMode {
        case .cloud:     return "iCloud sync is on, version \(version)"
        case .localOnly: return "Only on this phone, version \(version)"
        case .inMemory:  return "Changes won't be saved right now"
        }
    }

    /// What didn't open this launch, and what that means. Empty when everything did.
    static var notes: [String] {
        let report = PersistenceController.report
        var notes: [String] = []
        switch report.user {
        case .cloud: break
        case .localOnly: notes.append("iCloud is unavailable, so your data is stored on this device only.")
        case .inMemory: notes.append("Your saved data couldn't be opened, so changes made this session will not be saved. Nothing was deleted: ThrillTrack tries again each time it starts. Close the app completely, check that your device has free storage, then open it again.")
        }
        switch report.telemetry {
        case .onDevice: break
        case .startedOver: notes.append("The wait-time history on this device couldn't be read, so a new one was started. Your rides, plans and ratings aren't affected.")
        case .inMemory: notes.append("The wait-time history on this device couldn't be opened, so waits aren't being recorded right now. Your rides, plans and ratings aren't affected.")
        }
        return notes
    }
}

/// iCloud, the exports, and the ways to start over
struct YourDataPage: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @State private var asksToReset = false
    @State private var asksToClear = false
    @State private var saveFailure: SaveFailure?

    var body: some View {
        SettingsScroll(title: "Your Data") {
            StorageCard()
            ExportsCard()
            startOver
        }
        .saveFailureAlert($saveFailure)
    }

    private var startOver: some View {
        VStack(alignment: .leading, spacing: 9) {
            CardTitle("Start over")
            Button(action: showWelcome) { CardRow(title: "Show the Welcome Screen") }
                .buttonStyle(.plain)
            RowDivider()
            eraseRow("Clear Wait History", "Only on this phone. Predictions rebuild as you use the app.") { asksToClear = true }
                .confirmationDialog("Clear Wait History?", isPresented: $asksToClear, titleVisibility: .visible) {
                    Button("Clear History", role: .destructive) { clearWaitHistory() }
                } message: {
                    Text("Deletes recorded wait-time snapshots and downtime on this device. Community baselines are unaffected, and your rides, plans and ratings are kept.")
                }
            RowDivider()
            eraseRow("Reset Restaurants Tried", "Clears every tick and rating. Notes, photos and reservations stay.") { asksToReset = true }
                .confirmationDialog("Reset Restaurants Tried?", isPresented: $asksToReset, titleVisibility: .visible) {
                    Button("Reset All Restaurants", role: .destructive) { resetRestaurants() }
                } message: {
                    Text(PersistenceController.storageMode == .cloud
                         ? "Marks every restaurant as not visited and clears both ratings on all devices signed in to this Apple ID. This can't be undone."
                         : "Marks every restaurant as not visited and clears both ratings. This can't be undone.")
                }
        }
        .cardStyle()
    }

    private func eraseRow(_ title: String, _ detail: String, action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) {
            CardRow(title: title, detail: detail) {
                Image(systemName: "trash").type(18).foregroundStyle(Theme.loss).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
    }

    /// Settings closes first: the welcome screen can't open over it
    private func showWelcome() {
        DeepLinkRouter.shared.showSettings = false
        let state = appState
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            state.hasCompletedOnboarding = false
        }
    }

    /// Local telemetry only (WaitTimeRecord / DowntimeRecord live in the non-synced store)
    private func clearWaitHistory() {
        do {
            // Its own context, so this can't touch anything else waiting to be saved
            let telemetry = ModelContext(context.container)
            try telemetry.delete(model: WaitTimeRecord.self)
            try telemetry.delete(model: DowntimeRecord.self)
            try RecordSaving.save(telemetry)
            Task { await WaitHistoryStore.shared.reset() }
        } catch {
            saveFailure = SaveFailure("Your change", error, hint: "Your wait history wasn't cleared.") { clearWaitHistory() }
        }
    }

    private func resetRestaurants() {
        do {
            for r in try context.fetch(FetchDescriptor<BucketRestaurant>()) {
                r.isVisited = false
                r.visitDate = nil
                r.mattRating = 0
                r.wifeRating = 0
            }
            try RecordSaving.save(context)
        } catch {
            saveFailure = SaveFailure("Your change", error, hint: "") { resetRestaurants() }
        }
    }
}

private struct StorageCard: View {
    private var look: (symbol: String, tint: Color, word: String, detail: String) {
        switch PersistenceController.storageMode {
        case .cloud:     return ("icloud.fill", Theme.gain, "On", "Your records are on all your devices")
        case .localOnly: return ("icloud.slash", Theme.accentText, "Off", "Your records are only on this phone")
        case .inMemory:  return ("exclamationmark.triangle.fill", Theme.loss, "Not Saving", "Changes won't be saved")
        }
    }

    var body: some View {
        let look = look
        VStack(alignment: .leading, spacing: 9) {
            CardRow(symbol: look.symbol, tint: look.tint, title: "iCloud Sync", detail: look.detail) {
                Text(look.word).type(16, .semibold).foregroundStyle(look.tint)
            }
            .accessibilityElement(children: .combine)
            RowDivider(inset: 48)
            FigureRow(title: "Version", value: StorageWords.version).frame(minHeight: 36)
            ForEach(StorageWords.notes, id: \.self) { SmallPrint($0) }
            if !PersistenceController.report.problems.isEmpty {
                RowDivider()
                ShareLink(item: PersistenceController.report.text(
                    appVersion: StorageWords.version, lastBackgroundRefresh: BackgroundRefreshOutcome.last()?.summary)) {
                    Label("Share Storage Details", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(TextButtonStyle())
                .type(16, .semibold)
            }
        }
        .cardStyle()
    }
}

/// The five spreadsheets
private struct ExportsCard: View {
    @Environment(AppState.self) private var appState
    @Query private var rides: [RideLog]
    @Query private var purchases: [PurchaseLog]
    @Query private var restaurants: [BucketRestaurant]
    @Query private var hotels: [HotelStay]
    @Query private var characters: [CharacterMeet]

    var body: some View {
        let one = appState.raterOneLabel, two = appState.raterTwoLabel
        VStack(alignment: .leading, spacing: 7) {
            CardTitle("Save a copy")
            SmallPrint("Each one is a spreadsheet file. Photos aren't included.")
            ShareLink(item: DataExport.rideLog(rides), preview: SharePreview("ThrillTrack Rides.csv")) { row("figure.walk", "Ride Log") }
            RowDivider(inset: 48)
            ShareLink(item: DataExport.purchases(purchases), preview: SharePreview("ThrillTrack Spending.csv")) { row("cart.fill", "Spending") }
            RowDivider(inset: 48)
            ShareLink(item: DataExport.bucketRestaurants(restaurants, raterOneLabel: one, raterTwoLabel: two),
                      preview: SharePreview("ThrillTrack Bucket List - Restaurants.csv")) { row("fork.knife", "Restaurants") }
            RowDivider(inset: 48)
            ShareLink(item: DataExport.hotelStays(hotels, raterOneLabel: one, raterTwoLabel: two),
                      preview: SharePreview("ThrillTrack Bucket List - Hotels.csv")) { row("bed.double.fill", "Hotels") }
            RowDivider(inset: 48)
            ShareLink(item: DataExport.characterMeets(characters),
                      preview: SharePreview("ThrillTrack Bucket List - Characters.csv")) { row("figure.wave", "Characters") }
        }
        .buttonStyle(.plain)
        .cardStyle()
    }

    private func row(_ symbol: String, _ title: String) -> some View {
        CardRow(symbol: symbol, title: title) {
            Image(systemName: "square.and.arrow.up").type(18, .medium).foregroundStyle(Theme.accentText).accessibilityHidden(true)
        }
        .accessibilityLabel("Export \(title)")
    }
}
