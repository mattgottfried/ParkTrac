import SwiftUI
import SwiftData

/// Bucket List → Characters: a checklist of character meet-and-greets, seeded from
/// `allCharacterAppearances` (`CharacterData.swift`) the same way restaurants and hotels are
/// seeded — insert-only, keyed by character + park, so custom entries always survive.
struct CharacterMeetListView: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query(sort: \CharacterMeet.character) private var allCharacters: [CharacterMeet]
    @State private var isSearching = false
    @State private var searchText: String = ""
    @State private var selected: CharacterMeet?
    @State private var metFilter: BucketVisitedFilter = .all
    /// nil = every park
    @State private var park: String?
    @State private var showAddSheet = false

    private var resortCharacters: [CharacterMeet] {
        allCharacters.filter { $0.resort == appState.selectedResort.rawValue }
    }

    private func filtered(_ characters: [CharacterMeet]) -> [CharacterMeet] {
        characters
            .filter { searchText.isEmpty || $0.character.localizedCaseInsensitiveContains(searchText) }
            .filter {
                switch metFilter {
                case .all: return true
                case .visited: return $0.isMet
                case .notVisited: return !$0.isMet
                }
            }
            .filter { park == nil || $0.park == park }
    }

    /// The resort's parks that have someone to meet, then any other place you've added
    private func parks(_ characters: [CharacterMeet]) -> [String] {
        let used = Set(characters.map(\.park)).subtracting([""])
        let known = PassPark.parks(at: appState.selectedResort).map(\.name).filter(used.contains)
        return known + used.subtracting(known).sorted()
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resortCharacters = resortCharacters
        let filtered = filtered(resortCharacters)
        List {
            Section {
                BucketListTop(tab: $selectedTab, resort: appState.selectedResort, showsCard: !isSearching).onPage()
                if !resortCharacters.isEmpty { chips(parks(resortCharacters)).onPage() }
                if filtered.isEmpty { nothing(isListEmpty: resortCharacters.isEmpty).onPage() }
            }
            if !filtered.isEmpty {
                Section {
                    ForEach(filtered) { character in
                        Button { selected = character } label: { CharacterMeetRow(character: character, showsPark: park == nil) }
                            .bucketListRow()
                    }
                }
            }
        }
        .bucketList()
        .safeAreaInset(edge: .top, spacing: 0) {
            if isSearching { BucketSearchField(text: $searchText, prompt: "Search characters") }
        }
        .pageTitle("Bucket List") {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isSearching.toggle() }
                if !isSearching { searchText = "" }
            } label: { RoundButtonLabel("magnifyingglass", isOn: isSearching) }
                .buttonStyle(.plain)
                .accessibilityLabel(isSearching ? "Close search" : "Search")
            Button { showAddSheet = true } label: { RoundButtonLabel("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add character")
        }
        .onChange(of: appState.selectedResort) { _, _ in park = nil }
        .sheet(item: $selected) { CharacterMeetDetailView(character: $0) }
        .sheet(isPresented: $showAddSheet) { AddCharacterMeetSheet(resort: appState.selectedResort) }
    }

    private func chips(_ parks: [String]) -> some View {
        ChipRow {
            ChoiceChip(title: "Not Met", isSelected: metFilter == .notVisited) { metFilter = metFilter == .notVisited ? .all : .notVisited }
            ForEach(parks, id: \.self) { name in
                ChoiceChip(title: BucketPlace.shortName(name), isSelected: park == name) { park = park == name ? nil : name }
            }
            ChoiceChip(title: "Met", isSelected: metFilter == .visited) { metFilter = metFilter == .visited ? .all : .visited }
        }
    }

    @ViewBuilder
    private func nothing(isListEmpty: Bool) -> some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText).frame(maxWidth: .infinity, minHeight: 280)
        } else if isListEmpty {
            // Nothing at this resort yet (the seeded list is Orlando-only)
            BucketEmptyNote(title: "No Characters Yet", symbol: "star.circle",
                            text: "Add the characters you want to meet at \(appState.selectedResort.shortName).",
                            button: "Add Character", isGold: true) { showAddSheet = true }
        } else {
            BucketEmptyNote(title: "No Matches", symbol: "line.3.horizontal.decrease.circle",
                            text: "No characters match the current filters.", button: "Clear Filters") {
                metFilter = .all
                park = nil
            }
        }
    }
}

private struct CharacterMeetRow: View {
    let character: CharacterMeet
    /// Not needed while the list is one park's
    let showsPark: Bool

    var body: some View {
        let isMet = character.isMet
        BucketRow(isDone: isMet, state: isMet ? "Met" : "Not met", title: character.character,
                  detail: BucketText.joined([showsPark ? character.park : nil, character.location, isMet ? character.metDate.map(BucketText.day) : nil]),
                  // Checking for photos loads them, so only look where there can be some
                  hasPhotos: isMet && !character.photoData.isEmpty)
    }
}

// MARK: - Detail

struct CharacterMeetDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let character: CharacterMeet

    @State private var isMet: Bool
    @State private var metDate: Date
    @State private var dateChanged = false
    @State private var notes: String
    @State private var savedPhotos: [Data] = []
    @State private var addedPhotos: [Data] = []
    @State private var isLoadingPhotos = false
    @State private var isAskingToClose = false
    @State private var isAskingToRemove = false
    @State private var saveFailure: SaveFailure?

    init(character: CharacterMeet) {
        self.character = character
        _isMet = State(initialValue: character.isMet)
        _metDate = State(initialValue: character.metDate ?? .now)
        _notes = State(initialValue: character.notes)
    }

    private var hasChanges: Bool {
        isMet != character.isMet || dateChanged || isLoadingPhotos || !addedPhotos.isEmpty || notes != character.notes
    }

    var body: some View {
        let hasChanges = hasChanges
        SheetPage(title: character.character, subtitle: BucketText.joined([character.park, character.location]),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            if isMet { metPage } else { Text("Not met yet").type(17, .semibold) }
        } footer: {
            if isMet {
                Button(isLoadingPhotos ? "Adding Photos" : "Save", action: save).buttonStyle(.wideGold).disabled(isLoadingPhotos)
            } else {
                Button("We Met Them") { withAnimation(.snappy(duration: 0.25)) { isMet = true } }.buttonStyle(.wideGold)
            }
        }
        .onAppear { if savedPhotos.isEmpty { savedPhotos = character.photoData } }
        .onChange(of: metDate) { _, _ in dateChanged = true }
        .confirmationDialog("Remove the tick?", isPresented: $isAskingToRemove, titleVisibility: .visible) {
            Button("Remove Tick", role: .destructive, action: removeTick)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The date is cleared. Your photos and notes are kept.")
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .bucketSheetSize(isDone: isMet, title: character.character, short: 240, full: .fraction(0.66))
    }

    @ViewBuilder
    private var metPage: some View {
        // Ticked long ago without a date? Then there isn't one until you pick it.
        let hasDate = dateChanged || character.metDate != nil || !character.isMet
        BucketDoneRow(title: "Met") {
            DatePick(label: "Date", date: $metDate, text: hasDate ? nil : "Add Date")
        }
        .cardStyle()
        BucketPhotosCard(saved: savedPhotos, added: $addedPhotos, isLoading: $isLoadingPhotos)
        BucketNotesCard(notes: $notes)
        HStack {
            Spacer(minLength: 0)
            Button("Remove Tick") {
                // Not saved yet? Then there's nothing to take back.
                if character.isMet { isAskingToRemove = true } else { withAnimation(.snappy(duration: 0.25)) { isMet = false } }
            }
            .buttonStyle(BucketLinkStyle(isQuiet: true))
            .disabled(isLoadingPhotos)
        }
    }

    private func save() {
        store(isMet: true, date: dateChanged || !character.isMet ? metDate : character.metDate) { save() }
    }

    private func removeTick() { store(isMet: false, date: nil) { removeTick() } }

    private func store(isMet: Bool, date: Date?, retry: @escaping @MainActor () -> Void) {
        let before = (character.isMet, character.metDate, character.notes)
        let photos = addedPhotos.isEmpty ? [] : character.photoData
        character.isMet = isMet
        character.metDate = date
        character.notes = notes
        if !addedPhotos.isEmpty { character.photoData = photos + addedPhotos }
        do {
            try RecordSaving.save(context)
            dismiss()
        } catch {
            // As it was, in case you give up. The sheet keeps what you entered.
            (character.isMet, character.metDate, character.notes) = before
            if !addedPhotos.isEmpty { character.photoData = photos }
            saveFailure = SaveFailure("Your changes", error, retry: retry)
        }
    }
}

// MARK: - Add Custom Character

private struct AddCharacterMeetSheet: View {
    let resort: ParkGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var saveFailure: SaveFailure?
    @State private var isAskingToClose = false
    @State private var character = ""
    @State private var place: BucketPlacePick?
    @State private var typedPlace = ""
    @State private var location = ""

    private var hasChanges: Bool { ![character, typedPlace, location].allSatisfy { BucketText.trimmed($0).isEmpty } }

    var body: some View {
        SheetPage(title: "Add a Character", subtitle: BucketText.addingTo(resort),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            TextField("Name", text: $character).fieldBox()
            CardTitle("Which park?")
            BucketPlaceChips(places: BucketPlace.mainParks(at: resort), pick: $place, typed: $typedPlace)
            TextField("Where in the park, if you know", text: $location).fieldBox()
        } footer: {
            Button("Add to Bucket List", action: save).buttonStyle(.wideGold).disabled(BucketText.trimmed(character).isEmpty)
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .presentationDetents([.fraction(0.66), .large])
    }

    private func save() {
        let meet = CharacterMeet(
            character: BucketText.trimmed(character),
            park: place?.name(typed: typedPlace) ?? "",
            resort: resort.rawValue,
            location: BucketText.trimmed(location)
        )
        do {
            try context.insertAndSave(meet)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your character", error) { save() }
        }
    }
}
