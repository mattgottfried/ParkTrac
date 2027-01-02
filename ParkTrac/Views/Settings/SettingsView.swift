import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsResortSwitch()
                    PeopleAndPasses()
                    AlertsCard()
                    LookCard()
                    ResortCard()
                    ToolsRow()
                    SettingsLink(symbol: "icloud.fill", title: "Your Data", detail: StorageWords.summary) { YourDataPage() }
                        .cardStyle()
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("Settings")
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
        }
        .padding(.top, 14)   // room for the sheet's handle, on every page
        .background(Theme.canvas.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.canvas)
    }

    private var header: some View {
        HStack {
            Text("Settings").type(27, .bold, .serif).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pageTitle")
            Spacer(minLength: 4)
            Button { dismiss() } label: { RoundButtonLabel("xmark", tint: .primary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeSettings")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(Theme.canvas)
    }
}

// MARK: - Passes, party, tools

private struct PeopleAndPasses: View {
    @Environment(AppState.self) private var appState

    private var party: String {
        let names = appState.namedPartyMembers
        return names.isEmpty ? "Add everyone's name" : NameList.format(names).replacingOccurrences(of: " & ", with: " and ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SettingsLink(symbol: "creditcard.fill", title: "Annual Passes",
                         detail: MyPass(appState.selectedResort, appState: appState).summary) { AnnualPassView() }
            RowDivider(inset: 48)
            SettingsLink(symbol: "person.2.fill", title: "Your Party", detail: party) { EditPartyView() }
            RowDivider(inset: 48)
            SettingsLink(symbol: "wallet.pass.fill", title: "Passholder Tools",
                         detail: "Wallet, calendar, records and benefits") { PocketToolsView() }
        }
        .cardStyle()
    }
}

private struct ToolsRow: View {
    var body: some View {
        HStack(spacing: 10) {
            tile("ruler", "Height\nChecker") { HeightCheckerView() }
            tile("figure.wave", "Character\nFinder") { CharacterFinderView() }
            tile("percent", "Tip\nCalculator") { TipCalculatorView() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tile<Page: View>(_ symbol: String, _ title: String, @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink(destination: page) {
            VStack(spacing: 8) {
                Image(systemName: symbol).type(20, .semibold).foregroundStyle(Theme.accentText).frame(height: 26)
                Text(title).type(14, .semibold).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: .infinity)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.replacingOccurrences(of: "\n", with: " "))
    }
}

// MARK: - Alerts

private struct AlertsCard: View {
    @AppStorage(MealReminders.enabledKey) private var mealReminders = true
    @AppStorage(GoodTimeService.alertsEnabledKey) private var goodTimeAlerts = true
    @AppStorage(RainForecastService.alertsEnabledKey) private var rainAlerts = true
    @AppStorage(HeatForecastService.alertsEnabledKey) private var heatAlerts = true
    @AppStorage(LiveActivityManager.parkDayEnabledKey) private var parkDayActivity = true
    @AppStorage(MustDoDownService.enabledKey) private var mustDoDownAlerts = true

    private var instant: String {
        let service = InstantAlertsService.shared
        guard service.isEnabled else { return "Off" }
        let status = service.statusText.components(separatedBy: " · ")[0]
        return status.hasPrefix("Watching") ? "On, w" + status.dropFirst() : status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CardTitle("Alerts")
            SettingsLink(symbol: "bolt.fill", title: "Instant Alerts", detail: instant) { InstantAlertsPage() }
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "arrow.down.circle", title: "Good Time to Ride", detail: "A Must-Do is much shorter than usual", isOn: $goodTimeAlerts)
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "exclamationmark.triangle", title: "Must-Do Down", detail: "When one stops, and when it's back", isOn: $mustDoDownAlerts)
                .onChange(of: mustDoDownAlerts) { _, _ in InstantAlertsService.shared.watchesChanged() }
            RowDivider(inset: 48)
            weather
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "fork.knife", title: "Rate Your Meal", detail: "After a reservation or a logged meal", isOn: $mealReminders)
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "sparkles", title: "Next Up on Lock Screen", detail: "While a plan is running", isOn: $parkDayActivity)
                .onChange(of: parkDayActivity) { _, on in
                    if !on { LiveActivityManager.endParkDay() }
                }
        }
        .cardStyle()
    }

    @ViewBuilder
    private var weather: some View {
        SettingsSwitch(symbol: "cloud.rain", title: "Rain", detail: "About half an hour before", isOn: $rainAlerts)
        RowDivider(inset: 48)
        SettingsSwitch(symbol: "sun.max", title: "Heat", detail: "Before the hottest hours", isOn: $heatAlerts)
    }
}

// MARK: - Look and map

/// A choice in gold at the end of a row
private struct GoldMenuLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Text(text).type(16, .semibold).lineLimit(1).minimumScaleFactor(0.7)
            Image(systemName: "chevron.down").type(12, .bold)
        }
        .foregroundStyle(Theme.accentText)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct LookCard: View {
    @Environment(AppState.self) private var appState
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @AppStorage(LaunchResort.askKey) private var askResortOnLaunch = LaunchResort.asksByDefault

    var body: some View {
        @Bindable var state = appState
        VStack(alignment: .leading, spacing: 7) {
            CardTitle("Look and map")
            CardRow(symbol: "circle.lefthalf.filled", title: "Appearance") {
                Menu {
                    Section("Match Resort is dark at Universal, light at Disney and SeaWorld") {
                        Picker("Appearance", selection: $appearance) {
                            ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                } label: { GoldMenuLabel(text: appearance.rawValue) }
                .accessibilityLabel("Appearance")
                .accessibilityValue(appearance.rawValue)
            }
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "globe.americas.fill", title: "Satellite Map", isOn: $state.defaultMapIsSatellite)
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "textformat", title: "Sort Rides A to Z", detail: "Off sorts by wait", isOn: $state.sortRidesAlphabetically)
            RowDivider(inset: 48)
            SettingsSwitch(symbol: "questionmark.circle", title: "Ask for the Resort", detail: "Each time the app opens", isOn: $askResortOnLaunch)
            RowDivider(inset: 48)
            SettingsLink(symbol: "square.stack.3d.up.fill", title: "Customize My Trips") { CustomizeTripsView() }
        }
        .cardStyle()
    }
}

// MARK: - Only at this resort

private struct ResortCard: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        switch appState.selectedResort {
        case .disney:
            VStack(alignment: .leading, spacing: 7) {
                CardTitle("At Disney World")
                HotelRow()
                RowDivider()
                BookingAppRow(app: .disney, place: "Disney")
            }
            .cardStyle()
        case .universal:
            VStack(alignment: .leading, spacing: 7) {
                CardTitle("At Universal Orlando")
                BookingAppRow(app: .universal, place: "Universal")
            }
            .cardStyle()
        case .seaworld:
            EmptyView()
        }
    }
}

/// The Disney hotel whose buses My Day shows
private struct HotelRow: View {
    @AppStorage(BusTimes.hotelKey) private var hotel = ""
    @State private var hotels: [String] = []

    private func short(_ name: String) -> String { name.replacingOccurrences(of: "Disney's ", with: "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CardRow(symbol: "bus.fill", title: "Our Hotel") {
                Menu {
                    Picker("Our Hotel", selection: $hotel) {
                        Text("Not staying on site").tag("")
                        ForEach(hotels, id: \.self) { Text(short($0)).tag($0) }
                        if !hotel.isEmpty && !hotels.contains(hotel) { Text(short(hotel)).tag(hotel) }
                    }
                } label: { GoldMenuLabel(text: hotel.isEmpty ? "Not staying on site" : short(hotel)) }
                .accessibilityLabel("Our Hotel")
                .accessibilityValue(hotel.isEmpty ? "Not staying on site" : short(hotel))
            }
            SmallPrint("Shows your next bus in My Day. Siri can tell you too: \u{201C}When's the next bus in ThrillTrack.\u{201D}")
            Link(ParkyCredit.text, destination: ParkyCredit.url).type(13.5, .semibold).foregroundStyle(Theme.accentText)
        }
        .task { hotels = await ParkyClient.shared.busHotels() }
    }
}

/// Whether "Open … App" runs your own shortcut, or opens the website
private struct BookingAppRow: View {
    let app: BookingApp
    let place: String
    @AppStorage private var usesShortcut: Bool
    @State private var explains = false

    init(app: BookingApp, place: String) {
        self.app = app
        self.place = place
        _usesShortcut = AppStorage(wrappedValue: false, app.useShortcutKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SettingsSwitch(symbol: "arrow.up.forward.app", title: "Open the \(app.shortLabel)", detail: "Off opens \(place)'s website", isOn: $usesShortcut)
            HStack {
                SmallPrint("Needs a shortcut named \(app.shortcutName).")
                Spacer(minLength: 4)
                Button("Make Shortcut") { explains = true }.buttonStyle(TextButtonStyle()).type(16, .semibold).fixedSize()
            }
        }
        .alert("Make a Shortcut", isPresented: $explains) {
            Button("Open Shortcuts") {
                if let url = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In the Shortcuts app, make one named exactly \u{201C}\(app.shortcutName)\u{201D} with a single Open App action for \(app.appName). Then turn this on, and the \u{201C}\(app.shortcutName)\u{201D} buttons go straight to the app.")
        }
    }
}
