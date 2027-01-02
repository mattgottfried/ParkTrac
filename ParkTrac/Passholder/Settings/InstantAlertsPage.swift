import SwiftUI

/// Server-sent push alerts (server/ on Deno Deploy) instead of iOS's ≈hourly background checks:
/// the switch, whether it's working, and what the server keeps.
struct InstantAlertsPage: View {
    @Environment(AppState.self) private var appState

    private var watches: String { appState.selectedResort == .disney ? "Lightning Lane watches" : "return time watches" }

    var body: some View {
        @Bindable var service = InstantAlertsService.shared
        SettingsScroll(title: "Instant Alerts") {
            VStack(alignment: .leading, spacing: 10) {
                SettingsSwitch(title: "Instant Alerts", detail: "Within about a minute, even when the app is closed", isOn: $service.isEnabled)
                if service.isEnabled {
                    RowDivider()
                    status(service)
                    if let note = service.coverageNote { SmallPrint(note) }
                    if let last = service.lastPushAt {
                        RowDivider()
                        FigureRow(title: "Last alert sent", value: last.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                    }
                } else if service.isWaitingToTurnOff {
                    RowDivider()
                    SmallPrint("The server hasn't been told yet, so an alert or two can still arrive. ThrillTrack will tell it when there's a connection.")
                }
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 10) {
                CardTitle("What you get")
                SmallPrint("Wait alerts, \(watches), and a notice when a ride is back up. They come through Focus modes too. You can turn that off in iPhone Settings, Notifications, ThrillTrack.")
                SmallPrint("If the alert server can't be reached, ThrillTrack checks from this phone instead, and alerts can come later.")
            }
            .cardStyle()

            VStack(alignment: .leading, spacing: 10) {
                CardTitle("What the server keeps")
                SmallPrint("The rides, days and times you're watching, your DAS, AAP or RAP if you have one, the names on an Epic Universe watch, your time zone, and a random ID and push address for this phone.")
                SmallPrint("Turning Instant Alerts off deletes it. So does not opening ThrillTrack for 30 days, once your alerts are over.")
            }
            .cardStyle()

            if service.isEnabled {
                SettingsLink(title: "Server Address",
                             detail: service.serverURL == InstantAlertsService.defaultServerURL ? "Using the standard one" : service.serverURL) {
                    AlertServerPage()
                }
                .cardStyle()
            }
        }
    }

    private func status(_ service: InstantAlertsService) -> some View {
        // "Watching 3 alerts · synced 2 minutes ago", or what's wrong
        let lines = service.statusText.components(separatedBy: " · ")
        let isHealthy = service.isHealthy
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .type(22)
                    .foregroundStyle(isHealthy ? Theme.gain : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lines[0]).type(16, .semibold).foregroundStyle(isHealthy ? Color.primary : Color.orange)
                    if lines.count > 1 {
                        let rest = lines.dropFirst().joined(separator: ", ")
                        Text(rest.prefix(1).uppercased() + rest.dropFirst()).type(13.5).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button {
                Task { await service.sync() }
            } label: {
                if service.isSyncing {
                    HStack(spacing: 6) { ThinkingOrb(size: 14); Text("Syncing") }
                } else {
                    Text("Sync Now")
                }
            }
            .buttonStyle(TextButtonStyle())
            .type(16, .semibold)
            .disabled(service.isSyncing)
        }
        .frame(minHeight: 44)
    }
}

private struct AlertServerPage: View {
    var body: some View {
        @Bindable var service = InstantAlertsService.shared
        SettingsScroll(title: "Server Address") {
            TextField("Server address", text: $service.serverURL)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .fieldBox()
            SmallPrint("Where your alerts come from. Change it only if you run your own alert server.")
            Button("Use Default") { service.serverURL = InstantAlertsService.defaultServerURL }
                .buttonStyle(.wideWhite)
                .disabled(service.serverURL == InstantAlertsService.defaultServerURL)
        }
    }
}
