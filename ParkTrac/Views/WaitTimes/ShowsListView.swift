import SwiftUI
import UserNotifications

/// Today's shows: the next one first, with its time and how soon. Shows with no times come last.
struct ShowsListView: View {
    let shows: [DisplayShow]
    /// "Magic Kingdom", or nil for every park
    let place: String?
    /// Show times in the park's time zone
    var timeZone: TimeZone = .current
    var resort: ParkGroup = .disney
    /// Park id → its name
    let parkNames: [String: String]

    @State private var selected: DisplayShow?

    private struct Line: Identifiable {
        let show: DisplayShow
        let hasTimes: Bool
        let next: Date?
        let later: Date?
        var id: String { show.id }
    }

    var body: some View {
        let timeFmt = ParkTime.formatter("h:mm a", timeZone)
        SheetPage(title: "Shows", subtitle: "\(place ?? "Every park"), today", spacing: 14) {
            if shows.isEmpty {
                EmptyStateCard(title: "No Shows", detail: "Nothing is scheduled, or show times aren't available.", symbol: "theatermasks")
            } else {
                TimelineView(.everyMinute) { _ in groups(now: .now, timeFmt) }
            }
        }
        .presentationDetents([.fraction(0.82), .large])
        .sheet(item: $selected) { show in
            ShowDetailSheet(show: show, parkName: parkNames[show.parkId] ?? "", resort: resort, timeFmt: timeFmt)
        }
    }

    private func groups(now: Date, _ timeFmt: DateFormatter) -> some View {
        let lines = shows.map { show -> Line in
            let times = show.showtimes.compactMap(\.startDate)
            let next = times.filter { $0 > now }.min()
            return Line(show: show, hasTimes: !times.isEmpty, next: next, later: ShowEncore.later(showtimes: times, next: next, now: now))
        }
        let ahead = lines.filter { $0.next != nil }.sorted { ($0.next ?? now) < ($1.next ?? now) }
        return VStack(alignment: .leading, spacing: 14) {
            card(ahead, now: now, timeFmt)
            section("Finished for today", lines.filter { $0.hasTimes && $0.next == nil }, now: now, timeFmt)
            section("No times posted", lines.filter { !$0.hasTimes }, now: now, timeFmt)
        }
    }

    @ViewBuilder private func section(_ title: String, _ lines: [Line], now: Date, _ timeFmt: DateFormatter) -> some View {
        if !lines.isEmpty {
            PageSection(title)
            card(lines, now: now, timeFmt)
        }
    }

    @ViewBuilder private func card(_ lines: [Line], now: Date, _ timeFmt: DateFormatter) -> some View {
        if !lines.isEmpty {
            LazyVStack(spacing: 10) {
                ForEach(lines) { line in
                    if line.id != lines.first?.id { RowDivider() }
                    Button { selected = line.show } label: { row(line, now: now, timeFmt) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows today's showtimes")
                }
            }
            .cardStyle()
        }
    }

    private func row(_ line: Line, now: Date, _ timeFmt: DateFormatter) -> some View {
        let detail = detail(line, timeFmt)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(line.show.name).type(17, .semibold).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty { Text(detail).type(13.5).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            if let next = line.next {
                let isNear = next.timeIntervalSince(now) < ShowDetailSheet.reminderLead
                VStack(alignment: .trailing, spacing: 3) {
                    Text(timeFmt.string(from: next)).type(17, .bold, .rounded).monospacedDigit()
                    Text(ShowSoon.text(next, now: now)).type(13.5, isNear ? .semibold : .regular)
                        .foregroundStyle(isNear ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                }
                .fixedSize()
            }
            RowChevron()
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The park when you're looking at all of them, the showing after one that's too soon to reach,
    /// and anything unusual about its status.
    private func detail(_ line: Line, _ timeFmt: DateFormatter) -> String {
        var parts: [String] = []
        if place == nil, let park = parkNames[line.show.parkId] { parts.append(park) }
        if let later = line.later { parts.append((parts.isEmpty ? "Then " : "then ") + timeFmt.string(from: later)) }
        if !line.show.isOperating { parts.append(line.show.statusDisplay) }
        return parts.joined(separator: ", ")
    }
}

/// "in 10 min", "in 1 hr 25 min"
private enum ShowSoon {
    static func text(_ date: Date, now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return "starting now" }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes % 60 == 0 ? "in \(minutes / 60) hr" : "in \(minutes / 60) hr \(minutes % 60) min"
    }
}

/// "Missed it, catch the next one" — when the next showing is too soon to reasonably reach,
/// the showing after it (pure, unit tested).
enum ShowEncore {
    static func later(showtimes: [Date], next: Date?, now: Date = .now, leadMinutes: Int = 15) -> Date? {
        guard let next, next.timeIntervalSince(now) < Double(leadMinutes) * 60 else { return nil }
        return showtimes.filter { $0 > next }.min()
    }
}

// MARK: - Show sheet

/// A show's next time, a 15-minute reminder per showing, and Add to My Day.
struct ShowDetailSheet: View {
    let show: DisplayShow
    let parkName: String
    let resort: ParkGroup
    let timeFmt: DateFormatter

    @State private var remindedIds: Set<String> = []
    @State private var reminderFailed = false
    @State private var showAdd = false

    static let reminderLead: TimeInterval = 15 * 60

    var body: some View {
        let times = show.showtimes.compactMap(\.startDate).sorted()
        SheetPage(title: show.name, subtitle: parkName, spacing: 18) {
            TimelineView(.everyMinute) { _ in details(times, now: .now) }
        } footer: {
            Button("Add to My Day") { showAdd = true }.buttonStyle(.wideGold)
        }
        .presentationDetents([.height(570), .large])
        .task { await loadReminders() }
        .sheet(isPresented: $showAdd) {
            AddPlanItemView(resort: resort.rawValue, prefillPark: parkName, prefillShow: show)
        }
    }

    private func details(_ times: [Date], now: Date) -> some View {
        let missed = times.filter { $0 <= now }
        let ahead = times.filter { $0 > now }
        // Under 15 minutes away it's too late to be reminded
        let offered = ahead.filter { $0.addingTimeInterval(-Self.reminderLead) > now || remindedIds.contains(reminderId($0)) }
        let alsoSoon = ahead.dropFirst().filter { !offered.contains($0) }
        return VStack(alignment: .leading, spacing: 18) {
            nextCard(ahead.first, hasTimes: !times.isEmpty, now: now)
            if !offered.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Remind me 15 minutes before").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
                    WrappingRow(spacing: 8) { ForEach(offered, id: \.self) { chip($0) } }
                    if reminderFailed { InlineNotice(text: "The reminder couldn't be set. Try again.", kind: .error) }
                }
            }
            if !alsoSoon.isEmpty { SmallPrint("Also at \(list(Array(alsoSoon))).") }
            if !missed.isEmpty { SmallPrint("You've missed the \(list(missed)) \(missed.count == 1 ? "show" : "shows").") }
        }
    }

    private func nextCard(_ next: Date?, hasTimes: Bool, now: Date) -> some View {
        HStack {
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next show").type(15, .semibold).foregroundStyle(.secondary)
                    Text(timeFmt.string(from: next)).type(32, .bold, .rounded).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                Text(ShowSoon.text(next, now: now)).type(16, .semibold).foregroundStyle(Theme.accentText)
            } else {
                Text(hasTimes ? "No more shows today" : "Show times aren't posted for today").type(17, .semibold)
                Spacer(minLength: 0)
            }
        }
        .cardStyle()
        .accessibilityElement(children: .combine)
    }

    private func chip(_ time: Date) -> some View {
        let text = timeFmt.string(from: time)
        let isOn = remindedIds.contains(reminderId(time))
        return ChoiceChip(title: text, isSelected: isOn) { Task { await toggleReminder(time) } }
            .accessibilityLabel(isOn ? "Cancel reminder for \(text)" : "Remind me 15 minutes before \(text)")
    }

    private func list(_ times: [Date]) -> String { times.map { timeFmt.string(from: $0) }.formatted(.list(type: .and)) }

    // MARK: Reminders (local notification 15 min before a showing)

    private func reminderId(_ time: Date) -> String {
        "show-\(show.id)-\(Int(time.timeIntervalSince1970))"
    }

    private func loadReminders() async {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        remindedIds = Set(pending.map(\.identifier).filter { $0.hasPrefix("show-\(show.id)-") })
    }

    private func toggleReminder(_ time: Date) async {
        let id = reminderId(time)
        let center = UNUserNotificationCenter.current()
        if remindedIds.contains(id) {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            remindedIds.remove(id)
            return
        }
        await NotificationService.shared.requestAuthorization()
        let fire = time.addingTimeInterval(-Self.reminderLead).timeIntervalSinceNow
        guard fire > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "🎭 \(show.name) starts in 15 min"
        content.body = [timeFmt.string(from: time), parkName].filter { !$0.isEmpty }.joined(separator: ", ")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "show-\(show.id)"
        do {
            try await center.add(UNNotificationRequest(
                identifier: id, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: fire, repeats: false)))
            remindedIds.insert(id)
            reminderFailed = false
        } catch {
            reminderFailed = true
        }
    }
}
