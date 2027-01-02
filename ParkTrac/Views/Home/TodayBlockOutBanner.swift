import SwiftUI

/// Shown only when your pass doesn't work today at the resort you're in.
struct TodayBlockOutBanner: View {
    let appState: AppState
    @State private var showCalendar = false

    /// What's blocked out, and for which pass
    private var notice: (title: String, pass: String)? {
        let blocked = "Pass blocked out today"
        switch appState.selectedResort {
        case .disney:
            let tier = appState.disneyPassTier
            return BlockOutService.isBlockedOut(Date(), disney: tier) ? (blocked, tier.rawValue) : nil
        case .universal:
            let tier = appState.universalPassTier
            return BlockOutService.isBlockedOut(Date(), universal: tier) ? (blocked, tier.displayName) : nil
        case .seaworld:
            let tier = appState.seaworldPassTier
            if BlockOutService.isBlockedOut(Date(), seaworld: tier) { return (blocked, tier.rawValue) }
            // Aquatica has its own Bronze blockout dates, for passes that include it
            return BlockOutService.isAquaticaBlockedOut(Date(), seaworld: tier) ? ("Aquatica blocked out today", tier.rawValue) : nil
        }
    }

    var body: some View {
        if let notice {
            Button { showCalendar = true } label: {
                NoticeRow(symbol: "nosign", tint: Theme.loss, title: notice.title, detail: "\(notice.pass), tap for the calendar") { RowChevron() }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showCalendar) {
                NavigationStack {
                    // Its title row has the way out
                    CrowdCalendarView(resort: appState.selectedResort)
                        .safeAreaPadding(.top, 16)
                        .background(Theme.canvas.ignoresSafeArea())
                }
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.canvas)
            }
        }
    }
}
