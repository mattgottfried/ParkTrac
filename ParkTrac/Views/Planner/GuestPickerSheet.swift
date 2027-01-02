import SwiftUI
import SwiftData

/// Who's with you today: everyone you've added, and a form for someone new.
struct GuestPickerSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Guest.name) private var allGuests: [Guest]
    @Environment(\.modelContext) private var context
    @State private var showAddForm = false
    @State private var newName = ""
    @State private var newHasDisney = false
    @State private var newHasUniversal = false
    @State private var newHasSeaWorld = false
    @State private var newIsFrequent = true
    @State private var saveFailure: SaveFailure?

    private var subtitle: String {
        let party = appState.namedPartyMembers
        return party.isEmpty ? "Tap everyone who's with you today" : "\(DayWords.names(party)) \(party.count == 1 ? "is" : "are") already in"
    }

    var body: some View {
        // The people who come often first, each group by name
        let guests = allGuests.filter(\.isFrequent) + allGuests.filter { !$0.isFrequent }
        SheetPage(title: "Who's Coming?", subtitle: subtitle) {
            if !guests.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(guests) { guest in
                        if guest.persistentModelID != guests.first?.persistentModelID { RowDivider(inset: 38) }
                        guestRow(guest)
                    }
                }
                .cardStyle()
            }
            if showAddForm {
                addGuestForm
            } else {
                Button("Add Someone New") { withAnimation { showAddForm = true } }.buttonStyle(.wideWhite)
            }
        } footer: {
            Button("Done") { dismiss() }.buttonStyle(.wideGold)
        }
        .saveFailureAlert($saveFailure)
    }

    /// Guests are keyed by name — stable across launches and readable in My Day
    private func key(_ guest: Guest) -> String {
        guest.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func toggle(_ guest: Guest) {
        let name = key(guest)
        guard !name.isEmpty else { return }
        if appState.todayGuestNames.contains(name) {
            appState.todayGuestNames.removeAll { $0 == name }
        } else {
            appState.todayGuestNames.append(name)
        }
    }

    private func guestRow(_ guest: Guest) -> some View {
        let isSelected = appState.todayGuestNames.contains(key(guest))
        let resort = appState.selectedResort
        return Button { toggle(guest) } label: {
            HStack(spacing: 12) {
                DayPickTick(isOn: isSelected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(guest.name).type(16, .semibold)
                    Text(guest.hasPass(at: resort) ? "Has a \(resort.shortName) pass" : "No pass, needs a ticket").type(13.5).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
    }

    private var cleanName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var addGuestForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "Someone new") { Button("Cancel") { withAnimation { showAddForm = false } } }
            TextField("Name", text: $newName).textContentType(.name).submitLabel(.done).fieldBox()
            Text("Which passes do they have?").type(15).foregroundStyle(.secondary)
            WrappingRow {
                ChoiceChip(title: ParkGroup.disney.shortName, isSelected: newHasDisney) { newHasDisney.toggle() }
                ChoiceChip(title: ParkGroup.universal.shortName, isSelected: newHasUniversal) { newHasUniversal.toggle() }
                ChoiceChip(title: ParkGroup.seaworld.shortName, isSelected: newHasSeaWorld) { newHasSeaWorld.toggle() }
            }
            Toggle("Comes often", isOn: $newIsFrequent).type(16).tint(Theme.gain)
            Button { addGuest() } label: {
                Text("Add Guest").type(16, .semibold).foregroundStyle(Theme.accentText)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Theme.raised, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.hairline))
                    .contentShape(Capsule())
                    .opacity(cleanName.isEmpty ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            .disabled(cleanName.isEmpty)
        }
        .cardStyle()
    }

    private func addGuest() {
        let name = cleanName
        guard !name.isEmpty else { return }
        do {
            try context.insertAndSave(Guest(name: name, hasDisneyPass: newHasDisney, hasUniversalPass: newHasUniversal,
                                            hasSeaWorldPass: newHasSeaWorld, isFrequent: newIsFrequent))
        } catch {
            saveFailure = SaveFailure(name, error) { addGuest() }
            return
        }
        newName = ""; newHasDisney = false; newHasUniversal = false; newHasSeaWorld = false; newIsFrequent = true
        showAddForm = false
    }
}
