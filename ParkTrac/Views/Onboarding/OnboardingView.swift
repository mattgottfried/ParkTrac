import SwiftUI

/// One person's name while it's being typed
private struct PartyName: Identifiable {
    let id = UUID()
    var name: String
}

private extension [PartyName] {
    /// The names typed in, ready to save
    var clean: [String] { map { $0.name.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}

struct OnboardingView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var names = [PartyName(name: ""), PartyName(name: "")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("ThrillTrack").type(20, .bold, .serif).foregroundStyle(Theme.accentText)
                    Spacer()
                    Button("Skip") { finish() }
                        .type(16, .semibold)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Who's in your party?").type(34, .bold, .serif).accessibilityAddTraits(.isHeader)
                    Text("Add everyone's name. You can each rate the restaurants and hotels you try.")
                        .type(17).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 44)
                PartyNamesCard(names: $names)
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                SmallPrint("You can change this later in Settings, under Your Party.").multilineTextAlignment(.center)
                Button("Start Exploring") { finish() }
                    .buttonStyle(.wideGold)
                    .disabled(names.clean.isEmpty)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, 8)
            .background(Theme.canvas)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .tint(Theme.accent)
        .onAppear {
            // Opened again from Settings: keep who's already there
            let saved = appState.namedPartyMembers
            if !saved.isEmpty { names = saved.map { PartyName(name: $0) } }
        }
    }

    private func finish() {
        let valid = names.clean
        appState.partyMembers = valid.isEmpty ? ["Me"] : valid
        appState.hasCompletedOnboarding = true
        dismiss()
    }
}

// MARK: - Your Party

/// Who's in the party, and whose names go beside the stars. Pushed from Settings, or a sheet.
struct EditPartyView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var names: [PartyName] = []
    @State private var raterOne = ""
    @State private var raterTwo = ""

    var body: some View {
        SettingsScroll(title: "Your Party") {
            PartyNamesCard(names: $names)
            VStack(alignment: .leading, spacing: 10) {
                CardTitle("Who rates")
                SmallPrint("These two names show beside the stars on restaurants and hotels.")
                HStack(spacing: 10) {
                    TextField(AppState.defaultRaterOneName, text: $raterOne).fieldBox().accessibilityLabel("First reviewer")
                    TextField(AppState.defaultRaterTwoName, text: $raterTwo).fieldBox().accessibilityLabel("Second reviewer")
                }
                .textContentType(.name)
            }
            .cardStyle()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Save", action: save)
                .buttonStyle(.wideGold)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, 8)
                .background(Theme.canvas)
        }
        .onAppear {
            guard names.isEmpty else { return }
            let saved = appState.partyMembers
            names = (saved.isEmpty ? [""] : saved).map { PartyName(name: $0) }
            raterOne = appState.raterOneName
            raterTwo = appState.raterTwoName
        }
    }

    private func save() {
        let valid = names.clean
        appState.partyMembers = valid.isEmpty ? ["Me"] : valid
        appState.raterOneName = raterOne
        appState.raterTwoName = raterTwo
        dismiss()
    }
}

// MARK: - The names

private struct PartyNamesCard: View {
    @Binding var names: [PartyName]
    @FocusState private var focused: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($names) { $person in
                HStack(spacing: 12) {
                    Image(systemName: "person.fill").type(16).foregroundStyle(Theme.accentText)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentText.opacity(0.13), in: Circle())
                        .accessibilityHidden(true)
                    TextField("Name", text: $person.name)
                        .type(17, .semibold)
                        .textContentType(.name)
                        .submitLabel(person.id == names.last?.id ? .done : .next)
                        .focused($focused, equals: person.id)
                        .onSubmit { focusNext(after: person.id) }
                    if names.count > 1 {
                        Button { names.removeAll { $0.id == person.id } } label: {
                            Image(systemName: "minus.circle").type(22).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(person.name.isEmpty ? "Remove" : "Remove \(person.name)")
                    }
                }
                .frame(minHeight: 44)
                RowDivider(inset: 48)
            }
            Button(action: add) {
                HStack(spacing: 12) {
                    Image(systemName: "plus").type(16, .bold).frame(width: 36, height: 36)
                    Text("Add a Person").type(16, .semibold)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .cardStyle()
    }

    private func add() {
        let person = PartyName(name: "")
        names.append(person)
        focused = person.id
    }

    private func focusNext(after id: UUID) {
        guard let index = names.firstIndex(where: { $0.id == id }), index + 1 < names.count else { focused = nil; return }
        focused = names[index + 1].id
    }
}
