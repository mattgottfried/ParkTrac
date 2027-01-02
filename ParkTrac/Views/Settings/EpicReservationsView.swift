import SwiftUI
import SwiftData

/// Epic Universe on a pass: visits booked and how many each person holds, dates being watched,
/// then everyone's pass and blocked dates. Booking happens in the Universal app; this just keeps
/// track (shared with the other phone).
struct EpicReservationsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \Guest.name) private var guests: [Guest]
    @State private var service = EpicReservationService.shared
    @State private var availability = EpicAvailabilityService.shared
    @State private var showAdd = false
    @State private var showWatch = false
    @State private var editing: EpicReservation?
    @State private var newMemberName = ""
    @State private var saveFailure: SaveFailure?

    /// The pass in Settings first, then party members with a Universal pass.
    private var members: [EpicPassMember] {
        EpicPassMembers.build(selfName: appState.raterOneLabel, selfTier: appState.universalPassTier,
                              selfEpic: appState.universalPassEpic,
                              guests: guests.map { .init(name: $0.name, hasUniversalPass: $0.hasUniversalPass,
                                                         tierRaw: $0.universalPassTier, hasEpic: $0.hasEpicUniverse) })
    }

    var body: some View {
        let members = self.members
        let epicMembers = members.filter(\.hasEpic)
        let today = EpicDay.key(.now)
        List {
            visitsSection(epicMembers, today: today)
            watchSection(canAdd: !epicMembers.isEmpty)
            myPassSection(today: today)
            ForEach(guests.filter(\.hasUniversalPass)) { guest in
                Section { GuestPassRows(guest: guest, today: today) }.listRowBackground(Theme.card)
            }
            addMemberSection
        }
        .cardList()
        .pageTitle("Epic Universe")
        .sheet(isPresented: $showAdd) {
            EpicReservationSheet(members: members, existing: nil) { service.save($0) }
        }
        .sheet(isPresented: $showWatch) {
            EpicReservationSheet(members: members, existing: nil, isWatch: true) { r in
                service.saveWish(EpicWish(day: r.day, memberKeys: r.memberKeys, memberNames: r.memberNames))
                Task { await availability.checkIfDue(force: true) }
            }
        }
        .sheet(item: $editing) { r in
            EpicReservationSheet(members: members, existing: r) { service.save($0) }
        }
        .task { await availability.checkIfDue(force: true) }
        .refreshable { await availability.checkIfDue(force: true) }
        .saveFailureAlert($saveFailure)
    }

    // MARK: Visits

    private func visitsSection(_ epicMembers: [EpicPassMember], today: String) -> some View {
        let upcoming = service.upcoming
        return Section {
            CardTitle(title: "Your visits") {
                Button("Log a Visit") { showAdd = true }
                    .disabled(epicMembers.isEmpty)
                    .opacity(epicMembers.isEmpty ? 0.45 : 1)
            }
            .listRowSeparator(.hidden)
            if upcoming.isEmpty {
                Text("No visits booked yet.").type(16).foregroundStyle(.secondary)
            }
            ForEach(upcoming) { r in
                Button { editing = r } label: {
                    CardRow(symbol: "calendar", title: EpicDay.spoken(r.day), detail: Self.detail(r)) {
                        HStack(spacing: 8) {
                            if r.day == today { Text("Today").type(14, .bold).foregroundStyle(Theme.gain) }
                            RowChevron()
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) { service.remove(r.id) } label: { Label("Cancelled", systemImage: "xmark") }
                }
            }
            if epicMembers.isEmpty {
                SmallPrint("Turn on Includes Epic Universe for a pass below, or in Annual Passes, to keep track of visits.")
            } else {
                VStack(spacing: 12) {
                    ForEach(epicMembers) { m in
                        let held = EpicReservationRules.held(by: m.key, in: service.reservations, today: today)
                        HStack {
                            Text(m.name).type(16)
                            Spacer(minLength: 8)
                            Text("\(held) of \(EpicReservationRules.maxHeld) held").type(16, .bold, .rounded).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                    SmallPrint("Each person can hold \(EpicReservationRules.maxHeld) reservations at a time. Pass visits start January 4, 2027.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
            }
        }
        .listRowBackground(Theme.card)
    }

    /// "Matt and Heather, meet at 9 by the gate"
    private static func detail(_ r: EpicReservation) -> String {
        let names = r.memberNames.formatted(.list(type: .and))
        return r.note.isEmpty ? names : names.isEmpty ? r.note : "\(names), \(r.note)"
    }

    // MARK: Watching

    private func watchSection(canAdd: Bool) -> some View {
        let wishes = service.activeWishes
        return Section {
            CardTitle(title: "Watching for a spot") {
                Button("Watch a Date") { showWatch = true }
                    .disabled(!canAdd)
                    .opacity(canAdd ? 1 : 0.45)
            }
            .listRowSeparator(.hidden)
            if wishes.isEmpty {
                Text("No dates watched yet.").type(16).foregroundStyle(.secondary)
            }
            ForEach(wishes) { w in
                watchRow(w, status: availability.status(for: w))
                    .swipeActions {
                        Button(role: .destructive) { service.removeWish(w.id) } label: { Label("Stop Watching", systemImage: "xmark") }
                    }
            }
            VStack(alignment: .leading, spacing: 12) {
                SmallPrint("You get an alert when a date opens for everyone going. Book it in the Universal app, then tap I Booked It.")
                HStack {
                    Link("Universal's Calendar", destination: EpicUniverseAccess.availabilityURL)
                        .type(16, .semibold).buttonStyle(TextButtonStyle(grow: 10)).padding(-10)
                    Spacer(minLength: 8)
                    if !wishes.isEmpty {
                        // Required by Parky's API terms on any screen showing its data
                        Link(EpicAvailability.attributionText, destination: EpicAvailability.attributionURL)
                            .type(13.5, .semibold).buttonStyle(TextButtonStyle(grow: 10)).padding(-10)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Theme.card)
    }

    private func watchRow(_ w: EpicWish, status: EpicAvailability.Status) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(EpicDay.spoken(w.day)).type(17, .semibold)
                Text(w.memberNames.formatted(.list(type: .and))).type(14).foregroundStyle(.secondary)
                Text(status.label).type(14, .semibold).foregroundStyle(status == .open ? Theme.gain : .secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button("I Booked It") { service.book(w) }
                .buttonStyle(SmallButtonStyle(isGold: status == .open))
        }
    }

    // MARK: Passes and blocked dates

    private func myPassSection(today: String) -> some View {
        let tier = appState.universalPassTier
        let hasEpic = appState.universalPassEpic
        return Section {
            NavigationLink(value: AppRoute.pass(.universal, holder: PassHolders.me)) {
                CardRow(title: appState.raterOneLabel,
                        detail: tier == .none ? "No Universal pass set" : "\(tier.displayName) \(hasEpic ? "with" : "without") Epic Universe") {
                    Text("Your Pass").type(16, .semibold).foregroundStyle(Theme.accentText)
                }
            }
            if hasEpic && tier != .none { BlockedDates(tier: tier, today: today) }
        } header: {
            PageSection("Passes and blocked dates").foregroundStyle(.primary).textCase(nil)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
        }
        .listRowBackground(Theme.card)
    }

    private var addMemberSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField("Add a pass member", text: $newMemberName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { addMember() }
                        .fieldBox()
                    Button("Add") { addMember() }
                        .buttonStyle(.smallGold)
                        .disabled(newMemberName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                SmallPrint("Blocked dates are from Universal's calendar, checked December 2026, through December 2027. Universal can change them, so check its calendar before you book.")
                Link("Universal's Calendar", destination: EpicUniverseAccess.availabilityURL)
                    .type(16, .semibold).buttonStyle(TextButtonStyle(grow: 10)).padding(-10)
            }
            .padding(.horizontal, 8).padding(.vertical, 6).onPage()
        }
    }

    private func addMember() {
        let name = newMemberName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            if let g = guests.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                g.hasUniversalPass = true
                try RecordSaving.save(context)
            } else {
                try context.insertAndSave(Guest(name: name, hasUniversalPass: true,
                                                universalPassTier: UniversalPassTier.power.rawValue))
            }
            newMemberName = ""
        } catch {
            saveFailure = SaveFailure(name, error) { addMember() }
        }
    }
}

/// A party guest's Universal tier and Epic add-on, edited in place, and the dates it's blocked.
private struct GuestPassRows: View {
    @Bindable var guest: Guest
    let today: String
    @Environment(\.modelContext) private var context

    private var tier: UniversalPassTier { UniversalPassTier(rawValue: guest.universalPassTier) ?? .none }

    var body: some View {
        HStack {
            Text(guest.name).type(17, .semibold)
            Spacer(minLength: 8)
            Menu {
                Picker("\(guest.name)'s pass", selection: Binding(get: { tier }, set: { new in
                    guest.universalPassTier = new.rawValue
                    save()
                })) {
                    ForEach(UniversalPassTier.pickerOptions(current: tier), id: \.self) { Text($0.displayName).tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(tier.displayName).type(16, .semibold)
                    Image(systemName: "chevron.down").type(12, .bold)
                }
                .foregroundStyle(Theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(guest.name)'s pass")
            .accessibilityValue(tier.displayName)
        }
        Toggle("Includes Epic Universe", isOn: Binding(get: { guest.hasEpicUniverse }, set: { new in
            guest.hasEpicUniverse = new
            save()
        }))
        .type(17)
        .tint(Theme.gain)
        .frame(minHeight: 44)
        if guest.hasEpicUniverse && tier != .none { BlockedDates(tier: tier, today: today) }
    }

    private func save() { context.saveOrReport("\(guest.name)'s pass") }
}

private struct BlockedDates: View {
    let tier: UniversalPassTier
    let today: String

    var body: some View {
        let ranges = EpicBlockouts.upcoming(for: tier, from: today)
        HStack(alignment: .top, spacing: 8) {
            if ranges.isEmpty {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.gain)
                Text("No blocked dates")
            } else {
                Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(Theme.loss)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Blocked")
                    ForEach(ranges, id: \.start) { Text(text($0)) }
                }
            }
        }
        .type(16)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// "March 15 to 27", "March 15 to April 3", with the year when it isn't this one
    private func text(_ range: EpicBlockouts.Range) -> String {
        guard let start = EpicDay.date(range.start), let end = EpicDay.date(range.end) else { return "" }
        var style = Date.FormatStyle.dateTime.month(.wide).day()
        style.timeZone = EpicDay.timeZone
        let year = range.end.prefix(4) == today.prefix(4) ? "" : ", \(range.end.prefix(4))"
        if range.start == range.end { return start.formatted(style) + year }
        let isSameMonth = range.start.prefix(7) == range.end.prefix(7)
        let last = isSameMonth ? "\(Int(range.end.suffix(2)) ?? 0)" : end.formatted(style)
        return "\(start.formatted(style)) to \(last)\(year)"
    }
}

/// Add or edit one visit, or pick a date to watch: the day, who's going, a note, and live warnings.
struct EpicReservationSheet: View {
    let members: [EpicPassMember]
    let existing: EpicReservation?
    /// Picking a day to watch rather than logging a booked one
    var isWatch: Bool = false
    let onSave: (EpicReservation) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date = EpicDay.date(EpicBlockouts.firstPassDay) ?? .now
    @State private var selected: Set<String> = []
    @State private var note = ""

    private var epicMembers: [EpicPassMember] { members.filter(\.hasEpic) }
    private var chosen: [EpicPassMember] { epicMembers.filter { selected.contains($0.key) } }
    private var issues: [EpicReservationRules.Issue] {
        EpicReservationRules.issues(day: EpicDay.key(date), members: chosen,
                                    reservations: EpicReservationService.shared.reservations,
                                    today: EpicDay.key(.now), editing: existing?.id)
    }
    private var earliest: Date {
        max(Calendar.current.startOfDay(for: .now), EpicDay.date(EpicBlockouts.firstPassDay) ?? .now)
    }
    private var title: String { isWatch ? "Watch a Date" : existing == nil ? "Log a Visit" : "Edit Visit" }
    private var button: String { isWatch ? "Watch This Date" : existing == nil ? "Save Visit" : "Save Changes" }

    var body: some View {
        SheetPage(title: title, subtitle: isWatch ? "Get an alert when it opens" : "One you've booked in the Universal app", spacing: 14) {
            DatePicker("Visit day", selection: $date, in: earliest..., displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Theme.accent)
                .cardStyle(padding: 10)
            PageSection("Who's going?")
            WrappingRow(spacing: 8) {
                ForEach(epicMembers) { m in
                    let isOn = selected.contains(m.key)
                    ChoiceChip(title: m.name, isSelected: isOn) {
                        if isOn { selected.remove(m.key) } else { selected.insert(m.key) }
                    }
                    .accessibilityHint(m.tier.displayName)
                }
            }
            // Also shown when watching: a blocked or full-up day isn't worth waiting on
            ForEach(issues, id: \.message) { issue in
                EpicWarning(text: issue.message)
            }
            if !isWatch {
                TextField("Note, like a confirmation number", text: $note).fieldBox()
            }
        } footer: {
            Button(button) { save() }
                .buttonStyle(.wideGold)
                .disabled(chosen.isEmpty)
        }
        .presentationDetents([.fraction(0.82), .large])
        .onAppear {
            if let existing {
                date = EpicDay.date(existing.day) ?? date
                selected = Set(existing.memberKeys)
                note = existing.note
            } else {
                if date < earliest { date = earliest }
                selected = Set(epicMembers.map(\.key))
            }
        }
    }

    private func save() {
        var r = existing ?? EpicReservation(day: "", memberKeys: [], memberNames: [])
        r.day = EpicDay.key(date)
        r.memberKeys = chosen.map(\.key)
        r.memberNames = chosen.map(\.name)
        r.note = note.trimmingCharacters(in: .whitespaces)
        onSave(r)
        dismiss()
    }
}

private struct EpicWarning: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.accent)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .type(15)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.gold.opacity(0.22), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
