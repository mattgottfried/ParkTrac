import SwiftUI
import SwiftData

/// The Lightning Lane (or Express Pass) sheet: the next return times, a watch for an earlier one that
/// only ever tells you, and the return you've saved.
struct LightningLaneSection: View {
    let ride: DisplayRide
    var parkName: String = ""
    /// Names differ by resort: Lightning Lane Multi/Single Pass at Disney, Express Pass at
    /// Universal Orlando.
    var resort: ParkGroup = .disney

    private var names: (free: String, paid: String, section: String, short: String) { resort.returnPassNames }
    private var bookingApp: BookingApp { .for(resort) }

    @Environment(\.modelContext) private var context
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Query(filter: #Predicate<PlanItem> { $0.kind == "ll" && !$0.isDone }) private var openLLReturns: [PlanItem]

    private var service: LightningLaneWatchService { .shared }
    private var existing: LightningLaneWatch? { service.watch(for: ride.id) }

    @State private var windowStart: Date = LightningLaneSection.defaultStart()
    @State private var windowEnd: Date = LightningLaneSection.defaultEnd()
    @State private var editing = false
    @State private var costToast: String?
    @State private var saveFailure: SaveFailure?

    var body: some View {
        let logged = loggedReturn
        // A watch stays in reach even if the feed drops this ride's times
        let watch = logged == nil && !editing ? existing : nil
        let choosing = logged == nil && watch == nil && ride.multiPass != nil
        RideSheetPage(title: names.section, subtitle: ride.name) {
            if let costToast {
                Label(costToast, systemImage: "checkmark.circle.fill").type(15, .semibold).foregroundStyle(Theme.gain).transition(.opacity)
            }
            if let logged, let start = logged.llReturnStart {
                booked(start: start, end: logged.llReturnEnd)
            } else {
                if let multi = ride.multiPass { multiCard(multi, hasLinks: choosing) }
                if let single = ride.singlePass { singleCard(single, hasLink: ride.multiPass != nil || watch != nil) }
                if let watch { watching(watch) } else if choosing { watchTimes }
                notes(choosing: choosing)
            }
            if viewModel.parkyParkIds.contains(ride.parkId) {
                Link(ParkyCredit.text, destination: ParkyCredit.url).type(13.5, .semibold).foregroundStyle(Theme.accentText)
            }
        } footer: {
            if logged == nil {
                if choosing {
                    Button(existing == nil ? "Watch for Openings" : "Save Times") { saveWatch() }.buttonStyle(.wideGold)
                } else {
                    if ride.multiPass != nil {
                        Button("I Booked It") { logBooked() }.buttonStyle(.wideWhite).disabled(ride.multiPass?.isAvailable != true)
                    } else if watch == nil, let single = ride.singlePass {
                        Button(singleBookedTitle(single)) { logBookedSingle() }.buttonStyle(.wideWhite).disabled(!single.isAvailable)
                    }
                    Button(bookingApp.openTitle) { bookingApp.open() }.buttonStyle(.wideGold)
                }
            }
        }
        .onAppear { loadExisting() }
        .onChange(of: windowStart) { _, start in
            if windowEnd < start { windowEnd = start }
        }
        .saveFailureAlert($saveFailure)
    }

    // MARK: Words

    /// "Disney"
    private var brand: String {
        switch resort {
        case .disney:    return "Disney"
        case .universal: return "Universal"
        case .seaworld:  return "SeaWorld"
        }
    }

    private func price(_ info: LightningLaneInfo) -> String? {
        info.price.map { $0.hasSuffix(".00") ? String($0.dropLast(3)) : $0 }
    }

    private func singleBookedTitle(_ info: LightningLaneInfo) -> String {
        price(info).map { "I Booked It, \($0)" } ?? "I Booked It"
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "3:20 to 4:20 PM", or "11:20 AM to 12:20 PM"
    private static func span(_ start: Date, _ end: Date) -> String {
        let calendar = Calendar.current
        let sameHalf = (calendar.component(.hour, from: start) < 12) == (calendar.component(.hour, from: end) < 12)
        let first = sameHalf ? start.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) : clock(start)
        return "\(first) to \(clock(end))"
    }

    // MARK: Booked

    /// Today's logged Lightning Lane for this ride that hasn't been used yet
    private var loggedReturn: PlanItem? {
        openLLReturns.first { $0.rideId.map { RideCatalog.isSame($0, ride.id) } == true && Calendar.current.isDateInToday($0.date) }
    }

    private func booked(start: Date, end: Date?) -> some View {
        let closes = end.flatMap { $0 == .distantFuture ? nil : $0 }
        return Group {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    TickMark(isOn: true).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Return time saved").type(15, .semibold).foregroundStyle(.secondary)
                        Text(closes.map { Self.span(start, $0) } ?? Self.clock(start)).type(27, .bold, .rounded).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if let closes {
                    RowDivider()
                    SmallPrint(Self.reminder(closes: closes)).padding(.vertical, 12)
                }
                if let multi = ride.multiPass { nextNow(names.free, multi) }
                if let single = ride.singlePass { nextNow(passName(single), single) }
            }
            .rideSheetCard()
            SmallPrint("After you ride, tick it off in My Day.")
        }
    }

    private static func reminder(closes: Date) -> String {
        let remindAt = closes.addingTimeInterval(-600)
        return remindAt > .now ? "We'll remind you at \(clock(remindAt)), 10 minutes before it closes." : "It closes at \(clock(closes))."
    }

    @ViewBuilder private func nextNow(_ name: String, _ info: LightningLaneInfo) -> some View {
        RowDivider()
        RideSheetRow(title: "Next return time now, \(name)", value: detail(for: info))
    }

    private func logBooked() {
        guard let multi = ride.multiPass, multi.isAvailable, let start = multi.returnStart else { return }
        do {
            try ReturnTimeLogger.logLightningLaneNow(
                rideId: ride.id, rideName: ride.name, parkName: parkName,
                returnStart: start, returnEnd: multi.returnEnd,
                resort: resort, passLabel: names.free, context: context)
        } catch {
            saveFailure = SaveFailure("Your return time", error, hint: "") { logBooked() }
        }
    }

    /// Logs the paid Single Pass return, and auto-logs its price into Spending so the trip
    /// budget reflects real Lightning Lane spend without typing it in by hand.
    private func logBookedSingle() {
        guard let single = ride.singlePass, single.isAvailable, let start = single.returnStart else { return }
        let purchase = single.amount.flatMap { amount in
            amount > 0 ? PurchaseLog(
                amount: amount, category: names.section, resort: resort.rawValue,
                note: "\(ride.name) — \(names.paid)", isAPEligible: false) : nil
        }
        do {
            try ReturnTimeLogger.logLightningLaneNow(
                rideId: ride.id, rideName: ride.name, parkName: parkName,
                returnStart: start, returnEnd: single.returnEnd,
                resort: resort, passLabel: names.paid, purchase: purchase, context: context)
        } catch {
            saveFailure = SaveFailure("Your return time", error, hint: "") { logBookedSingle() }
            return
        }
        if let amount = purchase?.amount {
            let text = single.price ?? amount.formatted(.currency(code: resort.currencyCode))
            withAnimation { costToast = "\(text) added to your Spending" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                withAnimation { costToast = nil }
            }
        }
    }

    // MARK: Cards

    private func passName(_ info: LightningLaneInfo) -> String {
        price(info).map { "\(names.paid), \($0)" } ?? names.paid
    }

    private func detail(for info: LightningLaneInfo) -> String {
        switch info.state {
        case .available:       return info.returnStart.map(Self.clock) ?? "Available"
        case .temporarilyFull: return "Full for now"
        case .soldOut:         return "Sold out"
        case .unknown:         return "Not posted"
        }
    }

    private func nextReturn(_ info: LightningLaneInfo, pass: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Next return time").type(15, .semibold).foregroundStyle(.secondary)
                Text(detail(for: info)).type(info.isAvailable ? 32 : 24, .bold, .rounded).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(info.isAvailable ? Color.primary : Color.secondary)
            }
            Spacer(minLength: 4)
            Text(pass).type(15, .semibold).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func multiCard(_ info: LightningLaneInfo, hasLinks: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            nextReturn(info, pass: names.free)
            if hasLinks {
                RowDivider()
                HStack {
                    Button(bookingApp.openTitle) { bookingApp.open() }
                    Spacer(minLength: 12)
                    Button("I Booked It") { logBooked() }
                        .disabled(!info.isAvailable)
                        .opacity(info.isAvailable ? 1 : 0.4)
                }
                .type(16, .semibold)
                .buttonStyle(TextButtonStyle())
            }
        }
        .rideSheetCard()
    }

    /// `hasLink`: the big buttons below are for the other pass, so this one has its own
    private func singleCard(_ info: LightningLaneInfo, hasLink: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            nextReturn(info, pass: passName(info))
            if hasLink && info.isAvailable {
                RowDivider()
                Button(singleBookedTitle(info)) { logBookedSingle() }
                    .type(16, .semibold)
                    .buttonStyle(TextButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .rideSheetCard()
    }

    // MARK: Notes

    @ViewBuilder private func notes(choosing: Bool) -> some View {
        if choosing { SmallPrint(watchNote) }
        if let single = ride.singlePass, single.isAvailable, let start = single.returnStart {
            SmallPrint(singleNote(single, start: start))
        }
        let isAvailable = ride.multiPass?.isAvailable == true || ride.singlePass?.isAvailable == true
        SmallPrint("\(isAvailable ? "Booked a different time?" : "Already booked?") Save it with Return Time on the ride's page.")
    }

    private var watchNote: String {
        let alerts = InstantAlertsService.shared
        let how = alerts.isEnabled && alerts.isHealthy
            ? "We check every minute, even when ThrillTrack is closed."
            : "We check every minute while ThrillTrack is open, and less often when it's closed."
        return how + " We only tell you. You book it in the \(brand) app."
    }

    private func singleNote(_ info: LightningLaneInfo, start: Date) -> String {
        let button = ride.multiPass == nil ? "I Booked It" : singleBookedTitle(info)
        let cost = (info.amount ?? 0) > 0 ? price(info).map { " and adds \($0) to your Spending" } ?? "" : ""
        return "After you book \(names.paid) in the \(brand) app, tap \(button). That saves the \(Self.clock(start)) return here\(cost)."
    }

    // MARK: Watch

    private func watching(_ watch: LightningLaneWatch) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                SoftIcon(symbol: "bell.fill")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Watching \(Self.span(watch.windowStart, watch.windowEnd))").type(17, .semibold)
                    SmallPrint(watch.lastNotifiedStart.map { "We told you about \(Self.clock($0)). You'll hear again if an earlier time opens." }
                               ?? "We'll tell you when a return time opens.")
                }
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            RowDivider()
            HStack {
                // Only a ride with times to watch has anything to change
                if ride.multiPass != nil { Button("Change Times") { editing = true }.buttonStyle(TextButtonStyle()) }
                Spacer(minLength: 12)
                Button { service.remove(rideId: ride.id) } label: {
                    Text("Stop Watching").foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .type(16, .semibold)
        }
        .rideSheetCard()
    }

    private var watchTimes: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageSection(ride.multiPass?.isAvailable == true ? "Want an earlier time?" : "Want to know when one opens?")
            VStack(spacing: 0) {
                RideSheetRow(title: "Tell me from") {
                    DatePick(label: "Tell me from", date: $windowStart, parts: .hourAndMinute)
                }
                RowDivider()
                RideSheetRow(title: "Until") {
                    DatePick(label: "Until", date: $windowEnd, parts: .hourAndMinute, range: windowStart ... Date.distantFuture)
                }
            }
            .rideSheetCard()
        }
    }

    private func loadExisting() {
        guard let watch = existing else { return }
        windowStart = watch.windowStart
        windowEnd = watch.windowEnd
    }

    private func saveWatch() {
        // DatePicker only edits the time; pin both ends to today
        let start = Self.today(at: windowStart)
        let end = max(start, Self.today(at: windowEnd))
        var watch = existing ?? LightningLaneWatch(
            rideId: ride.id, rideName: ride.name, parkId: ride.parkId, parkName: parkName,
            day: Calendar.current.startOfDay(for: .now),
            windowStart: start, windowEnd: end)
        watch.passName = names.free
        watch.resortRaw = resort.rawValue
        watch.windowStart = start
        watch.windowEnd = end
        service.save(watch)
        editing = false
        Task { await NotificationService.shared.requestAuthorization() }
    }

    // MARK: Time helpers

    private static func today(at time: Date) -> Date {
        let cal = Calendar.current
        let parts = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: .now) ?? time
    }

    /// Now, rounded up to the next quarter hour
    private static func defaultStart() -> Date {
        let cal = Calendar.current
        let now = Date()
        let minute = cal.component(.minute, from: now)
        let add = (15 - minute % 15) % 15
        return cal.date(byAdding: .minute, value: add, to: now) ?? now
    }

    /// 9 PM today, or the start + 1 h if it's already later than that
    private static func defaultEnd() -> Date {
        let nine = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: .now) ?? .now
        return max(nine, defaultStart().addingTimeInterval(3600))
    }
}
