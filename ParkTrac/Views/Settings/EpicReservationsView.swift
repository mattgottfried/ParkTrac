import SwiftUI
import SwiftData

/// Settings → Annual Passes → Epic Universe Reservations: who's holding how many reservations,
/// upcoming visits, each pass's Epic blockout dates, and the household's pass members.
/// Booking happens in the Universal app; this just keeps track (shared with the other phone).
struct EpicReservationsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \Guest.name) private var guests: [Guest]
    @State private var service = EpicReservationService.shared
    @State private var showAdd = false
    @State private var editing: EpicReservation?
    @State private var newMemberName = ""

    private var today: String { EpicDay.key(.now) }

    /// The pass in Settings first, then party members with a Universal pass.
    private var members: [EpicPassMember] {
        var out: [EpicPassMember] = []
        if appState.universalPassTier != .none {
            out.append(EpicPassMember(key: EpicPassMember.selfKey, name: appState.raterOneLabel,
                                      tier: appState.universalPassTier, hasEpic: appState.universalPassEpic))
        }
        for g in guests where g.hasUniversalPass && !g.name.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append(EpicPassMember(key: EpicPassMember.guestKey(g.name), name: g.name,
                                      tier: UniversalPassTier(rawValue: g.universalPassTier) ?? .none,
                                      hasEpic: g.hasEpicUniverse))
        }
        return out
    }

    var body: some View {
        List {
            heldSection
            upcomingSection
            blockoutSection
            membersSection
        }
        .navigationTitle("Epic Universe")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showAdd = true } label: { Label("Add Reservation", systemImage: "plus") }
                    .disabled(members.filter(\.hasEpic).isEmpty)
            }
        }
        .sheet(isPresented: $showAdd) {
            EpicReservationSheet(members: members, existing: nil) { service.save($0) }
        }
        .sheet(item: $editing) { r in
            EpicReservationSheet(members: members, existing: r) { service.save($0) }
        }
    }

    // MARK: Sections

    private var heldSection: some View {
        Section {
            let epicMembers = members.filter(\.hasEpic)
            if epicMembers.isEmpty {
                Text("Turn on \"Includes Epic Universe\" for a pass below or in Annual Passes to track reservations.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(epicMembers) { m in
                let held = EpicReservationRules.held(by: m.key, in: service.reservations, today: today)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).font(.subheadline.weight(.semibold))
                        Text(m.tier.displayName).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(held) of \(EpicReservationRules.maxHeld) held")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background((held >= EpicReservationRules.maxHeld ? Color.orange : Color.green).opacity(0.15),
                                    in: Capsule())
                        .foregroundStyle(held >= EpicReservationRules.maxHeld ? .orange : .green)
                }
            }
        } header: {
            Text("Reservations Held")
        } footer: {
            Text("Each Pass Member can hold up to \(EpicReservationRules.maxHeld) Epic Universe reservations at a time, for visits from January 4, 2027. A visit stops counting once its day has passed. Book in the Universal app, then add it here.")
        }
    }

    private var upcomingSection: some View {
        Section("Upcoming Visits") {
            if service.upcoming.isEmpty {
                Text("No upcoming Epic Universe reservations.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(service.upcoming) { r in
                Button { editing = r } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let d = EpicDay.date(r.day) {
                                Text(d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(NameList.format(r.memberNames)).font(.caption).foregroundStyle(.secondary)
                            if !r.note.isEmpty { Text(r.note).font(.caption2).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if r.day == today {
                            Text("Today").font(.caption.weight(.bold)).foregroundStyle(.green)
                        }
                    }
                }
                .foregroundStyle(.primary)
                .swipeActions {
                    Button(role: .destructive) { service.remove(r.id) } label: { Label("Cancelled", systemImage: "xmark") }
                }
            }
        }
    }

    private var blockoutSection: some View {
        Section {
            ForEach(members.filter(\.hasEpic)) { m in
                let ranges = EpicBlockouts.upcoming(for: m.tier, from: today)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(m.name) · \(m.tier.displayName)").font(.subheadline.weight(.semibold))
                    if ranges.isEmpty {
                        Text("No Epic Universe blockout dates").font(.caption).foregroundStyle(.green)
                    } else {
                        ForEach(ranges, id: \.start) { r in
                            Label(EpicBlockouts.text(r, today: today), systemImage: "calendar.badge.exclamationmark")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Epic Universe Blockout Dates")
        } footer: {
            Text("Silver dates are from Universal's blockout calendar (checked December 2026); Bronze dates are from published Pass Member calendars and unconfirmed. Universal can change dates without notice — check its calendar before booking.")
        }
    }

    private var membersSection: some View {
        Section {
            if appState.universalPassTier != .none {
                HStack {
                    Text(appState.raterOneLabel)
                    Spacer()
                    Text(appState.universalPassTier.displayName + (appState.universalPassEpic ? " + Epic" : ""))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
            ForEach(guests.filter(\.hasUniversalPass)) { guest in
                GuestPassRow(guest: guest)
            }
            HStack {
                TextField("Add a pass member (e.g. \(appState.raterTwoLabel))", text: $newMemberName)
                Button("Add") {
                    let name = newMemberName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    if let g = guests.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                        g.hasUniversalPass = true
                    } else {
                        context.insert(Guest(name: name, hasUniversalPass: true, universalPassTier: UniversalPassTier.power.rawValue))
                    }
                    try? context.save()
                    newMemberName = ""
                }
                .disabled(newMemberName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Pass Members")
        } footer: {
            Text("\(appState.raterOneLabel)'s pass is set in Annual Passes. Other members are party guests with a Universal pass.")
        }
    }
}

/// A party guest's Universal tier and Epic add-on, edited in place.
private struct GuestPassRow: View {
    @Bindable var guest: Guest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(guest.name, selection: Binding(
                get: { UniversalPassTier(rawValue: guest.universalPassTier) ?? .none },
                set: { guest.universalPassTier = $0.rawValue }
            )) {
                ForEach(UniversalPassTier.pickerOptions(current: UniversalPassTier(rawValue: guest.universalPassTier) ?? .none),
                        id: \.self) { tier in
                    Text(tier.displayName).tag(tier)
                }
            }
            Toggle("Includes Epic Universe", isOn: $guest.hasEpicUniverse)
                .font(.subheadline)
        }
    }
}

/// Add or edit one reservation: the day, who's going, a note, and live warnings.
struct EpicReservationSheet: View {
    let members: [EpicPassMember]
    let existing: EpicReservation?
    let onSave: (EpicReservation) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date = EpicDay.date(EpicBlockouts.firstPassDay) ?? .now
    @State private var selected: Set<String> = []
    @State private var note = ""

    private var today: String { EpicDay.key(.now) }
    private var epicMembers: [EpicPassMember] { members.filter(\.hasEpic) }
    private var chosen: [EpicPassMember] { epicMembers.filter { selected.contains($0.key) } }
    private var issues: [EpicReservationRules.Issue] {
        EpicReservationRules.issues(day: EpicDay.key(date), members: chosen,
                                    reservations: EpicReservationService.shared.reservations,
                                    today: today, editing: existing?.id)
    }
    private var earliest: Date {
        max(Calendar.current.startOfDay(for: .now), EpicDay.date(EpicBlockouts.firstPassDay) ?? .now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Visit Day", selection: $date, in: earliest..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                Section("Who's Going") {
                    ForEach(epicMembers) { m in
                        Toggle(isOn: Binding(
                            get: { selected.contains(m.key) },
                            set: { if $0 { selected.insert(m.key) } else { selected.remove(m.key) } }
                        )) {
                            VStack(alignment: .leading) {
                                Text(m.name)
                                Text(m.tier.displayName).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !issues.isEmpty {
                    Section {
                        ForEach(issues, id: \.message) { issue in
                            Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline).foregroundStyle(.orange)
                        }
                    }
                }
                Section("Note") {
                    TextField("Optional (e.g. early entry, confirmation #)", text: $note)
                }
            }
            .navigationTitle(existing == nil ? "Add Reservation" : "Reservation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var r = existing ?? EpicReservation(day: "", memberKeys: [], memberNames: [])
                        r.day = EpicDay.key(date)
                        r.memberKeys = chosen.map(\.key)
                        r.memberNames = chosen.map(\.name)
                        r.note = note.trimmingCharacters(in: .whitespaces)
                        onSave(r)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(chosen.isEmpty)
                }
            }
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
    }
}
