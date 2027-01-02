import SwiftUI

// What the Settings pages share.

/// A page that scrolls, with its own title row
struct SettingsScroll<Content: View>: View {
    let title: String
    var spacing: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 4)
                .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas.ignoresSafeArea())
        .pageTitle(title)
    }
}

/// Disney, Universal or SeaWorld: the whole app switches with it
struct SettingsResortSwitch: View {
    @Environment(AppState.self) private var appState

    private static let fill = Color(light: Theme.navy, dark: Color(red: 0.16, green: 0.36, blue: 0.68))

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ParkGroup.allCases) { resort in
                let isOn = appState.selectedResort == resort
                Button { DeepLinkRouter.shared.enter(resort, appState: appState) } label: {
                    Text(resort.tabName).type(15, .semibold).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isOn ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(isOn ? Self.fill : Color.clear, in: Capsule())
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(resort.rawValue)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("settingsResort-\(resort.tabName)")
            }
        }
        .padding(.horizontal, 3)
        .background(Theme.card, in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: appState.selectedResort)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resort")
    }
}

/// A switch with an icon and a line saying what it does
struct SettingsSwitch: View {
    var symbol: String?
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let symbol { SoftIcon(symbol: symbol) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).type(17, .semibold)
                    if let detail { Text(detail).type(14).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Theme.gain)
        .frame(minHeight: 44)
    }
}

/// A row that opens another page
struct SettingsLink<Destination: View>: View {
    var symbol: String?
    let title: String
    var detail: String?
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            CardRow(symbol: symbol, title: title, detail: detail)
        }
        .buttonStyle(.plain)
    }
}
