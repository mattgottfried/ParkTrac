import SwiftUI

struct CharacterFinderView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""

    private var resort: String { appState.selectedResort.rawValue }

    private var filtered: [CharacterAppearance] {
        let search = searchText.trimmingCharacters(in: .whitespaces)
        return allCharacterAppearances
            .filter { $0.resort == resort }
            .filter { search.isEmpty ||
                $0.character.localizedCaseInsensitiveContains(search) ||
                $0.park.localizedCaseInsensitiveContains(search) ||
                $0.location.localizedCaseInsensitiveContains(search) }
    }

    private var grouped: [(park: String, items: [CharacterAppearance])] {
        let filtered = filtered
        var parks: [String] = []
        for item in filtered where !parks.contains(item.park) { parks.append(item.park) }
        return parks.map { park in (park, filtered.filter { $0.park == park }) }
    }

    var body: some View {
        let groups = grouped
        SettingsScroll(title: "Character Finder", spacing: 14) {
            SettingsResortSwitch()
            searchField
            SmallPrint("Times are approximate and change daily. Check the \(appState.selectedResort.tabName) app or Guest Services before you go.")
            ForEach(groups, id: \.park) { group in
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(group.park)
                    ForEach(group.items) { item in
                        if item.id != group.items.first?.id { RowDivider() }
                        row(item)
                    }
                }
                .cardStyle()
            }
            if groups.isEmpty {
                ContentUnavailableView("No Characters Found", systemImage: "figure.wave",
                    description: Text("Try a different search."))
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Character, park or place", text: $searchText)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("Clear search")
            }
        }
        .type(17)
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row(_ item: CharacterAppearance) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.character).type(17, .semibold)
                Spacer(minLength: 8)
                Text(Self.times(item.typicalTimes)).type(15, .semibold).foregroundStyle(Theme.accentText).fixedSize()
            }
            Text(Self.place(item)).type(13.5).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "Park open–7pm" → "Opening to 7 PM"
    private static func times(_ raw: String) -> String {
        raw.replacingOccurrences(of: "Park open", with: "Opening")
            .replacingOccurrences(of: "–", with: " to ")
            .replacingOccurrences(of: "([0-9])am", with: "$1 AM", options: .regularExpression)
            .replacingOccurrences(of: "([0-9])pm", with: "$1 PM", options: .regularExpression)
    }

    /// Where, then the note: "Town Square Theater, Lightning Lane required"
    private static func place(_ item: CharacterAppearance) -> String {
        guard !item.notes.isEmpty else { return item.location }
        var note = item.notes
        for mark in [" — ", "; ", " / "] { note = note.replacingOccurrences(of: mark, with: ", ") }
        if !note.hasPrefix("Lightning Lane") { note = note.prefix(1).lowercased() + note.dropFirst() }
        return "\(item.location), \(note)"
    }
}
