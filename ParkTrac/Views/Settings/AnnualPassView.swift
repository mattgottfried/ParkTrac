import SwiftUI
import SwiftData
import UserNotifications

/// Your own pass at one resort, in the words the pass pages use.
@MainActor
struct MyPass {
    let resort: ParkGroup
    let tierRaw: String
    let expiry: Date?

    init(_ resort: ParkGroup, appState: AppState) {
        self.resort = resort
        switch resort {
        case .disney:    (tierRaw, expiry) = (appState.disneyPassTier.rawValue, appState.disneyPassExpiry)
        case .universal: (tierRaw, expiry) = (appState.universalPassTier.rawValue, appState.universalPassExpiry)
        case .seaworld:  (tierRaw, expiry) = (appState.seaworldPassTier.rawValue, appState.seaworldPassExpiry)
        }
    }

    static let noPass = "None"
    var hasPass: Bool { tierRaw != Self.noPass }

    /// "Pirate", "Gold", "Incredi-Pass"
    static func shortName(_ raw: String, resort: ParkGroup) -> String {
        guard raw != noPass else { return "No Pass" }
        let name = PassDetails.tierName(raw, resort: resort)
        return name.hasSuffix(" Pass") ? String(name.dropLast(5)) : name
    }

    /// Whole days until the pass ends; negative once it has
    var daysLeft: Int? {
        guard let expiry else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: expiry)).day
    }

    var daysText: String? {
        guard let days = daysLeft else { return nil }
        if days < 0 { return "Expired" }
        return days == 0 ? "Expires today" : days == 1 ? "1 day left" : "\(days) days left"
    }

    var summary: String {
        guard hasPass else { return "No \(resort.tabName) pass" }
        let name = PassDetails.tierName(tierRaw, resort: resort)
        return daysText.map { "\(name), \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? name
    }
}

struct AnnualPassView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let resort = appState.selectedResort
        SettingsScroll(title: "Annual Passes") {
            SettingsResortSwitch()
            OwnPassCard(resort: resort).id(resort)
            RideAccessCard(resort: resort)
            Button { DeepLinkRouter.shared.open(.passes) } label: {
                CardRow(symbol: "dollarsign.circle.fill", title: "Pass Savings", detail: "See if your pass has paid for itself")
            }
            .buttonStyle(.plain)
            .cardStyle()
        }
    }
}

// MARK: - The pass

private struct OwnPassCard: View {
    let resort: ParkGroup
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context

    private var editor: PassEditor { PassEditor(resort: resort, holder: PassHolders.me, appState: appState, guests: []) }

    /// Lowest to highest, with No Pass at the end
    private func choices(_ current: String) -> [String] {
        let tiers = PassEditor.tiers(resort, current: current)
        return tiers.filter { $0 != MyPass.noPass } + [MyPass.noPass]
    }

    var body: some View {
        let pass = MyPass(resort, appState: appState)
        VStack(alignment: .leading, spacing: 10) {
            CardTitle("Your \(resort.tabName) pass")
            WrappingRow {
                ForEach(choices(pass.tierRaw), id: \.self) { raw in
                    ChoiceChip(title: MyPass.shortName(raw, resort: resort), isSelected: raw == pass.tierRaw) {
                        editor.changeTier(raw, book: SavingsStore.shared.book, in: context)
                    }
                }
            }
            if let old = formerName(pass) { SmallPrint(old) }
            if pass.hasPass {
                if resort == .universal { UniversalAddOns() }
                RowDivider()
                expiryRow(pass)
                if let expiry = pass.expiry {
                    RowDivider()
                    RenewalReminderRow(resort: resort, tierRaw: pass.tierRaw, expiry: expiry, editor: editor)
                }
                if resort == .seaworld { SeaWorldBlockouts(isBronze: pass.tierRaw == SeaWorldPassTier.bronze.rawValue) }
            }
        }
        .cardStyle()
    }

    /// "Gold used to be called Preferred."
    private func formerName(_ pass: MyPass) -> String? {
        guard resort == .universal, pass.hasPass else { return nil }
        let now = MyPass.shortName(pass.tierRaw, resort: resort)
        let before = pass.tierRaw.replacingOccurrences(of: " Pass", with: "")
        return now == before ? nil : "\(now) used to be called \(before)."
    }

    private func expiryRow(_ pass: MyPass) -> some View {
        let isSoon = (pass.daysLeft ?? .max) <= 30
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Expires").type(17, .semibold)
                if let text = pass.daysText { Text(text).type(14).foregroundStyle(isSoon ? Theme.loss : Color.secondary) }
            }
            Spacer(minLength: 4)
            ExpiryPick(date: Binding(get: { pass.expiry }, set: { editor.setExpiry($0) }))
        }
        .frame(minHeight: 44)
    }
}

/// The expiry date in gold. Opens a calendar, with a way to have no date at all.
private struct ExpiryPick: View {
    @Binding var date: Date?
    @State private var isOpen = false

    private var shown: String { date?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "No Date" }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 5) {
                Text(shown).type(16, .semibold).monospacedDigit()
                Image(systemName: "chevron.down").type(12, .bold)
            }
            .foregroundStyle(Theme.accentText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Expires")
        .accessibilityValue(shown)
        .popover(isPresented: $isOpen) {
            VStack(spacing: 4) {
                DatePicker("Expires", selection: Binding(get: { date ?? .now }, set: { date = $0 }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .frame(width: 330)
                Button("No Date") {
                    date = nil
                    isOpen = false
                }
                .buttonStyle(TextButtonStyle())
                .type(16, .semibold)
                .disabled(date == nil)
                .opacity(date == nil ? 0.4 : 1)
            }
            .tint(Theme.accent)
            .padding(12)
            .presentationCompactAdaptation(.popover)
        }
    }
}

private struct UniversalAddOns: View {
    @Environment(AppState.self) private var appState

    private var epicDetail: String {
        let hold = "old up to \(EpicUniverseAccess.maxHeldReservations)"
        guard EpicUniverseAccess.isBeforePassVisits(.now) else { return "H\(hold) at a time" }
        let first = EpicUniverseAccess.reservationsOpen.formatted(.dateTime.month(.abbreviated).day())
        return "Visits start \(first), h\(hold)"
    }

    var body: some View {
        @Bindable var state = appState
        RowDivider()
        SettingsSwitch(title: "Includes Epic Universe", isOn: $state.universalPassEpic)
        if !appState.universalPassEpic,
           let status = EpicUniverseAccess.status(on: .now, tier: appState.universalPassTier, hasEpic: false) {
            SmallPrint(status.replacingOccurrences(of: " — ", with: ", "))
        }
        SettingsLink(symbol: "ticket.fill", title: "Epic Reservations", detail: epicDetail) { EpicReservationsView() }
        RowDivider()
        SettingsSwitch(title: "Includes Volcano Bay", isOn: $state.universalPassVolcanoBay)
    }
}

private struct SeaWorldBlockouts: View {
    let isBronze: Bool

    var body: some View {
        RowDivider()
        Link(destination: BlockOutService.seaworldCalendarURL) {
            CardRow(symbol: "calendar.badge.exclamationmark", title: "Blockout Dates", detail: "On SeaWorld's website") {
                Image(systemName: "arrow.up.right").type(15, .bold).foregroundStyle(Theme.accentText).accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        SmallPrint(isBronze
                   ? "Bronze has blockout dates. They show on the Crowd Calendar and Vacation Calendar. Aquatica has its own dates."
                   : "No blockout dates on your pass. Only Bronze has them.")
    }
}

// MARK: - Renewal reminder

/// The reminder itself is the saved state: the switch is on when the phone has one waiting.
@MainActor
private enum RenewalReminder {
    /// Every name this resort's reminder for your own pass can have been saved under. Someone
    /// else's ("Heather's Pirate Pass") is never one of these.
    static func ids(_ resort: ParkGroup) -> [String] {
        let tiers = PassEditor.tiers(resort, current: UniversalPassTier.select.rawValue)
        let names = Set(tiers + tiers.map { PassDetails.tierName($0, resort: resort) })
        return [resort.rawValue, resort.tabName].flatMap { place in names.map { "passRenewal-\(place)-\($0)" } }
    }

    static func isSet(_ resort: ParkGroup) async -> Bool {
        let wanted = Set(ids(resort))
        let waiting = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return waiting.contains { wanted.contains($0.identifier) }
    }

    static func cancel(_ resort: ParkGroup) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids(resort))
    }
}

private struct RenewalReminderRow: View {
    let resort: ParkGroup
    let tierRaw: String
    let expiry: Date
    let editor: PassEditor
    @State private var isOn = false
    @State private var isBlocked = false
    /// Asking for permission: the phone has nothing waiting yet
    @State private var isTurningOn = false
    @Environment(\.scenePhase) private var scenePhase

    private struct Pass: Equatable { let tier: String, expiry: Date }

    var body: some View {
        let date = PassEditor.reminderDate(expiry) ?? expiry
        let isLate = date <= .now
        let when = date.formatted(.dateTime.month(.abbreviated).day().year())
        SettingsSwitch(title: "Remind Me to Renew",
                       detail: isLate ? "It's already less than 30 days away" : "30 days before, on \(when)",
                       isOn: Binding(get: { isOn && !isLate }, set: { $0 ? turnOn() : turnOff() }))
            .disabled(isLate)
            .task { isOn = await RenewalReminder.isSet(resort) }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, !isTurningOn else { return }
                Task { isOn = await RenewalReminder.isSet(resort) }
            }
            // A new date or pass moves the reminder with it
            .onChange(of: Pass(tier: tierRaw, expiry: expiry)) { _, _ in
                if isOn { schedule() }
            }
            // No pass or no date any more: nothing to be reminded of
            .onDisappear {
                let now = MyPass(resort, appState: editor.appState)
                if !now.hasPass || now.expiry == nil { RenewalReminder.cancel(resort) }
            }
            .alert("Notifications Are Off", isPresented: $isBlocked) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Allow notifications for ThrillTrack, then turn this on again.")
            }
    }

    private func schedule() {
        RenewalReminder.cancel(resort)
        editor.scheduleReminder(expiry: expiry, tierRaw: tierRaw, name: "")
    }

    private func turnOn() {
        isOn = true
        isTurningOn = true
        Task {
            defer { isTurningOn = false }
            await NotificationService.shared.requestAuthorization()
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard status != .denied, status != .notDetermined else {
                isOn = false
                isBlocked = true
                return
            }
            guard isTurningOn else { return }   // turned off again meanwhile
            schedule()
        }
    }

    private func turnOff() {
        isOn = false
        isTurningOn = false
        RenewalReminder.cancel(resort)
    }
}

// MARK: - Ride access

private struct RideAccessCard: View {
    let resort: ParkGroup
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        VStack(alignment: .leading, spacing: 10) {
            CardTitle("Ride access")
            switch resort {
            case .disney:
                SettingsSwitch(title: "Lightning Lane Multi Pass", isOn: $state.hasLightningLane)
                RowDivider()
                SettingsSwitch(title: "DAS", detail: "Disability Access Service. Its return times stay good until the park closes.", isOn: $state.hasDAS)
            case .universal:
                SettingsSwitch(title: "Express Now", isOn: Binding(
                    get: { appState.universalExpressType == .expressNow },
                    set: { appState.universalExpressType = $0 ? .expressNow : .none }))
                RowDivider()
                SettingsSwitch(title: "AAP", detail: "Attraction Assistance Pass. Its return times stay good until the park closes.", isOn: $state.hasAAP)
            case .seaworld:
                SettingsSwitch(title: "RAP", detail: "Ride Accessibility Program", isOn: $state.hasRAP)
                SmallPrint("Enroll at Guest Services inside the park, then take your RAP sheet to a ride's entrance for a return time based on the current wait. ThrillTrack logs the time and reminds you, one return at a time.")
            }
        }
        .cardStyle()
    }
}
