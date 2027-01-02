import SwiftUI
import SwiftData

extension ActivityItem.Kind {
    var symbol: String {
        switch self {
        case .visit:       return LogAction.visit.symbol
        case .dining:      return LogAction.dining.symbol
        case .merchandise: return LogAction.merchandise.symbol
        case .parking:     return LogAction.parking.symbol
        case .ride:        return LogAction.ride.symbol
        case .hotel:       return LogAction.hotel.symbol
        case .reservation: return "calendar"
        case .experience:  return LogAction.experience.symbol
        case .other:       return LogAction.expense.symbol
        }
    }
    var tint: Color {
        switch self {
        case .visit:       return LogAction.visit.tint
        case .dining:      return LogAction.dining.tint
        case .merchandise: return LogAction.merchandise.tint
        case .parking:     return LogAction.parking.tint
        case .ride:        return LogAction.ride.tint
        case .hotel:       return LogAction.hotel.tint
        case .reservation: return Theme.upcoming
        case .experience:  return LogAction.experience.tint
        case .other:       return LogAction.expense.tint
        }
    }
}

/// Everything you've done, newest first: visits, purchases, rides, stays and reservations in one
/// place, with what each day cost and saved.
struct ActivityView: View {
    @State private var filter: ActivityFilter
    @State private var grouping: ActivityGrouping = .day
    @State private var items: [ActivityItem] = []
    @State private var groups: [ActivityGroup] = []
    @State private var showsFilters = false
    @State private var isLoaded = false
    @Environment(\.modelContext) private var context

    @Environment(AppState.self) private var appState

    /// Only the resort you're in, whatever the link asked for: the switcher above picks the resort
    init(filter: ActivityFilter = ActivityFilter()) {
        var filter = filter
        filter.resorts = []
        _filter = State(initialValue: filter)
    }

    private struct Inputs: Equatable {
        let items: [ActivityItem]
        let filter: ActivityFilter
        let grouping: ActivityGrouping
    }

    var body: some View {
        let items = items.filter { $0.resort == appState.selectedResort.rawValue }
        List {
            Section {
                Picker("Group By", selection: $grouping) {
                    ForEach(ActivityGrouping.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                kindChips
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowSeparator(.hidden)

            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { ActivityRow(item: $0, showsDate: grouping != .day) }
                } header: {
                    ActivityGroupHeader(group: group, grouping: grouping)
                }
            }
        }
        .overlay {
            if isLoaded, groups.isEmpty {
                if filter.isActive || !filter.search.isEmpty {
                    ContentUnavailableView {
                        Label("No Matches", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Nothing logged fits these filters.")
                    } actions: {
                        Button("Clear Filters") { filter = ActivityFilter() }
                    }
                } else {
                    ContentUnavailableView {
                        Label("Nothing Logged Yet", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Visits, purchases and rides show here as you log them.")
                    } actions: {
                        Button { LogCenter.shared.open() } label: { Text("Log Something").foregroundStyle(Theme.onAccent) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .canvasBackground()
        .background(ActivitySource(items: $items))
        .searchable(text: $filter.search, prompt: "Places and notes")
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ActivityExportMenu()
                Button { showsFilters = true } label: {
                    Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(filter.isActive ? "Filters, \(filter.activeCount) on" : "Filters")
                .accessibilityIdentifier("activityFilters")
            }
        }
        .sheet(isPresented: $showsFilters) {
            ActivityFilterSheet(filter: $filter, parks: Set(items.map(\.park)).filter { !$0.isEmpty }.sorted())
        }
        .onChange(of: Inputs(items: items, filter: filter, grouping: grouping), initial: true) { _, new in
            groups = ActivityFeed.groups(new.items.filter(new.filter.matches), by: new.grouping)
        }
        .task { isLoaded = true }
    }

    private var kindChips: some View {
        ChipRow {
            ChoiceChip(title: "All", isSelected: filter.kinds.isEmpty) { filter.kinds = [] }
            ForEach(ActivityItem.Kind.allCases) { kind in
                ChoiceChip(title: kind.rawValue, symbol: kind.symbol, isSelected: filter.kinds.contains(kind)) {
                    if filter.kinds.contains(kind) { filter.kinds.remove(kind) } else { filter.kinds.insert(kind) }
                }
            }
        }
    }
}

private struct ActivityGroupHeader: View {
    let group: ActivityGroup
    let grouping: ActivityGrouping

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // `Color`, not the plain styles: a list header dims those again
            Text(title).font(.headline).foregroundStyle(Color.primary)
            if !totals.isEmpty { Text(totals).font(.caption).foregroundStyle(Color.secondary).monospacedDigit() }
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var title: String {
        switch grouping {
        case .day:
            if Calendar.current.isDateInToday(group.end) { return "Today" }
            if Calendar.current.isDateInYesterday(group.end) { return "Yesterday" }
            return group.end.formatted(.dateTime.weekday(.wide).month().day().year())
        case .trip:
            return Calendar.current.isDate(group.start, inSameDayAs: group.end)
                ? group.end.formatted(.dateTime.month().day().year())
                : (group.start..<group.end).formatted(.interval.month().day().year())
        case .park:
            return group.title.isEmpty ? "No Park" : group.title
        }
    }

    private var totals: String {
        var parts: [String] = []
        if group.saved != 0 { parts.append("Value \(Money.text(group.saved))") }
        if group.spent != 0 { parts.append("Spent \(Money.text(group.spent))") }
        return parts.joined(separator: " · ")
    }
}

/// One entry. Tap for details; swipe to delete or repeat it.
struct ActivityRow: View {
    let item: ActivityItem
    var showsDate = false

    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared

    var body: some View {
        NavigationLink(value: AppRoute.entry(item.id)) { ActivityLabel(item: item, showsDate: showsDate) }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) { EntryActions.delete(item.id, in: context) }
            }
            .swipeActions(edge: .leading) {
                if item.kind != .ride, item.kind != .hotel || item.spent != 0, item.kind != .reservation {
                    Button("Repeat", systemImage: "plus.square.on.square") { EntryActions.duplicate(item.id, in: context) }.tint(Theme.accent)
                }
            }
    }
}

struct ActivityLabel: View {
    let item: ActivityItem
    var showsDate = false
    private let store = SavingsStore.shared

    var body: some View {
        LedgerRow(symbol: item.kind.symbol, tint: item.kind.tint, title: item.title, detail: detail,
                  amount: item.spent != 0 ? Money.text(item.spent) : nil,
                  amountDetail: item.saved != 0 ? "\(item.saved > 0 ? "Saved " : "")\(Money.text(item.saved))\(item.isConfirmed ? "" : " est.")" : nil,
                  amountDetailColor: item.saved < 0 ? .secondary : Theme.gain)
    }

    private var detail: String {
        var parts = [item.subtitle]
        if item.park != item.title { parts.append(item.park) }
        if store.people.count > 1, !item.holders.isEmpty { parts.append(NameList.format(item.holders.map(store.name))) }
        parts.append(showsDate ? item.date.formatted(.dateTime.month(.abbreviated).day().year()) : item.date.formatted(date: .omitted, time: .shortened))
        if item.hasReceipt { parts.append("Receipt") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Filters

private struct ActivityFilterSheet: View {
    @Binding var filter: ActivityFilter
    let parks: [String]
    private let store = SavingsStore.shared
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Dates") {
                    dateButton("Any Time", from: nil, to: nil)
                    if let trip = store.currentTrip(resort: appState.selectedResort) { dateButton("This Trip", from: trip.start, to: trip.end) }
                    ForEach(store.book.only(appState.selectedResort).passes.sorted { ($0.end ?? .distantFuture) > ($1.end ?? .distantFuture) }) { pass in
                        // The first pass year has no start: everything before its end
                        if pass.start != nil || pass.end != nil { dateButton(passTitle(pass), from: pass.start, to: pass.end) }
                    }
                    DatePicker("From", selection: Binding(get: { filter.from ?? .now }, set: { filter.from = Calendar.current.startOfDay(for: $0) }),
                               displayedComponents: .date)
                    DatePicker("Through", selection: Binding(
                        get: { filter.to.map { $0.addingTimeInterval(-1) } ?? .now },
                        set: { filter.to = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: $0)) }),
                               displayedComponents: .date)
                }
                if store.people.count > 1 {
                    Section("Passholder") { ForEach(store.people) { toggle($0.key, \.holders, title: $0.name) } }
                }
                if !parks.isEmpty {
                    Section("Park") { ForEach(parks, id: \.self) { toggle($0, \.parks, title: $0) } }
                }
            }
            .canvasBackground()
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { filter = ActivityFilter(search: filter.search) }.disabled(!filter.isActive)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func passTitle(_ pass: LedgerPass) -> String {
        let resort = ParkGroup(rawValue: pass.resort)?.shortName ?? pass.resort
        let who = store.people.count > 1 ? "\(store.name(for: pass.holder)), " : ""
        return pass.isCurrent ? "\(who)\(resort) This Pass Year" : "\(who)\(resort) Year Ended \((pass.end ?? .now).formatted(.dateTime.month(.abbreviated).year()))"
    }

    private func dateButton(_ title: String, from: Date?, to: Date?) -> some View {
        Button {
            filter.from = from
            filter.to = to
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if filter.from == from, filter.to == to { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
        }
        .accessibilityAddTraits(filter.from == from && filter.to == to ? .isSelected : [])
    }

    private func toggle(_ value: String, _ path: WritableKeyPath<ActivityFilter, Set<String>>, title: String) -> some View {
        Toggle(title, isOn: Binding(get: { filter[keyPath: path].contains(value) }, set: { on in
            if on { filter[keyPath: path].insert(value) } else { filter[keyPath: path].remove(value) }
        }))
    }
}

private struct ActivityExportMenu: View {
    @Environment(\.modelContext) private var context

    var body: some View {
        Menu {
            ShareLink(item: RecordExport(kind: .visits, container: context.container), preview: SharePreview("Visits")) {
                Label("Export Visits", systemImage: "ticket")
            }
            ShareLink(item: RecordExport(kind: .purchases, container: context.container), preview: SharePreview("Purchases")) {
                Label("Export Purchases", systemImage: "creditcard")
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .accessibilityLabel("Export")
    }
}
