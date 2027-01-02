import SwiftData
import SwiftUI

/// Layouts and display options, and a checklist that leads to the settings that already exist.
/// Nothing here is required, and nothing set elsewhere is asked for again.
struct PocketSetupView: View {
    @Query(sort: \Guest.name) private var guests: [Guest]
    @State private var showsParty = false
    @State private var showsBudget = false
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    private var preferences: PocketPreferences { .shared }

    var body: some View {
        let passes = PocketPassCard.all(appState: appState, guests: guests, periods: [])
        let hasPass = !passes.isEmpty
        let preset = preferences.layout.preset ?? .suggested(hasPass: hasPass)
        List {
            Section {
                ForEach(PocketPreset.allCases) { option in
                    Button { preferences.choose(option) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol).foregroundStyle(Theme.accent).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text(option.detail).font(.footnote).pocketQuiet()
                            }
                            Spacer()
                            if option == preset { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.accent) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == preset ? .isSelected : [])
                }
            } header: {
                ListSectionHeader(title: "Layout")
            } footer: {
                Text(PocketFormText.layouts)
            }

            if preset == .custom { blocks(hasPass: hasPass) }

            Section {
                Toggle("Today's Bar Above the Tabs", isOn: Binding(get: { preferences.showsBar }, set: { preferences.showsBar = $0 }))
                Toggle("Hide Amounts", isOn: Binding(get: { preferences.hidesAmounts }, set: { preferences.hidesAmounts = $0 }))
                Toggle("Outdoor Contrast", isOn: Binding(get: { preferences.highContrast }, set: { preferences.highContrast = $0 }))
            } header: {
                ListSectionHeader(title: "Display")
            } footer: {
                Text("The bar shows only on a day you're visiting. Hide Amounts covers totals and prices in Passholder Tools and the bar, for VoiceOver too; the forms and other screens still show them. These stay on this phone.")
            }

            Section {
                Button { PocketRouter.shared.leave { appState.showResortPicker = true } } label: {
                    step("Resort", appState.selectedResort.shortName, done: true)
                }
                NavigationLink { AnnualPassView() } label: {
                    step("Passes & Expiry Dates", passSummary(passes), done: hasPass && passes.allSatisfy { $0.expiry != nil })
                }
                PocketManageLink {
                    step("What You Paid", hasPass ? "\(passes.filter { $0.cost > 0 }.count) of \(passes.count) set" : "Add a pass first",
                         done: hasPass && passes.allSatisfy { $0.cost > 0 })
                }
                Button { showsParty = true } label: {
                    step("Your Party", guests.isEmpty ? "Just you" : NameList.format(guests.map(\.name)), done: !guests.isEmpty)
                }
                NavigationLink { TripPlannerView() } label: {
                    step("Next Trip", TripService.shared.countdownText ?? "Not planned", done: TripService.shared.trip != nil)
                }
                Button { showsBudget = true } label: {
                    let budget = appState.tripBudget(for: appState.selectedResort)
                    step("Spending Goal", budget > 0 ? pocketMoney(budget, whole: true) : "None", done: budget > 0)
                }
            } header: {
                ListSectionHeader(title: "Checklist")
            } footer: {
                Text("All optional. These are the app's usual settings, so a change here shows everywhere.")
            }
        }
        .buttonStyle(.plain)
        .navigationTitle("Display & Setup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if preset == .custom { ToolbarItem(placement: .primaryAction) { EditButton() } }
        }
        .pocketScreen()
        .sheet(isPresented: $showsParty) {
            // Its title row has the way out
            EditPartyView()
                .safeAreaPadding(.top, 16)
                .background(Theme.canvas.ignoresSafeArea())
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.canvas)
        }
        .sheet(isPresented: $showsBudget) { TripBudgetSheet(resort: appState.selectedResort) }
        // Seeing this screen is enough: the setup card doesn't need to ask again
        .onDisappear { preferences.setupDone = true }
    }

    private func passSummary(_ passes: [PocketPassCard]) -> String {
        guard !passes.isEmpty else { return "None added" }
        let missing = passes.filter { $0.expiry == nil }.count
        return "\(passes.count) \(passes.count == 1 ? "pass" : "passes")" + (missing > 0 ? ", \(missing) without a date" : "")
    }

    private func step(_ title: String, _ detail: String, done: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? AnyShapeStyle(Theme.gain) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                PocketText(detail).font(.footnote).pocketQuiet()
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Done" : "Not set")
    }

    // MARK: Custom layout

    @ViewBuilder private func blocks(hasPass: Bool) -> some View {
        let shown = preferences.layout.sections(hasPass: hasPass)
        Section {
            ForEach(shown) { section in
                Toggle(section.title, isOn: Binding(get: { true }, set: { _ in
                    preferences.layout.customize(hasPass: hasPass) { $0.removeAll { $0 == section } }
                }))
            }
            .onMove { from, to in preferences.layout.customize(hasPass: hasPass) { $0.move(fromOffsets: from, toOffset: to) } }
            ForEach(PocketSection.allCases.filter { !shown.contains($0) }) { section in
                Toggle(section.title, isOn: Binding(get: { false }, set: { _ in
                    preferences.layout.customize(hasPass: hasPass) { $0.append(section) }
                }))
                .moveDisabled(true)
            }
        } header: {
            ListSectionHeader(title: "Blocks")
        } footer: {
            Text("Drag to change the order, or tap Edit.")
        }
    }
}
