import SwiftUI
import SwiftData

// MARK: - Defaults (pure, unit tested)

enum AddPlanDefaults {
    /// The next `step`-minute mark after `date`: 2:07 → 2:10 (step 5) / 2:30 (step 30).
    static func nextSlot(after date: Date, step: Int, calendar: Calendar = .current) -> Date {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let next = (minutes / step + 1) * step
        return calendar.startOfDay(for: date).addingTimeInterval(Double(next) * 60)
    }

    /// Today's showtimes still ahead, soonest first.
    static func upcomingShowtimes(_ times: [Date], now: Date = .now, calendar: Calendar = .current) -> [Date] {
        times.filter { $0 > now && calendar.isDate($0, inSameDayAs: now) }.sorted()
    }
}

// MARK: - Add to My Day

/// One screen: pick the type, tap rides (several at once) or a show straight from the resort's
/// list, choose when (anytime, now, the ride's best time today, a showtime, or a set time), add.
/// Opened from a ride or show it starts compact with that item already chosen.
struct AddPlanItemView: View {
    let resort: String
    private let prefillRide: DisplayRide?
    private let prefillShow: DisplayShow?
    private let fallbackPark: String
    /// The day the items are for (start of day); a future day hides Now / Best and Lightning Lane
    private let planDate: Date
    private var isFutureDay: Bool { !Calendar.current.isDateInToday(planDate) }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var context
    @Environment(WaitTimesViewModel.self) private var waitTimesVM
    @Environment(AppState.self) private var appState
    @Query private var planItems: [PlanItem]

    enum Kind: String, CaseIterable, Identifiable {
        case ride, show, dining, ll, note
        var id: String { rawValue }

        var icon: String {
            switch self {
            case .ride: return "star.fill"
            case .show: return "theatermasks.fill"
            case .dining: return "fork.knife"
            case .ll: return "bolt.fill"
            case .note: return "note.text"
            }
        }
    }

    enum When: Equatable { case anytime, now, best, custom, showtime }

    @State private var kind: Kind
    @State private var selectedRideIds: [String]
    @State private var selectedShowId: String?
    @State private var search = ""
    @State private var compact: Bool
    @State private var when: When
    @State private var customTime: Date
    @State private var showtime: Date?
    /// This ride's best hour left today (`WaitForecast.call`), when one ride is picked
    @State private var bestHour: Int?
    @State private var bestWait: Int?
    @State private var llStart: Date
    @State private var llEnd: Date
    @State private var diningTitle = ""
    @State private var diningPark = ""
    @State private var diningTime: Date
    @State private var noteText = ""
    @State private var notes = ""
    @State private var showLocationPicker = false
    @State private var saveFailure: SaveFailure?
    @FocusState private var isSearching: Bool

    init(resort: String, prefillRide: DisplayRide? = nil, prefillPark: String = "", prefillShow: DisplayShow? = nil,
         day: Date? = nil) {
        self.resort = resort
        self.prefillRide = prefillRide
        self.prefillShow = prefillShow
        self.fallbackPark = prefillPark
        let planDate = Calendar.current.startOfDay(for: day ?? .now)
        self.planDate = planDate
        _kind = State(initialValue: prefillShow != nil ? .show : .ride)
        _selectedRideIds = State(initialValue: prefillRide.map { [$0.id] } ?? [])
        _selectedShowId = State(initialValue: prefillShow?.id)
        _compact = State(initialValue: prefillRide != nil || prefillShow != nil)
        let nextShow = prefillShow?.nextShowtime
        _showtime = State(initialValue: nextShow)
        _when = State(initialValue: nextShow != nil ? .showtime : .anytime)
        let halfHour = Calendar.current.isDateInToday(planDate)
            ? AddPlanDefaults.nextSlot(after: .now, step: 30)
            : (Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: planDate) ?? planDate)
        _customTime = State(initialValue: halfHour)
        _diningTime = State(initialValue: halfHour)
        let fiveMinutes = AddPlanDefaults.nextSlot(after: .now, step: 5)
        _llStart = State(initialValue: fiveMinutes)
        _llEnd = State(initialValue: fiveMinutes.addingTimeInterval(3600))
    }

    // MARK: Data

    private var group: ParkGroup { ParkGroup(rawValue: resort) ?? .disney }

    /// The resort's parks, the one in focus on the map first
    private var parks: [ParkEntity] {
        let all = waitTimesVM.parksByGroup[group] ?? []
        guard let focus = waitTimesVM.filterPark, all.contains(where: { $0.id == focus.id }) else { return all }
        return [focus] + all.filter { $0.id != focus.id }
    }

    private func parkName(_ parkId: String) -> String {
        (waitTimesVM.parksByGroup[group] ?? []).first { $0.id == parkId }?.name ?? fallbackPark
    }

    private func rides(in park: ParkEntity) -> [DisplayRide] {
        waitTimesVM.allRides
            .filter { $0.parkId == park.id }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted { a, b in
                if a.isOperating != b.isOperating { return a.isOperating }
                return a.name < b.name
            }
    }

    private func shows(in park: ParkEntity) -> [DisplayShow] {
        waitTimesVM.allShowsForPlanning
            .filter { $0.parkId == park.id }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted { ($0.nextShowtime ?? .distantFuture) < ($1.nextShowtime ?? .distantFuture) }
    }

    private func ride(_ id: String) -> DisplayRide? {
        waitTimesVM.allRides.first { $0.id == id } ?? (prefillRide?.id == id ? prefillRide : nil)
    }

    private var selectedRides: [DisplayRide] { selectedRideIds.compactMap { ride($0) } }

    private var selectedShow: DisplayShow? {
        guard let selectedShowId else { return nil }
        return waitTimesVM.allShowsForPlanning.first { $0.id == selectedShowId }
            ?? (prefillShow?.id == selectedShowId ? prefillShow : nil)
    }

    /// Rides already in today's My Day at this resort
    private var plannedIds: Set<String> {
        RideCatalog.withAllIds(Set(planItems.filter { $0.resort == resort && Calendar.current.isDateInToday($0.date) }.compactMap(\.rideId)))
    }

    private var passName: String { group.returnPassNames.section }

    /// Plain Universal Express Pass has no return time to log — only Express Now does.
    /// Disney's return passes are always reservation-based.
    private var showsReturnTimeKind: Bool {
        ReturnTimeAvailability.showsReturnTime(resort: group, expressType: appState.universalExpressType)
    }

    // MARK: Body

    var body: some View {
        // The biggest text leaves no room to pin the choices, so they scroll with the rest
        let pinsDetails = !typeSize.isAccessibilitySize
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !compact { kindPicker }
                switch kind {
                case .ride: picked { rideHeader($0) } otherwise: { ridePicker(multiple: true) }
                case .ll:   picked { rideHeader($0) } otherwise: { ridePicker(multiple: false) }
                case .show: showSection
                case .dining: diningSection
                case .note: noteSection
                }
                if !pinsDetails { details }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: isFutureDay ? "Add to \(FutureDay.title(planDate))" : "Add to My Day", subtitle: DayWords.longDay(planDate)) { dismiss() }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 8)
                .background(Theme.canvas)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomPanel(showsDetails: pinsDetails && !isSearching) }
        .background(Theme.canvas.ignoresSafeArea())
        .task(id: selectedRideIds) { await computeBest() }
        .saveFailureAlert($saveFailure)
        .sheet(isPresented: $showLocationPicker) {
            let alwaysTrue = Binding<Bool>(get: { true }, set: { _ in })
            LocationPickerView(resort: resort, category: "Food", selectedPark: $diningPark,
                               selectedLocation: $diningTitle, isAPEligible: alwaysTrue)
                .presentationDetents([.large])
        }
        .presentationDetents(compact ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.canvas)
        .sensoryFeedback(.selection, trigger: selectedRideIds)
    }

    /// Opened from a ride, that ride; otherwise the list to pick from
    @ViewBuilder
    private func picked<Header: View, Picker: View>(@ViewBuilder _ header: (DisplayRide) -> Header, @ViewBuilder otherwise: () -> Picker) -> some View {
        if compact, let first = selectedRides.first { header(first) } else { otherwise() }
    }

    /// When, the notes and the button, always in reach under the list
    private func bottomPanel(showsDetails: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsDetails { details }
            Button(addTitle, action: save).buttonStyle(.wideGold).disabled(!canAdd)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(Theme.canvas.shadow(.drop(color: .black.opacity(0.16), radius: 16, y: -4)))
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder private var details: some View {
        switch kind {
        case .ride:
            if !selectedRideIds.isEmpty {
                whenChoices
                notesField
            }
        case .show:
            if let show = selectedShow {
                showtimeChoices(show)
                notesField
            }
        case .dining:
            heading("When?")
            timeLine("Reservation", $diningTime)
            notesField
        case .ll:
            if !selectedRideIds.isEmpty { returnWindow }
        case .note:
            EmptyView()
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
    }

    private func timeLine(_ title: String, _ time: Binding<Date>) -> some View {
        HStack {
            Text(title).type(16)
            Spacer(minLength: 8)
            DatePick(label: title, date: time, parts: .hourAndMinute)
        }
    }

    // MARK: Type

    private var kindPicker: some View {
        HStack(spacing: 8) {
            ForEach(Kind.allCases.filter { !($0 == .ll && (isFutureDay || !showsReturnTimeKind)) }) { k in
                let isOn = kind == k
                Button {
                    withAnimation(.spring(response: 0.25)) { switchKind(to: k) }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: k.icon).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                            .foregroundStyle(isOn ? WaitsPalette.onGold : Theme.accentText)
                        Text(label(for: k)).type(13, .semibold).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(isOn ? WaitsPalette.onGold : Color.primary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background(isOn ? Theme.gold : Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func label(for k: Kind) -> String {
        switch k {
        case .ride: return "Ride"
        case .show: return "Show"
        case .dining: return "Dining"
        case .ll: return "Return"
        case .note: return "Note"
        }
    }

    private func switchKind(to k: Kind) {
        if k == .ll { selectedRideIds = Array(selectedRideIds.prefix(1)) }
        if k != .ride && k != .ll { selectedRideIds = [] }
        if k != .show { selectedShowId = nil }
        if k == .ride && (when == .showtime) { when = .anytime }
        search = ""
        kind = k
    }

    // MARK: Rides

    private func rideHeader(_ ride: DisplayRide) -> some View {
        HStack(spacing: 12) {
            DayRideSquare(ride: ride, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(ride.name).type(17, .semibold).fixedSize(horizontal: false, vertical: true)
                Text(ParkLine.name(parkName(ride.parkId))).type(14).foregroundStyle(.secondary)
                if plannedIds.contains(ride.id) { Text("Already in today's plan").type(13).foregroundStyle(.orange) }
                if waitTimesVM.parkyParkIds.contains(ride.parkId) { DayCredit().padding(.top, 2) }
            }
            Spacer(minLength: 0)
            Button("Change") { withAnimation { compact = false } }.type(16, .semibold).buttonStyle(TextButtonStyle())
        }
        .cardStyle()
    }

    @ViewBuilder
    private func ridePicker(multiple: Bool) -> some View {
        let planned = plannedIds
        searchField(prompt: "Search rides")
        ForEach(parks, id: \.id) { park in
            let list = rides(in: park)
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        CardTitle(ParkLine.name(park.name))
                        if waitTimesVM.parkyParkIds.contains(park.id) { DayCredit() }
                    }
                    .padding(.bottom, 4)
                    ForEach(list) { ride in
                        if ride.id != list.first?.id { RowDivider(inset: 54) }
                        rideRow(ride, multiple: multiple, isPlanned: planned.contains(ride.id))
                    }
                }
                .cardStyle()
            }
        }
    }

    private func rideRow(_ ride: DisplayRide, multiple: Bool, isPlanned: Bool) -> some View {
        let selected = selectedRideIds.contains(ride.id)
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { toggle(ride.id, multiple: multiple) }
        } label: {
            HStack(spacing: 12) {
                DayRideSquare(ride: ride)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(ride.name).type(15.5, .semibold).lineLimit(2).multilineTextAlignment(.leading)
                        if appState.wishList.contains(ride.id) {
                            Image(systemName: "star.fill").type(13).foregroundStyle(Theme.accent).accessibilityLabel("Must-Do")
                        }
                        if ride.isOperating, RideMetadata.hasSingleRider(name: ride.officialName, resort: group) {
                            Image(systemName: "person.fill").type(13).foregroundStyle(Theme.accentText).accessibilityLabel("Single rider line")
                        }
                    }
                    if isPlanned { Text("Already in today's plan").type(13).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                DayPickTick(isOn: selected)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(ride.isOperating || ride.status == "DOWN" ? 1 : 0.55)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggle(_ id: String, multiple: Bool) {
        if !multiple {
            selectedRideIds = [id]
        } else if let i = selectedRideIds.firstIndex(of: id) {
            selectedRideIds.remove(at: i)
        } else {
            selectedRideIds.append(id)
        }
    }

    /// When: Anytime, Now, Pick a Time, or the ride's best hour
    @ViewBuilder private var whenChoices: some View {
        heading("When?")
        WrappingRow {
            ChoiceChip(title: "Anytime", isSelected: when == .anytime) { when = .anytime }
            if !isFutureDay { ChoiceChip(title: "Now", isSelected: when == .now) { when = .now } }
            ChoiceChip(title: "Pick a Time", isSelected: when == .custom) { when = .custom }
            if !isFutureDay, let bestHour, let bestWait, selectedRideIds.count == 1 {
                ChoiceChip(title: "Best around \(RainForecast.hourText(bestHour)), \(bestWait) min wait", isSelected: when == .best) { when = .best }
            }
        }
        if when == .custom { timeLine("Time", $customTime) }
    }

    @MainActor
    private func computeBest() async {
        let best = await bestLaterHour()
        guard !Task.isCancelled else { return }   // the selection changed; its own run decides
        bestHour = best?.hour
        bestWait = best?.wait
        if best == nil && when == .best { when = .anytime }
    }

    /// The hour later today that's worth waiting for, when exactly one open ride is picked
    @MainActor
    private func bestLaterHour() async -> (hour: Int, wait: Int)? {
        guard selectedRideIds.count == 1, let ride = selectedRides.first, ride.isOperating else { return nil }
        let parkList = waitTimesVM.parksByGroup[group] ?? []
        let profile = await PlanInputs.planRides([ride], parks: parkList, fallbackParkName: fallbackPark,
                                                 resort: group).first?.waitByHour ?? [:]
        let closing = parkList.first { $0.id == ride.parkId }
            .map { waitTimesVM.todaySchedule(for: $0) }?
            .filter { !$0.isTicketedEvent }
            .compactMap(\.closingDate)
            .max()
        let nowHour = Calendar.current.component(.hour, from: .now)
        let call = WaitForecast.call(profile: profile, nowHour: nowHour, currentWait: ride.waitMinutes,
                                     lastHour: WaitForecast.lastHour(closing: closing) ?? 21)
        if case .waitUntil(let hour, let wait, _) = call { return (hour, wait) }
        return nil
    }

    // MARK: Shows

    @ViewBuilder
    private var showSection: some View {
        if compact, let show = selectedShow {
            HStack(spacing: 12) {
                SoftIcon(symbol: "theatermasks.fill", size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(show.name).type(17, .semibold).fixedSize(horizontal: false, vertical: true)
                    Text(ParkLine.name(parkName(show.parkId))).type(14).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Change") { withAnimation { compact = false } }.type(16, .semibold).buttonStyle(TextButtonStyle())
            }
            .cardStyle()
        } else {
            searchField(prompt: "Search shows")
            ForEach(parks, id: \.id) { park in
                let list = shows(in: park)
                if !list.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        CardTitle(ParkLine.name(park.name)).padding(.bottom, 4)
                        ForEach(list) { show in
                            if show.id != list.first?.id { RowDivider() }
                            showRow(show)
                        }
                    }
                    .cardStyle()
                }
            }
        }
    }

    private func showRow(_ show: DisplayShow) -> some View {
        let selected = selectedShowId == show.id
        let first = showtimes(for: show).first
        return Button {
            selectedShowId = show.id
            showtime = first
            when = first != nil ? .showtime : .custom
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(show.name).type(16, .semibold).multilineTextAlignment(.leading)
                    Text(first.map { "\(isFutureDay ? "First" : "Next") at \(DayWords.time($0))" }
                         ?? (isFutureDay ? "No showtimes listed" : "No more showtimes today"))
                        .type(13.5).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                DayPickTick(isOn: selected)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func showtimeChoices(_ show: DisplayShow) -> some View {
        heading("When?")
        // A show can have a dozen times, so they go sideways
        ChipRow {
            ForEach(showtimes(for: show), id: \.self) { time in
                ChoiceChip(title: DayWords.time(time), isSelected: when == .showtime && showtime == time) {
                    showtime = time
                    when = .showtime
                }
            }
            ChoiceChip(title: "Pick a Time", isSelected: when == .custom) { when = .custom }
        }
        if when == .custom { timeLine("Time", $customTime) }
    }

    // MARK: Return time

    @ViewBuilder private var returnWindow: some View {
        heading("\(passName) return")
        HStack(spacing: 12) {
            Text("From").type(16)
            DatePick(label: "From", date: $llStart, parts: .hourAndMinute)
            Spacer(minLength: 0)
            Text("To").type(16)
            DatePick(label: "To", date: $llEnd, parts: .hourAndMinute)
        }
        SmallPrint("You get a reminder before it closes, and a countdown on your Lock Screen.")
    }

    // MARK: Dining and notes

    private var diningSection: some View {
        Button { showLocationPicker = true } label: {
            CardRow(symbol: "fork.knife", title: diningTitle.isEmpty ? "Choose a Restaurant" : diningTitle,
                    detail: ParkLine.name(diningPark)).cardStyle()
        }
        .buttonStyle(.plain)
    }

    private var noteSection: some View {
        TextField("Write a note", text: $noteText, axis: .vertical).lineLimit(3...6).padding(.vertical, 14).fieldBox()
    }

    private var notesField: some View {
        TextField("Notes, optional", text: $notes, axis: .vertical).lineLimit(1...4).fieldBox()
    }

    // MARK: Add

    private var plainAddTitle: String { isFutureDay ? "Add to This Day" : "Add to My Day" }

    private var addTitle: String {
        switch kind {
        case .ride:
            let n = selectedRideIds.count
            return n > 1 ? "Add \(n) Rides" : plainAddTitle
        case .ll:
            return "Add Return Time"
        default:
            return plainAddTitle
        }
    }

    private var canAdd: Bool {
        switch kind {
        case .ride: return !selectedRideIds.isEmpty
        case .show: return selectedShow != nil
        case .ll: return selectedRides.count == 1 && llEnd > llStart
        case .dining: return !diningTitle.trimmingCharacters(in: .whitespaces).isEmpty
        case .note: return !noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The time a ride or show is planned for (nil = anytime)
    private var plannedTime: Date? {
        switch when {
        case .anytime: return nil
        case .now: return .now
        case .best:
            return bestHour.flatMap { Calendar.current.date(bySettingHour: $0, minute: 0, second: 0, of: .now) }
        case .custom: return customTime
        case .showtime: return showtime
        }
    }

    private func save() {
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var order = (planItems.map(\.sortOrder).max() ?? 0) + 1
        var items: [PlanItem] = []
        func insert(title: String, kind: String, rideId: String?, park: String, time: Date?) {
            items.append(PlanItem(date: planDate, scheduledTime: time, title: title, kind: kind, rideId: rideId,
                                  parkName: park, resort: resort, notes: trimmedNotes, sortOrder: order))
            order += 1
        }

        do {
            switch kind {
            case .ride:
                for ride in selectedRides {
                    insert(title: ride.name, kind: "ride", rideId: ride.id, park: parkName(ride.parkId), time: plannedTime)
                }
            case .show:
                if let show = selectedShow {
                    insert(title: show.name, kind: "show", rideId: nil, park: parkName(show.parkId), time: plannedTime)
                }
            case .ll:
                if let ride = selectedRides.first {
                    // PlanItem + Live Activity + closing-soon reminder, like every other return
                    try ReturnTimeLogger.log(passLabel: passName, isOpenEnded: false, rideId: ride.id, rideName: ride.name,
                                             parkName: parkName(ride.parkId), resort: resort,
                                             returnStart: llStart, returnEnd: llEnd, context: context)
                }
            case .dining:
                insert(title: diningTitle.trimmingCharacters(in: .whitespaces), kind: "dining", rideId: nil,
                       park: diningPark, time: diningTime)
            case .note:
                insert(title: noteText.trimmingCharacters(in: .whitespacesAndNewlines), kind: "note", rideId: nil,
                       park: "", time: nil)
            }
            if !items.isEmpty { try context.insertAndSave(items) }
            dismiss()
        } catch {
            saveFailure = SaveFailure(kind == .ll ? "Your return time" : "Your plan", error) { save() }
        }
    }

    // MARK: Pieces

    private func searchField(prompt: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.accentText).accessibilityHidden(true)
            TextField(prompt, text: $search).autocorrectionDisabled().focused($isSearching)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("Clear search")
            }
        }
        .fieldBox()
    }

    /// The show's times on the day being planned: today's upcoming ones, or on a future day
    /// today's schedule moved onto that day
    private func showtimes(for show: DisplayShow) -> [Date] {
        let times = show.showtimes.compactMap(\.startDate)
        guard isFutureDay else { return AddPlanDefaults.upcomingShowtimes(times) }
        return times.compactMap { FutureDay.moving($0, to: planDate) }.sorted()
    }
}
