import SwiftUI

/// Trip countdown, pre-trip checklist and the yen ↔ dollar rate. Reached from Stats and
/// from the countdown card in My Day. Syncs to both phones through iCloud.
struct TripPlannerView: View {
    @State private var trips = TripService.shared
    @State private var currency = CurrencyConverter.shared

    @State private var newItem = ""
    @State private var manualRate = ""
    @State private var showDeleteConfirm = false
    @FocusState private var addFocused: Bool

    var body: some View {
        List {
            if let trip = trips.trip {
                tripSections(trip)
            } else {
                ContentUnavailableView {
                    Label("No Trip Planned", systemImage: "airplane")
                } description: {
                    Text("Add your trip for a countdown, a pre-trip checklist you both can tick off, and prices by day.")
                } actions: {
                    Button("Plan Orlando Trip") { startOrlandoTrip() }
                        .buttonStyle(.borderedProminent)
                    if ParkGroup.visible().contains(.tokyoDisney) {
                        Button("Plan Japan Trip") { startJapanTrip() }
                    }
                }
            }

            if ParkGroup.visible().contains(.tokyoDisney) || trips.trip?.isJapan == true {
                currencySection
            }
        }
        .navigationTitle("Trip Planner")
        .task { await currency.refresh() }
        .confirmationDialog("Delete this trip?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete Trip", role: .destructive) { trips.save(nil) }
        } message: {
            Text("Removes the dates and checklist from both phones.")
        }
    }

    // MARK: Trip

    @ViewBuilder
    private func tripSections(_ trip: Trip) -> some View {
        Section {
            if let text = trips.countdownText {
                Label(text, systemImage: "calendar.badge.clock")
                    .font(.headline)
            } else {
                Label("Trip complete", systemImage: "checkmark.seal")
            }
            TextField("Trip name", text: binding(\.name, trip))
            DatePicker("Starts", selection: binding(\.startDate, trip), displayedComponents: .date)
            DatePicker("Ends", selection: binding(\.endDate, trip), in: trip.startDate..., displayedComponents: .date)
            DisclosureGroup("Resorts: \(NameList.format(trip.resorts.map(\.shortName)))") {
                ForEach(ParkGroup.allCases.filter { ParkGroup.visible().contains($0) || trip.resorts.contains($0) }) { resort in
                    Toggle(isOn: Binding(
                        get: { trip.resorts.contains(resort) },
                        set: { on in trips.update { $0.setResort(resort, included: on) } }
                    )) {
                        Label(resort.shortName, systemImage: resort.systemImage)
                    }
                    // A trip always has at least one resort
                    .disabled(trip.resorts == [resort])
                }
            }
            NavigationLink {
                VacationCalendarView(trip: trip)
            } label: {
                Label("Vacation Calendar", systemImage: "calendar")
            }
            if trip.resorts.contains(where: { !ParkyParks.parks(for: $0).isEmpty }) {
                NavigationLink {
                    PassPriceCalendarView(trip: trip)
                } label: {
                    Label("Lightning Lane & Express Prices", systemImage: "bolt.fill")
                }
            }
        } header: {
            Text("Trip")
        }

        Section {
            let done = trip.checklist.filter(\.isDone).count
            if !trip.checklist.isEmpty {
                ProgressView(value: Double(done), total: Double(trip.checklist.count)) {
                    Text("\(done) of \(trip.checklist.count) done").font(.caption)
                }
            }
            ForEach(trip.checklist) { item in
                Button {
                    trips.update { t in
                        if let i = t.checklist.firstIndex(where: { $0.id == item.id }) { t.checklist[i].isDone.toggle() }
                    }
                } label: {
                    HStack {
                        Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.isDone ? Color.green : Color.secondary)
                        Text(item.title)
                            .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                            .strikethrough(item.isDone)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.isDone ? .isSelected : [])
            }
            .onDelete { offsets in trips.update { $0.checklist.remove(atOffsets: offsets) } }
            .onMove { from, to in trips.update { $0.checklist.move(fromOffsets: from, toOffset: to) } }

            HStack {
                TextField("Add item", text: $newItem)
                    .focused($addFocused)
                    .submitLabel(.done)
                    .onSubmit(addItem)
                Button("Add", action: addItem)
                    .disabled(newItem.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Before We Go")
        } footer: {
            Text("Shared with your other devices on the same iCloud account. Swipe to delete.")
        }

        Section {
            Button("Delete Trip", role: .destructive) { showDeleteConfirm = true }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<Trip, T>, _ fallback: Trip) -> Binding<T> {
        Binding(
            get: { (trips.trip ?? fallback)[keyPath: keyPath] },
            set: { value in trips.update { $0[keyPath: keyPath] = value } }
        )
    }

    private func addItem() {
        let title = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        trips.update { $0.checklist.append(.init(title: title)) }
        newItem = ""
        addFocused = true
    }

    private func startOrlandoTrip() {
        // Placeholder dates a week out — adjust them above
        let start = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let end = Calendar.current.date(byAdding: .day, value: 4, to: start) ?? start
        trips.save(Trip(name: "Orlando", startDate: start, endDate: end,
                        resortsRaw: ParkGroup.passResorts.map(\.rawValue), checklist: []))
    }

    private func startJapanTrip() {
        // Placeholder dates in November — adjust them above
        let cal = Calendar.current
        let year = cal.component(.year, from: .now) + (cal.component(.month, from: .now) > 11 ? 1 : 0)
        let start = cal.date(from: DateComponents(year: year, month: 11, day: 1)) ?? .now
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? start
        trips.save(.japan(start: start, end: end))
    }

    // MARK: Currency

    private var currencySection: some View {
        Section {
            LabeledContent("$1 =", value: "¥\(Int(currency.yenPerDollar.rounded()))")
            LabeledContent("¥1,000 ≈", value: currency.dollarsText(yen: 1000).replacingOccurrences(of: "≈ ", with: ""))
            HStack {
                TextField("Set rate (¥ per $1)", text: $manualRate)
                    .keyboardType(.decimalPad)
                Button("Set") {
                    if let rate = Double(manualRate.replacingOccurrences(of: ",", with: ".")) {
                        currency.setManual(rate)
                        manualRate = ""
                    }
                }
                .disabled(Double(manualRate.replacingOccurrences(of: ",", with: ".")) == nil)
            }
            if currency.isManual {
                Button("Use Live Rate") { Task { await currency.useLiveRate() } }
            }
        } header: {
            Text("Yen ↔ Dollar")
        } footer: {
            if currency.isManual {
                Text("Using your rate. Spending at the Japan resorts shows ≈ dollars with it.")
            } else if let updated = currency.updatedAt {
                Text("Live rate, updated \(updated.formatted(.relative(presentation: .named))). Spending at the Japan resorts shows ≈ dollars beside yen.")
            } else {
                Text("Using ¥\(Int(CurrencyConverter.defaultYenPerDollar)) per $1 until a live rate loads.")
            }
        }
    }
}

/// Each trip day's return-pass prices per park (Lightning Lane Multi Pass / Premier Pass at Disney,
/// Express Pass at Universal), from Parky. Prices change, so it's a planning guide, not a quote.
struct PassPriceCalendarView: View {
    let trip: Trip

    /// day key → resort → park label → prices
    @State private var prices: [String: [ParkGroup: [(label: String, prices: [PassPrice])]]] = [:]
    @State private var loading = true

    /// Trip days from today on, at most 21
    private var days: [Date] {
        let cal = Calendar.current
        let start = max(cal.startOfDay(for: trip.startDate), cal.startOfDay(for: .now))
        let end = cal.startOfDay(for: trip.endDate)
        guard start <= end else { return [] }
        return (0..<21).compactMap { cal.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= end }
    }

    private var resorts: [ParkGroup] { trip.resorts.filter { !ParkyParks.parks(for: $0).isEmpty } }

    var body: some View {
        List {
            if days.isEmpty {
                Text("This trip is over.").foregroundStyle(.secondary)
            }
            ForEach(days, id: \.self) { day in
                Section(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) {
                    ForEach(resorts, id: \.self) { resort in
                        let rows = prices[EpicDay.key(day)]?[resort] ?? []
                        if rows.isEmpty {
                            Text(loading ? "Loading \(resort.rawValue)…" : "\(resort.rawValue): no prices yet")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(rows, id: \.label) { row in
                            LabeledContent(row.label) {
                                Text(row.prices.map(\.shortText).joined(separator: " · "))
                                    .font(.caption)
                            }
                        }
                    }
                }
            }
            Section {
                Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption)
            } footer: {
                Text("Prices as Parky last saw them on Disney's and Universal's sites. They change with demand, so check before you buy.")
            }
        }
        .navigationTitle("Return Pass Prices")
        .task { await load() }
    }

    private func load() async {
        for day in days {
            let key = EpicDay.key(day)
            for resort in resorts {
                var rows: [(label: String, prices: [PassPrice])] = []
                for park in ParkyParks.parks(for: resort) {
                    let p = await ParkyClient.shared.passPrices(park: park.key, date: key)
                    if !p.isEmpty { rows.append((park.label, p)) }
                }
                prices[key, default: [:]][resort] = rows
            }
        }
        loading = false
    }
}
