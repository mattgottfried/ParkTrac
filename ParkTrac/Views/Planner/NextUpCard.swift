import SwiftUI
import SwiftData

/// Genie-style "Next up": the next stop of today's live plan, with Done / Skip, what comes
/// after, and rides that fit the party's interests. Shown in All rides, My Day and My Trips.
struct NextUpCard: View {
    enum Look {
        /// The navy summary card on a light page
        case page
        /// Gold outline, on All rides' navy
        case list
    }

    let resort: ParkGroup
    var look = Look.page
    /// Rides in the list below, which already shows their waits
    var listed: Set<String> = []
    /// What comes after, and short waits you'd like. Off where the page lists those itself.
    var showsRest = true

    @Environment(\.modelContext) private var context
    @Environment(\.waits) private var palette
    @Environment(WaitTimesViewModel.self) private var viewModel
    @State private var itineraries = ItineraryService.shared

    var body: some View {
        if let plan = itineraries.active(for: resort) {
            switch look {
            case .page:
                HeroPanel(spacing: 12) { content(plan) }
            case .list:
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                VStack(alignment: .leading, spacing: 10) { content(plan) }
                    .foregroundStyle(WaitsPalette.ink)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.card, in: shape)
                    .overlay(shape.strokeBorder(WaitsPalette.gold.opacity(0.75), lineWidth: 1.5).allowsHitTesting(false))
            }
        }
    }

    @ViewBuilder private func content(_ plan: DayItinerary) -> some View {
        HStack {
            Text("Next up").type(15, .semibold).foregroundStyle(WaitsPalette.gold).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Text("\(plan.doneIds.count) of \(plan.rides.count) rides done")
                .type(14, .semibold).monospacedDigit().contentTransition(.numericText()).foregroundStyle(WaitsPalette.soft)
        }
        if let stop = itineraries.nextStop {
            title(stop)
            if let rideId = stop.rideId { buttons(rideId) }
            if showsRest { rest }
        } else {
            Text(plan.remainingRides.isEmpty ? "All your picks are done" : "Planning from live waits").type(16).foregroundStyle(WaitsPalette.soft)
        }
        weather
        if showsRest, !itineraries.suggestions.isEmpty { suggestions }
    }

    // MARK: The next stop

    @ViewBuilder private func title(_ stop: PlannedStop) -> some View {
        if let rideId = stop.rideId {
            Button { DeepLinkRouter.shared.open(.ride(id: rideId)) } label: {
                HStack {
                    words(stop)
                    Spacer(minLength: 4)
                    if look == .list { Image(systemName: "chevron.right").type(14, .bold).foregroundStyle(WaitsPalette.soft).accessibilityHidden(true) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ride details")
        } else {
            words(stop).accessibilityElement(children: .combine)
        }
    }

    private func words(_ stop: PlannedStop) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(stop.title).type(look == .list ? 22 : 23, .bold, .serif).lineLimit(2).minimumScaleFactor(0.85)
            Text(detail(for: stop)).type(look == .list ? 15 : 16).foregroundStyle(WaitsPalette.soft)
        }
        .multilineTextAlignment(.leading)
    }

    private func buttons(_ rideId: String) -> some View {
        HStack(spacing: 10) {
            Button {
                itineraries.markDone(rideId)
                replan()
            } label: {
                if look == .list { Text("Done").type(16, .bold).frame(maxWidth: .infinity) } else { Text("Done").type(16, .bold).frame(width: 120) }
            }
            .buttonStyle(WaitsButtonStyle(height: 46))
            Button {
                itineraries.skip(rideId)
                replan()
            } label: {
                if look == .list {
                    Text("Skip").type(16, .semibold).foregroundStyle(WaitsPalette.gold).frame(width: 120, height: 46).background(palette.raised, in: Capsule())
                } else {
                    Text("Skip").type(16, .semibold).frame(width: 96, height: 46).overlay(Capsule().strokeBorder(WaitsPalette.soft.opacity(0.6)))
                        .contentShape(Capsule())
                }
            }
            .buttonStyle(.plain)
            if look == .page {
                Spacer(minLength: 0)
                Button { DeepLinkRouter.shared.open(.ride(id: rideId)) } label: {
                    Text("Ride Page").type(16, .semibold).foregroundStyle(WaitsPalette.gold).lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: The rest

    @ViewBuilder private var rest: some View {
        let after = Array((itineraries.live?.stops ?? []).dropFirst().prefix(2))
        if !after.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(after.enumerated()), id: \.offset) { _, stop in
                    HStack {
                        Text("Then \(stop.title)").lineLimit(1)
                        Spacer(minLength: 8)
                        Text(timeText(inLine(stop))).monospacedDigit().fixedSize()
                    }
                    .type(15)
                    .foregroundStyle(WaitsPalette.ink.opacity(0.92))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private var weather: some View {
        let rain = RainForecastService.shared.headline(for: resort)
        let heat = HeatForecastService.shared.headline(for: resort)
        if rain != nil || heat != nil {
            if look == .page { line }
            if let rain { HeadsUpLine(text: rain, symbol: "cloud.rain.fill", tint: Color(rgb: 0x9CC4F5)) }
            if let heat { HeadsUpLine(text: heat, symbol: "sun.max.fill", tint: Color(rgb: 0xFFC48A)) }
        }
    }

    private var line: some View {
        Rectangle().fill(look == .list ? palette.line : Color.white.opacity(0.16)).frame(height: 1)
    }

    @ViewBuilder private var suggestions: some View {
        line
        Text("You'd like these too").type(14, .semibold).foregroundStyle(WaitsPalette.soft)
        ForEach(itineraries.suggestions, id: \.id) { ride in
            HStack(spacing: 5) {
                Text(ride.name).type(15.5).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(ride.wait) min").type(15.5, .bold, .rounded).monospacedDigit().fixedSize()
                Button {
                    let parkId = viewModel.allRides.first { $0.id == ride.id }?.parkId ?? ""
                    itineraries.add(.init(id: ride.id, name: ride.name, parkId: parkId))
                    replan()
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(WaitsPalette.gold)
                        .frame(width: 34, height: 34)
                        .background(look == .list ? palette.raised : Color.white.opacity(0.14), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -5)
                .padding(.trailing, -5)
                .accessibilityLabel("Add \(ride.name) to the plan")
            }
        }
    }

    // MARK: Words

    private func timeText(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// When you join the line, after the walk; a show or meal's own time
    private func inLine(_ stop: PlannedStop) -> Date {
        stop.kind == "ride" ? stop.start.addingTimeInterval(Double(stop.walkMinutes) * 60) : stop.start
    }

    /// "Get in line about 10:44 AM, 9 min walk", "9 min walk, then about 45 min in line" or "At 6:30 PM"
    private func detail(for stop: PlannedStop) -> String {
        guard stop.kind == "ride" else { return "At \(timeText(stop.start))" }
        let walk = stop.walkMinutes > 0 ? "\(stop.walkMinutes) min walk" : nil
        let now = Date.now
        if look == .page, stop.start <= now.addingTimeInterval(5 * 60) {
            return walk.map { "\($0), then about \(stop.waitMinutes) min in line" } ?? "About \(stop.waitMinutes) min in line"
        }
        let arrive = inLine(stop)
        var parts = [arrive <= now.addingTimeInterval(120) ? "Go now" : "Get in line about \(timeText(arrive))"]
        if let walk { parts.append(walk) }
        if !listed.contains(stop.rideId ?? "") { parts.append("about \(stop.waitMinutes) min wait") }
        return parts.joined(separator: ", ")
    }

    private func replan() {
        itineraries.replan(viewModel: viewModel, resort: resort, location: nil, context: context)
    }
}

/// "Rain likely 3 to 5 PM, indoor rides planned then"
private struct HeadsUpLine: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text("\(text.replacingOccurrences(of: "–", with: " to ")), indoor rides planned then").fixedSize(horizontal: false, vertical: true)
        }
        .type(13.5)
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }
}

/// The rain line on a light page (Smart Planner)
struct RainHeadsUp: View {
    let text: String
    var body: some View { HeadsUpLine(text: text, symbol: "cloud.rain.fill", tint: Theme.upcoming) }
}

/// Same, for the hottest hours of the day (`HeatForecastService`).
struct HeatHeadsUp: View {
    let text: String
    var body: some View { HeadsUpLine(text: text, symbol: "sun.max.fill", tint: Theme.accentText) }
}
