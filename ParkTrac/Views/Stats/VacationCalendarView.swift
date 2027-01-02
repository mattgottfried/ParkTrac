import SwiftUI
import SwiftData

/// One day-by-day view of a whole trip — which resort has a plan each day, how many My Day
/// items and dining reservations, instead of piecing it together from My Day's Coming Up list.
/// Reuses `FutureDayView` as the tap-through, so items/dining/delete all already work there.
struct VacationCalendarView: View {
    let trip: Trip

    @Environment(AppState.self) private var appState
    @Query(sort: \PlanItem.sortOrder) private var allItems: [PlanItem]
    @Query private var allDining: [DiningReservation]

    /// One day, worked out
    private struct Entry: Identifiable {
        let day: Date
        let title: String
        let isToday: Bool
        let detail: String
        let isSaved: Bool
        let isBlocked: Bool
        var id: Date { day }
    }

    var body: some View {
        let entries = makeEntries()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(trip.name), \(long(trip.startDate)) to \(long(trip.endDate))").type(16).foregroundStyle(.secondary)
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        if entry.id != entries.first?.id { RowDivider(inset: 64) }
                        NavigationLink {
                            FutureDayView(day: entry.day, resort: appState.selectedResort.rawValue)
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .cardStyle()
                SmallPrint("Tap a day to see it or add to it. Days your pass is blocked out show in red.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, Theme.Space.section)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .pageTitle("Vacation Calendar")
    }

    private func long(_ day: Date) -> String { day.formatted(.dateTime.month(.wide).day()) }

    private func row(_ entry: Entry) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Text(entry.day.formatted(.dateTime.weekday(.abbreviated))).type(12.5, .semibold)
                Text(entry.day.formatted(.dateTime.day())).type(22, .bold, .rounded).monospacedDigit()
            }
            .foregroundStyle(entry.isToday ? WaitsPalette.onGold : entry.isBlocked ? Theme.loss : Color.primary)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: 50, height: 54)
            .background(entry.isToday ? Theme.gold : Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).type(17, .semibold)
                if entry.isBlocked {
                    Label("Pass blocked out", systemImage: "nosign").labelStyle(TightLabel()).foregroundStyle(Theme.loss).type(14, .semibold)
                }
                if entry.isSaved {
                    Label(entry.detail, systemImage: "checkmark.circle.fill").labelStyle(TightLabel()).foregroundStyle(Theme.gain).type(14)
                } else if !entry.detail.isEmpty {
                    Text(entry.detail).type(14).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            RowChevron()
        }
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: What's on each day

    /// Every day's row from one pass over the records
    private func makeEntries() -> [Entry] {
        let calendar = Calendar.current
        let resort = appState.selectedResort
        var things: [Date: Int] = [:]
        for item in allItems where item.resort == resort.rawValue && !UndoDeleteCenter.shared.isHidden(item) {
            things[calendar.startOfDay(for: item.date), default: 0] += 1
        }
        var meals: [Date: Int] = [:]
        for meal in allDining where meal.resort == resort.rawValue {
            meals[calendar.startOfDay(for: meal.date), default: 0] += 1
        }
        let saved = Set(ItineraryService.shared.upcoming.filter { $0.resortRaw == resort.rawValue }.map { calendar.startOfDay(for: $0.day) })
        let isRunning = ItineraryService.shared.active(for: resort) != nil

        return VacationCalendar.days(start: trip.startDate, end: trip.endDate).map { day in
            let isToday = calendar.isDateInToday(day)
            let blocked = isBlockedOut(day: day, resort: resort)
            let counts = Self.counts(things: things[day] ?? 0, meals: meals[day] ?? 0)
            var detail = ""
            let hasPlan = saved.contains(day) || (isToday && isRunning)
            if hasPlan {
                let plan = isToday && isRunning ? "Plan started" : "Plan saved"
                detail = counts.isEmpty ? plan : "\(plan), \(counts)"
            } else if !counts.isEmpty {
                detail = counts.contains(" and ") ? counts : "\(counts) planned"
            } else if !blocked {
                detail = "Nothing planned"
            }
            let title = isToday ? "Today" : calendar.isDateInTomorrow(day) ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))
            return Entry(day: day, title: title, isToday: isToday, detail: detail, isSaved: hasPlan, isBlocked: blocked)
        }
    }

    /// "5 things and 1 meal"
    private static func counts(things: Int, meals: Int) -> String {
        var parts: [String] = []
        if things > 0 { parts.append("\(things) \(things == 1 ? "thing" : "things")") }
        if meals > 0 { parts.append("\(meals) \(meals == 1 ? "meal" : "meals")") }
        return parts.joined(separator: " and ")
    }

    /// True when your annual pass tier for that resort's brand blocks this day out.
    private func isBlockedOut(day: Date, resort: ParkGroup) -> Bool {
        switch resort.brand {
        case .disney:    return BlockOutService.isBlockedOut(day, disney: appState.disneyPassTier)
        case .universal: return BlockOutService.isBlockedOut(day, universal: appState.universalPassTier)
        case .seaworld:  return BlockOutService.isBlockedOut(day, seaworld: appState.seaworldPassTier)
        }
    }
}

/// A symbol close to its words
private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}
