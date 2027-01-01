import SwiftUI
import SwiftData

/// Logs a park visit, or edits one. Opens already filled in, so a usual visit is one more tap.
struct VisitLogView: View {
    var prefill = LogPrefill()
    var editing: VisitSaving?
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @State private var draft: VisitDraft?

    var body: some View {
        Group {
            if let initial = draft {
                VisitForm(initial: initial, editing: editing, onDone: onDone)
            } else {
                Color.clear
            }
        }
        .navigationTitle(editing == nil ? "Park Visit" : "Edit Visit")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard draft == nil else { return }
            if let editing {
                draft = VisitDraft(editing: editing)
            } else {
                let resort = prefill.resort.flatMap(ParkGroup.init(rawValue:)) ?? appState.selectedResort
                let park = prefill.park.flatMap { PassPark.named($0, resort: resort)?.name }
                draft = .suggested(resort: resort, park: park, date: prefill.date ?? .now, store: .shared, prefs: .shared, viewModel: viewModel)
            }
        }
    }
}

private struct VisitForm: View {
    @State var draft: VisitDraft
    let editing: VisitSaving?
    let onDone: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query(sort: \Guest.name) private var guests: [Guest]
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared

    /// You set the parking yourself, so a new park or date leaves it alone
    @State private var didSetParking: Bool
    @State private var confirmDuplicate = false
    @State private var errorText: String?

    init(initial: VisitDraft, editing: VisitSaving?, onDone: @escaping () -> Void) {
        _draft = State(initialValue: initial)
        _didSetParking = State(initialValue: editing != nil)
        self.editing = editing
        self.onDone = onDone
    }

    private var people: [PassPerson] {
        // Anyone already on this visit stays in the list even if their pass is gone
        let held = store.people(at: draft.resort)
        let extra = draft.holders.filter { key in !held.contains { $0.key == key } }.map { PassPerson(key: $0, name: store.name(for: $0)) }
        return held + extra
    }

    var body: some View {
        let found = draft.check(in: store.book, excluding: editing.map { RecordKeys.shared.key($0) })
        // An edit keeps the value that's in the form; the park-hop rule only fills in new visits
        let check = editing == nil ? found : .new
        let total = draft.total(check: check)
        Form {
            placeSection
            if people.count > 1 { peopleSection }
            noticesSection(found)
            admissionSection
            parkingSection
            Section {
                FigureRow(title: "Visit value", value: Money.text(total), detail: summary(check), valueColor: total > 0 ? Theme.gain : .primary, isStrong: true)
            }
            detailsSection
            if let errorText { Section { InlineNotice(text: errorText, kind: .error) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
        }
        .canvasBackground()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActionBar(title: buttonTitle(total), enabled: draft.problem == nil) {
                if case .duplicate = check, editing == nil { confirmDuplicate = true } else { save() }
            }
            .accessibilityIdentifier("saveVisit")
        }
        .confirmationDialog("You already logged \(draft.park) that day", isPresented: $confirmDuplicate, titleVisibility: .visible) {
            Button("Log It Again") { save() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Logging it again counts admission twice.")
        }
        .onChange(of: draft.resort) { _, resort in
            draft = .suggested(resort: resort, date: draft.date, store: store, prefs: prefs, viewModel: viewModel)
            didSetParking = false
        }
        .onChange(of: draft.park) { _, _ in reprice() }
        .onChange(of: draft.date) { _, _ in reprice() }
        .task(id: "\(draft.park)|\(EpicDay.key(draft.date))") { await loadLivePrice() }
    }

    // MARK: Sections

    private var placeSection: some View {
        Section {
            if editing == nil {
                Picker("Resort", selection: $draft.resort) {
                    ForEach(ParkGroup.allCases) { Text($0.shortName).tag($0) }
                }
            }
            Picker("Park", selection: $draft.park) {
                if draft.park.isEmpty { Text("Choose").tag("") }
                ForEach(PassPark.parks(at: draft.resort)) { Text($0.name).tag($0.name) }
            }
            .accessibilityIdentifier("parkPicker")
            DatePicker("Date", selection: $draft.date, in: ...Date.now)
        }
    }

    private var peopleSection: some View {
        Section("Whose Passes") {
            ForEach(people) { person in
                let isOn = draft.holders.contains(person.key)
                Button {
                    if isOn { draft.holders.removeAll { $0 == person.key } } else { draft.holders.append(person.key) }
                    draft.parkingHolders.removeAll { !draft.holders.contains($0) }
                    if draft.parkingHolders.isEmpty { draft.parkingHolders = Array(draft.holders.prefix(1)) }
                } label: {
                    HStack {
                        Text(person.name).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isOn ? Theme.accent : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private func noticesSection(_ check: VisitRules.Check) -> some View {
        let notices = editing == nil ? draft.notices(appState: appState, guests: guests, store: store) : []
        if !notices.isEmpty || check != .new {
            Section {
                switch check {
                case .new: EmptyView()
                case .duplicate:
                    InlineNotice(text: "\(draft.park) is already logged that day.", kind: .warning)
                case .joining(let logged, let hopping, _):
                    let names = NameList.format(logged.map(store.name))
                    if editing == nil {
                        InlineNotice(text: "\(draft.park) is already logged that day for \(names). This adds \(NameList.format(VisitRules.adding(draft.holders, check: check).map(store.name))).")
                        if !hopping.isEmpty { hopNotice(hopping) }
                    } else {
                        InlineNotice(text: "\(draft.park) is already logged that day for \(names).", kind: .warning)
                    }
                case .parkHop(let already, _): hopNotice(already)
                }
                ForEach(notices, id: \.self) { InlineNotice(text: $0, kind: .warning) }
            }
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func hopNotice(_ already: [String]) -> some View {
        let names = NameList.format(already.map(store.name))
        if editing == nil {
            InlineNotice(text: "Park hop: \(names) already had admission counted that day, so this park adds none.")
            Toggle("Count a second full ticket", isOn: $draft.countsHopAdmission)
        } else if draft.admission > 0 {
            InlineNotice(text: "\(names) already had admission counted that day. If this was a park hop, set Admission to Don't count.", kind: .warning)
        }
    }

    private var admissionSection: some View {
        Section {
            Picker("Admission", selection: $draft.method) {
                Text("Single-day price").tag(AdmissionMethod.published)
                Text("Multi-day price per day").tag(AdmissionMethod.multiDay)
                Text("My own amount").tag(AdmissionMethod.custom)
                Text("Don't count").tag(AdmissionMethod.excluded)
                if draft.method == .legacy { Text("As logged").tag(AdmissionMethod.legacy) }
            }
            switch draft.method {
            case .published, .unknown:
                if let quote = draft.quote {
                    FigureRow(title: "Per person", value: Money.text(quote.amount), detail: quote.explanation)
                    if quote.source == .live { Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption) }
                } else {
                    InlineNotice(text: "No price on file for this park and date. Choose My own amount to enter one, or log it without.")
                }
            case .custom, .legacy:
                AmountField(title: "Per person", amount: $draft.customAdmission)
            case .multiDay:
                AmountField(title: "Per person, per day", amount: $draft.multiDayAdmission)
            case .excluded:
                EmptyView()
            }
            if canMakeDefault {
                Button("Use This for Every \(draft.resort.shortName) Visit") { makeDefault() }
            }
        } header: {
            Text("Admission")
        } footer: {
            Text("An estimate of the ticket you didn't have to buy, counted once per person per day.")
        }
    }

    private var parkingSection: some View {
        Section {
            Picker("Parking", selection: Binding(get: { draft.parking }, set: { choice in
                didSetParking = true
                draft.parking = choice
                if draft.parkingHolders.isEmpty { draft.parkingHolders = Array(draft.holders.prefix(1)) }
                let tier = store.currentTier(at: draft.resort, holder: draft.parkingHolders.first ?? PassHolders.me)
                draft.parkingPrice = choice.coveredPrice(at: draft.resort, tierRaw: tier)
            })) {
                ForEach(ParkingChoice.options(for: draft.resort)) { Text($0 == .none ? "Not counted" : $0.rawValue).tag($0) }
            }
            if draft.parking != .none {
                AmountField(title: "Worth, per car", amount: $draft.parkingPrice)
                if draft.holders.count > 1 {
                    Toggle("Separate cars", isOn: Binding(
                        get: { draft.parkingHolders.count > 1 },
                        set: { draft.parkingHolders = $0 ? draft.holders : Array(draft.holders.prefix(1)) }))
                }
            }
        } header: {
            Text("Parking Your Pass Covered")
        } footer: {
            if draft.parking == .none, editing == nil, VisitDraft.hasParking(on: draft.date, resort: draft.resort, book: store.book) {
                Text("Parking is already counted for this day.")
            } else if draft.parking != .none {
                Text("Usual price — change it to match the sign.")
            }
        }
    }

    private var detailsSection: some View {
        Section {
            TextField("Note", text: $draft.note, axis: .vertical).lineLimit(1...4)
        }
    }

    // MARK: Values

    private func summary(_ check: VisitRules.Check) -> String {
        draft.plan(check: check).filter { $0.admission > 0 && $0.holders.count > 1 }
            .map { "\($0.holders.count) people × \(Money.text($0.admission))" }.first ?? ""
    }

    private func buttonTitle(_ total: Decimal) -> String {
        if let problem = draft.problem { return problem }
        if editing != nil { return "Save Changes" }
        return total > 0 ? "Log Visit \(Money.signedUnbroken(total))" : "Log Visit"
    }

    private func reprice() {
        let typed = draft.method == .custom || draft.method == .legacy || draft.method == .excluded
        let before = (draft.method, draft.customAdmission, draft.multiDayAdmission)
        draft.applyPrices(prefs: prefs)
        if typed || editing != nil { (draft.method, draft.customAdmission, draft.multiDayAdmission) = before }
        if !didSetParking { draft.suggestParking(store: store) }
    }

    private func loadLivePrice() async {
        guard editing == nil, Calendar.current.isDateInToday(draft.date), let park = PassPark.named(draft.park, resort: draft.resort),
              let live = await AdmissionPricing.live(park: park, date: draft.date), !Task.isCancelled, draft.park == park.name else { return }
        withAnimation { draft.quote = live }
    }

    private var canMakeDefault: Bool {
        let preference = prefs.admissionPreference(for: draft.resort)
        switch draft.method {
        case .published, .excluded: return preference.method != draft.method && editing == nil
        case .custom:   return editing == nil && draft.customAdmission > 0
            && (preference.method != .custom || Money.from(preference.customValue) != draft.customAdmission)
        case .multiDay: return editing == nil && draft.multiDayAdmission > 0
            && (preference.method != .multiDay || preference.value(published: nil).amount != draft.multiDayAdmission)
        case .legacy, .unknown: return false
        }
    }

    private func makeDefault() {
        var preference = prefs.admissionPreference(for: draft.resort)
        preference.method = draft.method
        if draft.method == .custom { preference.customValue = Money.double(draft.customAdmission) }
        if draft.method == .multiDay {
            preference.multiDayTotal = Money.double(draft.multiDayAdmission * Decimal(max(preference.multiDayDays, 1)))
        }
        prefs.setAdmissionPreference(preference, for: draft.resort)
    }

    private func save() {
        errorText = nil
        do {
            if let editing {
                let before = VisitSnapshot(editing)
                let context = context
                let entry = draft.entry(check: .new)
                try ActivityLogger.updateVisit(editing, with: entry, in: context)
                LogCenter.shared.didSave("Visit updated", detail: draft.park) {
                    before.restore(editing)
                    try RecordSaving.save(context)
                }
            } else {
                try draft.save(store: store, prefs: prefs, in: context)
            }
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
