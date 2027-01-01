import SwiftUI

struct TodayBlockOutBanner: View {
    let appState: AppState
    @State private var showCalendar = false

    private struct PassToday: Identifiable {
        let resort: String
        let tier: String
        let blocked: Bool
        var id: String { resort }
    }

    /// Your passes, with whether each one is blocked out today
    private var passes: [PassToday] {
        var list: [PassToday] = []
        if appState.disneyPassTier != .none {
            list.append(PassToday(resort: "Disney", tier: appState.disneyPassTier.rawValue,
                                  blocked: BlockOutService.isBlockedOut(Date(), disney: appState.disneyPassTier)))
        }
        if appState.universalPassTier != .none {
            list.append(PassToday(resort: "Universal", tier: appState.universalPassTier.displayName,
                                  blocked: BlockOutService.isBlockedOut(Date(), universal: appState.universalPassTier)))
        }
        if appState.seaworldPassTier != .none {
            list.append(PassToday(resort: "SeaWorld", tier: appState.seaworldPassTier.rawValue,
                                  blocked: BlockOutService.isBlockedOut(Date(), seaworld: appState.seaworldPassTier)))
        }
        return list
    }
    private var aquaticaBlocked: Bool {
        BlockOutService.isAquaticaBlockedOut(Date(), seaworld: appState.seaworldPassTier)
    }

    var body: some View {
        if !passes.isEmpty {
            Button { showCalendar = true } label: {
                bannerContent.dynamicTypeSize(...DynamicTypeSize.accessibility2)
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

    private var bannerContent: some View {
        HStack(spacing: 10) {
            if !passes.contains(where: \.blocked) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(passes.count == 1 ? "Your pass is open today"
                         : passes.count == 2 ? "Both passes open today" : "All your passes are open today")
                        .font(.caption.weight(.semibold))
                    Text(passes.map { "\($0.resort) \($0.tier)" }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                    aquaticaNote
                }
            } else {
                Image(systemName: "nosign").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(passes.filter(\.blocked)) { pass in
                        Text("\(pass.resort) \(pass.tier) — blocked today")
                            .font(.caption.weight(.semibold)).foregroundStyle(.red)
                    }
                    ForEach(passes.filter { !$0.blocked }) { pass in
                        Text("\(pass.resort) — open").font(.caption2).foregroundStyle(.green)
                    }
                    aquaticaNote
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.raised)
    }

    /// Aquatica has its own Bronze blockout dates, for passes that include it
    @ViewBuilder private var aquaticaNote: some View {
        if aquaticaBlocked {
            Text("Aquatica — blocked today for Bronze").font(.caption2).foregroundStyle(.red)
        }
    }
}
