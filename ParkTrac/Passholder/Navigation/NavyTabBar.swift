import SwiftUI

private struct TabBarRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 8 }

extension EnvironmentValues {
    /// Room a screen leaves at the bottom for the floating tab bar, above the phone's own safe area
    var tabBarRoom: CGFloat {
        get { self[TabBarRoomKey.self] }
        set { self[TabBarRoomKey.self] = newValue }
    }
}

/// The navy tab bar that floats over every screen on a phone held upright.
struct NavyTabBar: View {
    let tab: AppTab
    let select: (AppTab) -> Void
    @Environment(\.waits) private var palette

    static let height: CGFloat = 64, margin: CGFloat = 20

    /// What screens leave clear, given the phone's own bottom safe area
    static func room(safeArea: CGFloat) -> CGFloat { max(8, margin + height + 8 - safeArea) }

    private static let items: [(tab: AppTab, name: String, symbol: String)] = [
        (.parks, "Map", "map.fill"), (.bucketList, "Bucket List", "fork.knife"), (.log, "Log", "plus.circle.fill"),
        (.savings, "Savings", "dollarsign.circle.fill"), (.trips, "My Trips", "suitcase.fill"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.items, id: \.name) { item in
                let isSelected = item.tab == tab
                Button { select(item.tab) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 21, weight: .medium)).frame(height: 25)
                        Text(item.name).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isSelected ? WaitsPalette.gold : WaitsPalette.soft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { if isSelected { Capsule(style: .continuous).fill(palette.raised) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityShowsLargeContentViewer { Label(item.name, systemImage: item.symbol) }
            }
        }
        .padding(5)
        .frame(height: Self.height)
        .frame(maxWidth: 520)
        .floating()
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tab bar")
    }
}

/// What every screen but the map has above it: the resorts, any notices, and your pass.
struct TabPage<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(AppState.self) private var appState
    @Environment(\.tabBarRoom) private var tabBarRoom

    var body: some View {
        VStack(spacing: 0) {
            ResortBar()
            AppBanners()
            PassPocketBar(resort: appState.selectedResort)
            content.safeAreaPadding(.bottom, tabBarRoom)
        }
        .background(Theme.canvas.ignoresSafeArea())
    }
}
