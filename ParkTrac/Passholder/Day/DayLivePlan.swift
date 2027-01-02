import SwiftUI
import SwiftData

// The running plan on My Day: the next stop, what's left today, and short waits that fit.

/// The navy card: what to do next, with Done and Skip.
struct DayNextStop: View {
    let resort: ParkGroup
    let plan: DayItinerary

    @Environment(\.modelContext) private var context
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let stop = ItineraryService.shared.nextStop
        HeroPanel(spacing: 12) {
            HStack {
                Text("Next up").type(15, .semibold).foregroundStyle(Theme.gold)
                Spacer()
                Text("\(plan.doneIds.count) of \(DayWords.count(plan.rides.count, "ride")) done").type(14, .semibold).monospacedDigit()
                    .opacity(0.85).contentTransition(.numericText())
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title(stop)).type(23, .bold, .serif).lineLimit(2).minimumScaleFactor(0.9)
                if let stop { Text(DayStop.nextDetail(stop)).type(16).opacity(0.85) }
            }
            .accessibilityElement(children: .combine)
            if let rideId = stop?.rideId { buttons(rideId) }
            let weather = weather
            if !weather.isEmpty {
                Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
                ForEach(weather, id: \.text) { line in
                    HStack(spacing: 8) {
                        Image(systemName: line.symbol).opacity(0.85)
                        Text(line.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .type(14.5)
                }
            }
        }
    }

    private func title(_ stop: PlannedStop?) -> String {
        if let stop { return DayStop.title(stop) }
        return plan.remainingRides.isEmpty ? "All your picks are done" : "Planning from live waits"
    }

    private var weather: [(symbol: String, text: String)] {
        var lines: [(symbol: String, text: String)] = []
        if let rain = RainForecastService.shared.headline(for: resort) {
            lines.append((symbol: "cloud.rain.fill", text: DayWords.spelledOut(rain) + ", so indoor rides go then"))
        }
        if let heat = HeatForecastService.shared.headline(for: resort) {
            lines.append((symbol: "sun.max.fill", text: DayWords.spelledOut(heat) + ", so indoor rides go then"))
        }
        return lines
    }

    private func buttons(_ rideId: String) -> some View {
        HStack(spacing: 10) {
            Button { ItineraryService.shared.markDone(rideId); replan() } label: {
                Text("Done").type(16, .bold).foregroundStyle(WaitsPalette.onGold)
                    .frame(minWidth: 130, minHeight: 46).background(Theme.gold, in: Capsule()).contentShape(Capsule())
            }
            Button { ItineraryService.shared.skip(rideId); replan() } label: {
                Text("Skip").type(16, .semibold)
                    .frame(minWidth: 100, minHeight: 46).overlay(Capsule().strokeBorder(.white.opacity(0.45))).contentShape(Capsule())
            }
            Spacer(minLength: 0)
            Button { DeepLinkRouter.shared.open(.ride(id: rideId)) } label: {
                Text("Ride Page").type(16, .semibold).foregroundStyle(Theme.gold).frame(minHeight: 46).contentShape(Rectangle())
            }
        }
        .lineLimit(1)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func replan() {
        ItineraryService.shared.replan(viewModel: viewModel, resort: resort, location: nil, context: context)
    }
}

/// How one stop of a plan reads.
enum DayStop {
    private static let diningPrefix = "Dining: "

    static func title(_ stop: PlannedStop) -> String {
        stop.title.hasPrefix(diningPrefix) ? String(stop.title.dropFirst(diningPrefix.count)) : stop.title
    }

    /// When you get in line for a ride, or when anything else starts
    static func time(_ stop: PlannedStop) -> Date {
        stop.kind == "ride" ? stop.start.addingTimeInterval(Double(stop.walkMinutes) * 60) : stop.start
    }

    /// "9 min walk, then about 45 min in line", "Dining reservation at 1:15 PM"
    static func nextDetail(_ stop: PlannedStop, now: Date = .now) -> String {
        guard stop.kind == "ride" else { return "\(what(stop)) at \(DayWords.time(stop.start))" }
        let line = "about \(stop.waitMinutes) min in line"
        let text = stop.walkMinutes > 0 ? "\(stop.walkMinutes) min walk, then \(line)" : "About \(stop.waitMinutes) min in line"
        return stop.start > now.addingTimeInterval(300) ? "From \(DayWords.time(stop.start)), \(stop.walkMinutes > 0 ? text : line)" : text
    }

    static func detail(_ stop: PlannedStop, resort: ParkGroup) -> String {
        guard stop.kind == "ride" else { return what(stop) }
        var parts: [String] = []
        if stop.walkMinutes > 0 { parts.append("\(stop.walkMinutes) min walk") }
        if RideMetadata.isIndoor(name: RideCatalog.officialName(feedId: stop.rideId ?? "", name: stop.title), resort: resort) { parts.append(parts.isEmpty ? "Indoors" : "indoors") }
        return parts.joined(separator: ", ")
    }

    private static func what(_ stop: PlannedStop) -> String {
        switch stop.kind {
        case "dining": return stop.title.hasPrefix(diningPrefix) ? "Dining reservation" : "Meal"
        case "show":   return "Show"
        default:       return "Break"
        }
    }
}

/// The stops after the next one, in order, with free time between them.
struct DayRestOfToday: View {
    let resort: ParkGroup
    let plan: DayItinerary
    @Binding var sheet: DaySheet?
    @Binding var asksToEnd: Bool
    @Environment(WaitTimesViewModel.self) private var viewModel

    private struct Free { let minutes: Int; let idea: String? }

    var body: some View {
        let live = ItineraryService.shared.live
        let stops = live?.stops ?? []
        let free = freeTime(stops)
        Section {
            CardTitle(title: "Rest of today") { Button("Tip Board") { sheet = .tipBoard } }.dayTitleRow()
            if let summary = plan.aiSummary {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.accentText)
                    Text(summary).fixedSize(horizontal: false, vertical: true)
                }
                .type(14.5).dayRow()
            }
            if stops.count < 2 {
                Text(stops.isEmpty && !plan.remainingRides.isEmpty ? "Your times show here in a moment." : "Nothing after this.")
                    .type(15).foregroundStyle(.secondary).dayRow()
            }
            ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                if index > 0 { row(stop) }
                if let gap = free[index] { freeRow(gap) }
            }
            if let left = live?.unscheduled, !left.isEmpty {
                Text("Won't fit before close: \(left.joined(separator: ", "))").type(14, .semibold).foregroundStyle(.orange).dayRow()
            }
            HStack {
                if !viewModel.parkyParkIds.isEmpty { DayCredit() }
                Spacer(minLength: 8)
                Button { asksToEnd = true } label: {
                    Text("End Plan").type(15, .semibold).foregroundStyle(.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .dayRow(top: 0, bottom: 4)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        }
    }

    private func row(_ stop: PlannedStop) -> some View {
        DayTimeRow(time: DayWords.time(DayStop.time(stop)), title: DayStop.title(stop), detail: DayStop.detail(stop, resort: resort)) {
            if stop.kind == "ride" { WaitSquare(minutes: stop.waitMinutes, size: 40) } else { DayKindSymbol(kind: stop.kind) }
        }
        .dayRow()
        .swipeActions {
            if let rideId = stop.rideId {
                Button("Done") { ItineraryService.shared.markDone(rideId) }.tint(.green)
                Button("Skip") { ItineraryService.shared.skip(rideId) }.tint(.gray)
            }
        }
    }

    private func freeRow(_ free: Free) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "clock").type(16, .semibold).foregroundStyle(Theme.gain).frame(width: 74, alignment: .leading).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(DayWords.duration(free.minutes)) free").type(16, .semibold).foregroundStyle(Theme.gain)
                if let idea = free.idea { Text(idea).type(13.5).foregroundStyle(.secondary) }
            }
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .combine)
        .dayRow()
        .alignmentGuide(.listRowSeparatorLeading) { _ in 84 }
    }

    /// Free time after each stop, by its place in the plan, with a short wait to fill it
    private func freeTime(_ stops: [PlannedStop]) -> [Int: Free] {
        guard stops.count > 1 else { return [:] }
        var gaps: [Int: PlanGapFinder.Gap] = [:]
        for index in 0..<(stops.count - 1) {
            let gap = PlanGapFinder.Gap(start: stops[index].end, end: stops[index + 1].start)
            if gap.minutes >= PlanGapFinder.minGapMinutes { gaps[index] = gap }
        }
        guard !gaps.isEmpty else { return [:] }
        let planned = RideCatalog.withAllIds(Set(stops.compactMap(\.rideId)))
        var candidates: [(name: String, waitMinutes: Int)] = []
        for ride in viewModel.allRides where ride.isOperating && !planned.contains(ride.id) {
            if let wait = ride.waitMinutes { candidates.append((name: ride.name, waitMinutes: wait)) }
        }
        return gaps.mapValues { gap in
            let pick = PlanGapFinder.fill(gap: gap, candidates: candidates)
            return Free(minutes: gap.minutes, idea: pick.map { "Try \($0.name), about \($0.waitMinutes) min wait" })
        }
    }
}

/// Rides that fit the party's interests and are short right now.
struct DayShortWaits: View {
    let resort: ParkGroup
    @Environment(\.modelContext) private var context
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let ideas = ItineraryService.shared.suggestions
        if !ideas.isEmpty {
            Section {
                CardTitle(ideas.count == 1 ? "Short wait you'd like" : "Short waits you'd like").dayTitleRow()
                ForEach(ideas, id: \.id) { idea in
                    HStack(spacing: 12) {
                        WaitSquare(minutes: idea.wait, size: 40)
                        Text(idea.name).type(16, .semibold).lineLimit(2)
                        Spacer(minLength: 4)
                        Button { add(idea) } label: {
                            Image(systemName: "plus").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.accentText)
                                .frame(width: 40, height: 40).background(Theme.raised, in: Circle())
                                .overlay(Circle().strokeBorder(Theme.hairline)).frame(width: 44, height: 44).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(idea.name) to the plan")
                    }
                    .dayRow()
                }
            }
        }
    }

    private func add(_ idea: InterestSuggestions.Candidate) {
        let parkId = viewModel.allRides.first { $0.id == idea.id }?.parkId ?? ""
        ItineraryService.shared.add(.init(id: idea.id, name: idea.name, parkId: parkId))
        ItineraryService.shared.replan(viewModel: viewModel, resort: resort, location: nil, context: context)
    }
}
