import SwiftUI

/// Shown only when your pass doesn't work today at the resort you're in.
struct TodayBlockOutBanner: View {
    let appState: AppState
    @State private var showCalendar = false

    private var text: String? {
        switch appState.selectedResort {
        case .disney:
            return BlockOutService.isBlockedOut(Date(), disney: appState.disneyPassTier)
                ? "Your \(appState.disneyPassTier.rawValue) is blocked out today" : nil
        case .universal:
            return BlockOutService.isBlockedOut(Date(), universal: appState.universalPassTier)
                ? "Your \(appState.universalPassTier.displayName) pass is blocked out today" : nil
        case .seaworld:
            if BlockOutService.isBlockedOut(Date(), seaworld: appState.seaworldPassTier) {
                return "Your \(appState.seaworldPassTier.rawValue) pass is blocked out today"
            }
            // Aquatica has its own Bronze blockout dates, for passes that include it
            return BlockOutService.isAquaticaBlockedOut(Date(), seaworld: appState.seaworldPassTier)
                ? "Aquatica is blocked out today for Bronze" : nil
        }
    }

    var body: some View {
        if let text {
            Button { showCalendar = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "nosign").foregroundStyle(.red)
                    Text(text).font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.raised)
                .contentShape(Rectangle())
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showCalendar) {
                NavigationStack {
                    CrowdCalendarView(resort: appState.selectedResort)
                        .navigationTitle("Calendar")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showCalendar = false } } }
                }
            }
        }
    }
}
