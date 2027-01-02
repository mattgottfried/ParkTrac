import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @AppStorage(BusTimes.hotelKey) private var busHotel = ""
    @State private var busHotels: [String] = []
    @Environment(\.modelContext) private var context
    @State private var showResetDiningConfirm = false
    @State private var showClearHistoryConfirm = false
    @State private var saveFailure: SaveFailure?
    @Query private var allRideLogs: [RideLog]
    @Query private var allPurchases: [PurchaseLog]
    @Query private var allBucketRestaurants: [BucketRestaurant]
    @Query private var allHotelStays: [HotelStay]
    @Query private var allCharacterMeets: [CharacterMeet]
    @AppStorage(MealReminders.enabledKey) private var mealReminders = true
    @AppStorage(GoodTimeService.alertsEnabledKey) private var goodTimeAlerts = true
    @AppStorage(RainForecastService.alertsEnabledKey) private var rainAlerts = true
    @AppStorage(HeatForecastService.alertsEnabledKey) private var heatAlerts = true
    @AppStorage(LiveActivityManager.parkDayEnabledKey) private var parkDayActivity = true
    @AppStorage(MustDoDownService.enabledKey) private var mustDoDownAlerts = true
    @AppStorage(LaunchResort.askKey) private var askResortOnLaunch = LaunchResort.asksByDefault
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.dismiss) private var dismiss
    @AppStorage(BookingApp.disney.useShortcutKey) private var disneyViaShortcut = false
    @AppStorage(BookingApp.universal.useShortcutKey) private var universalViaShortcut = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var storageDescription: String {
        switch PersistenceController.storageMode {
        case .cloud: return "On"
        case .localOnly: return "Off — on-device only"
        case .inMemory: return "Temporary — data won't be saved"
        }
    }

    /// What didn't open this launch, and what that means. nil when everything did.
    private var storageNote: String? {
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
        return notes.isEmpty ? nil : notes.joined(separator: "\n\n")
    }

    private var storageIcon: String {
        switch PersistenceController.storageMode {
        case .cloud: return "icloud.fill"
        case .localOnly: return "icloud.slash"
        case .inMemory: return "exclamationmark.triangle.fill"
        }
    }

    private var syncShort: String {
        switch PersistenceController.storageMode {
        case .cloud: return "iCloud"
        case .localOnly: return "Local"
        case .inMemory: return "Temporary"
        }
    }

    /// Navy hero: where you are, how your data syncs, and the quickest way to switch resorts.
    private var settingsHero: some View {
        HeroCard(
            eyebrow: "ThrillTrack",
            title: appState.selectedResort.shortName,
            pills: [
                HeroPill(value: "\(allRideLogs.count)", label: "Rides Logged"),
                HeroPill(value: syncShort, label: "Sync"),
                HeroPill(value: appVersion, label: "Version"),
            ]
        ) {
            resortMenu { HeroButtonLabel(title: "Switch Resort", systemImage: "arrow.left.arrow.right") }
        }
    }

    /// A menu rather than the picker sheet: Settings is a sheet itself
    private func resortMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            Picker("Resort", selection: Binding(get: { appState.selectedResort },
                                                set: { DeepLinkRouter.shared.enter($0, appState: appState) })) {
                ForEach(ParkGroup.allCases) { Label($0.rawValue, systemImage: $0.systemImage).tag($0) }
            }
        } label: { label() }
    }

    var body: some View {
        @Bindable var state = appState
        NavigationStack {
            Form {
                Section {
                    settingsHero
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                // MARK: Resort
                Section {
                    HStack {
                        Label("Current Resort", systemImage: appState.selectedResort.systemImage)
                        Spacer()
                        Text(appState.selectedResort.rawValue)
                            .foregroundStyle(.secondary)
                    }
                    resortMenu { Label("Switch Resort", systemImage: "arrow.left.arrow.right") }
                    Toggle(isOn: $askResortOnLaunch) {
                        Label("Choose Resort at Launch", systemImage: "sparkles")
                    }
                } header: {
                    Text("Resort")
                } footer: {
                    Text("Shows the resort picker each time ThrillTrack opens (it suggests the one you're at). Off: opens on the map, at the resort you're at or else your last one.")
                }

                // MARK: Annual Passes
                Section {
                    NavigationLink {
                        AnnualPassView()
                    } label: {
                        Label("Annual Passes", systemImage: "creditcard.fill")
                    }
                    NavigationLink {
                        PocketToolsView()
                    } label: {
                        Label("Passholder Tools", systemImage: "wallet.pass.fill")
                    }
                } header: {
                    Text("Passes")
                }

                // MARK: Appearance
                Section {
                    Picker(selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    NavigationLink {
                        CustomizeTripsView()
                    } label: {
                        Label("Customize My Trips", systemImage: "square.stack.3d.up.fill")
                    }
                } header: {
                    Text("Look")
                } footer: {
                    Text("Match Resort: dark at Universal, light at Disney and SeaWorld.")
                }

                // MARK: Map
                Section {
                    Toggle(isOn: $state.defaultMapIsSatellite) {
                        Label("Default to Satellite View", systemImage: "globe.americas.fill")
                    }
                } header: {
                    Text("Map")
                } footer: {
                    Text("When enabled, the map opens in hybrid satellite view instead of standard.")
                }

                // MARK: Rides
                Section {
                    Toggle(isOn: $state.sortRidesAlphabetically) {
                        Label("Sort Rides A–Z", systemImage: "textformat.abc")
                    }
                } header: {
                    Text("Rides")
                } footer: {
                    Text("When off, rides are sorted by wait time with operating attractions first.")
                }

                // MARK: Ratings
                Section {
                    LabeledContent("First Reviewer") {
                        TextField(AppState.defaultRaterOneName, text: $state.raterOneName)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Second Reviewer") {
                        TextField(AppState.defaultRaterTwoName, text: $state.raterTwoName)
                            .multilineTextAlignment(.trailing)
                    }
                    Button(role: .destructive) {
                        showResetDiningConfirm = true
                    } label: {
                        Label("Reset Dining History…", systemImage: "arrow.counterclockwise")
                    }
                } header: {
                    Text("Dining & Hotel Ratings")
                } footer: {
                    Text("Names shown on the two rating columns. Reset clears every restaurant's visited status and ratings; notes, photos and reservations are kept.")
                }
                .confirmationDialog("Reset Dining History?", isPresented: $showResetDiningConfirm, titleVisibility: .visible) {
                    Button("Reset All Restaurants", role: .destructive) { resetDiningHistory() }
                } message: {
                    Text(PersistenceController.storageMode == .cloud
                         ? "Marks every restaurant as not visited and clears both ratings on all devices signed in to this Apple ID. This can't be undone."
                         : "Marks every restaurant as not visited and clears both ratings. This can't be undone.")
                }

                // MARK: Instant Alerts
                InstantAlertsSection()

                // MARK: Good Time to Ride
                Section {
                    Toggle(isOn: $goodTimeAlerts) {
                        Label("Good Time to Ride Alerts", systemImage: "arrow.down.circle")
                    }
                    Toggle(isOn: $mustDoDownAlerts) {
                        Label("Must-Do Down Alerts", systemImage: "exclamationmark.triangle")
                    }
                    .onChange(of: mustDoDownAlerts) { _, _ in InstantAlertsService.shared.watchesChanged() }
                    Toggle(isOn: $rainAlerts) {
                        Label("Rain Heads-Up", systemImage: "cloud.rain")
                    }
                    Toggle(isOn: $heatAlerts) {
                        Label("Heat Heads-Up", systemImage: "sun.max")
                    }
                    Toggle(isOn: $mealReminders) {
                        Label("Restaurant Reminders", systemImage: "fork.knife")
                    }
                    Toggle(isOn: $parkDayActivity) {
                        Label("Next Up on Lock Screen", systemImage: "sparkles")
                    }
                    .onChange(of: parkDayActivity) { _, on in
                        if !on { LiveActivityManager.endParkDay() }
                    }
                } footer: {
                    Text("Good Time: once a day per ride, a heads-up when a Must-Do's wait is well below what it usually is at that time — from your own visits, or everyone's recorded waits. Rain: once a day, about half an hour before rain is likely at the resort; the planner already moves indoor rides into those hours. Must-Do Down: when a Must-Do stops running, and again when it's back up (instantly with Instant Alerts on). Restaurant: after a reservation or a meal you logged, a reminder to rate it and tick it off your Bucket List. Next Up: while a Smart Planner plan is running, a Live Activity keeps your next stop and its wait on the Lock Screen and Dynamic Island.")
                }

                // MARK: Disney resort hotel (bus times)
                Section {
                    Picker(selection: $busHotel) {
                        Text("Not staying on site").tag("")
                        ForEach(busHotels, id: \.self) { Text($0.replacingOccurrences(of: "Disney's ", with: "")).tag($0) }
                        if !busHotel.isEmpty && !busHotels.contains(busHotel) { Text(busHotel).tag(busHotel) }
                    } label: {
                        Label("My Disney Resort Hotel", systemImage: "bus.fill")
                    }
                } footer: {
                    Text("Shows the next bus to each park in My Day at Walt Disney World, and Siri can tell you (\"When's the next bus in ThrillTrack\"). Predictions from Disney's bus tracking via parkypass.com.")
                }
                .task { busHotels = await ParkyClient.shared.busHotels() }

                // MARK: Booking Apps
                Section {
                    Toggle(isOn: $disneyViaShortcut) {
                        Label("Use \"\(BookingApp.disney.shortcutName)\" Shortcut", systemImage: "wand.and.stars")
                    }
                    Toggle(isOn: $universalViaShortcut) {
                        Label("Use \"\(BookingApp.universal.shortcutName)\" Shortcut", systemImage: "wand.and.stars")
                    }
                    Button {
                        if let url = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(url) }
                    } label: {
                        Label("Create Shortcut in the Shortcuts App", systemImage: "plus.app")
                    }
                } header: {
                    Text("Booking Apps")
                } footer: {
                    Text("\"Book in … App\" buttons open the park's website unless you turn on a Shortcut here. To jump straight into the app, create a shortcut named exactly as shown (e.g. \"\(BookingApp.disney.shortcutName)\") with one Open App action for that park's app, then turn it on here.")
                }

                // MARK: Tools
                Section {
                    NavigationLink {
                        HeightCheckerView()
                    } label: {
                        Label("Height Checker", systemImage: "ruler")
                    }
                    NavigationLink {
                        CharacterFinderView()
                    } label: {
                        Label("Character Finder", systemImage: "figure.wave")
                    }
                    NavigationLink {
                        TipCalculatorView()
                    } label: {
                        Label("Tip Calculator", systemImage: "percent")
                    }
                } header: {
                    Text("Tools")
                }

                // MARK: Data & Sync
                Section {
                    ShareLink(item: DataExport.rideLog(allRideLogs),
                              preview: SharePreview("ThrillTrack Rides.csv")) {
                        Label("Export Ride Log (CSV)", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: DataExport.purchases(allPurchases),
                              preview: SharePreview("ThrillTrack Spending.csv")) {
                        Label("Export Spending (CSV)", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: DataExport.bucketRestaurants(allBucketRestaurants, raterOneLabel: appState.raterOneLabel, raterTwoLabel: appState.raterTwoLabel),
                              preview: SharePreview("ThrillTrack Bucket List - Restaurants.csv")) {
                        Label("Export Bucket List Restaurants (CSV)", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: DataExport.hotelStays(allHotelStays, raterOneLabel: appState.raterOneLabel, raterTwoLabel: appState.raterTwoLabel),
                              preview: SharePreview("ThrillTrack Bucket List - Hotels.csv")) {
                        Label("Export Bucket List Hotels (CSV)", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: DataExport.characterMeets(allCharacterMeets),
                              preview: SharePreview("ThrillTrack Bucket List - Characters.csv")) {
                        Label("Export Character Checklist (CSV)", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        showClearHistoryConfirm = true
                    } label: {
                        Label("Clear Wait-Time History…", systemImage: "chart.line.downtrend.xyaxis")
                    }
                    Button {
                        appState.hasCompletedOnboarding = false
                    } label: {
                        Label("Show Welcome Screen Again", systemImage: "hand.wave")
                    }
                } header: {
                    Text("Data & Sync")
                } footer: {
                    Text("Exports open the share sheet — save to Files or open in Numbers. Wait-time history powers your personal predictions; it's stored only on this device and rebuilds as you use the app.")
                }
                .confirmationDialog("Clear Wait-Time History?", isPresented: $showClearHistoryConfirm, titleVisibility: .visible) {
                    Button("Clear History", role: .destructive) { clearWaitHistory() }
                } message: {
                    Text("Deletes recorded wait-time snapshots and downtime on this device. Community baselines are unaffected, and your rides, plans and ratings are kept.")
                }

                // MARK: About
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersion)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("iCloud Sync", systemImage: storageIcon)
                        Spacer()
                        Text(storageDescription)
                            .foregroundStyle(PersistenceController.storageMode == .inMemory ? .red : .secondary)
                    }
                    if !PersistenceController.report.problems.isEmpty {
                        ShareLink(item: PersistenceController.report.text(
                            appVersion: appVersion, lastBackgroundRefresh: BackgroundRefreshOutcome.last()?.summary)) {
                            Label("Share Storage Details", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: {
                    Text("About")
                } footer: {
                    if let storageNote { Text(storageNote) }
                }
            }
            .canvasBackground()
            .appDestinations()
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("closeSettings")
                }
            }
            .saveFailureAlert($saveFailure)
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

    private func resetDiningHistory() {
        do {
            for r in try context.fetch(FetchDescriptor<BucketRestaurant>()) {
                r.isVisited = false
                r.visitDate = nil
                r.mattRating = 0
                r.wifeRating = 0
            }
            try RecordSaving.save(context)
        } catch {
            saveFailure = SaveFailure("Your change", error, hint: "") { resetDiningHistory() }
        }
    }
}

// MARK: - Instant Alerts

/// Server-sent push alerts (server/ on Deno Deploy) instead of iOS's ≈hourly background checks.
private struct InstantAlertsSection: View {
    @State private var showServer = false

    var body: some View {
        @Bindable var service = InstantAlertsService.shared
        Section {
            Toggle(isOn: $service.isEnabled) {
                Label("Instant Alerts", systemImage: "bolt.badge.clock")
            }
            if service.isEnabled {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: service.isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(service.isHealthy ? .green : .orange)
                    Text(service.statusText)
                        .font(.subheadline)
                        .foregroundStyle(service.isHealthy ? Color.primary : Color.orange)
                }
                .accessibilityElement(children: .combine)
                if let note = service.coverageNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let last = service.lastPushAt {
                    LabeledContent("Last alert sent", value: last.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                }
                Button {
                    Task { await service.sync() }
                } label: {
                    if service.isSyncing {
                        HStack { ProgressView(); Text("Syncing…") }
                    } else {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(service.isSyncing)
                DisclosureGroup("Server", isExpanded: $showServer) {
                    TextField("Server URL", text: $service.serverURL)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Button("Use Default") { service.serverURL = InstantAlertsService.defaultServerURL }
                        .font(.footnote)
                }
            } else if service.isWaitingToTurnOff {
                Text("The server hasn't been told yet, so an alert or two can still arrive. ThrillTrack will tell it when there's a connection.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Instant Alerts")
        } footer: {
            Text("Lightning Lane watches, wait alerts (with DAS/AAP/RAP buttons) and \"back up\" alerts arrive within about a minute, even when ThrillTrack is closed. Your ThrillTrack alert server checks wait times every minute and sends the notification. When it can't be reached, the app falls back to its own checks.\n\nThe server stores what your alerts need: the rides, days and times you're watching, your DAS, AAP or RAP if you have one, the names on an Epic Universe watch, your time zone, and a random ID and push address for this phone. Turning Instant Alerts off deletes it. So does not opening ThrillTrack for 30 days, once your alerts are over.\n\nAlerts are Time Sensitive, so they get through Focus modes like Sleep or Driving — turn that off in iOS Settings → Notifications → ThrillTrack.")
        }
    }
}
