import SwiftUI

/// The ride cards along the bottom of the map, best first. Swipe for the next one; its pin turns
/// gold as its card arrives.
struct RideDeck: View {
    let screen: MapScreenState
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 140
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cards = screen.board.deck, best = screen.board.contents.bestId
        Group {
            if cards.isEmpty {
                DeckPlaceholder(screen: screen).frame(height: height).padding(.horizontal, 12)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(cards) { brief in
                            RideCard(brief: brief, isBest: brief.id == best, height: height, screen: screen)
                                .containerRelativeFrame(.horizontal) { width, _ in min(width - 28, 420) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 12, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: Binding(get: { screen.currentId }, set: { id in
                    if let id, id != screen.currentId { screen.cardId = id }
                }), anchor: .leading)   // without it, a pin's card can stop against the right side
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .frame(height: height)
                .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: screen.cardId)
                .sensoryFeedback(.selection, trigger: screen.cardId)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

private struct RideCard: View {
    let brief: RideBrief
    let isBest: Bool
    let height: CGFloat
    let screen: MapScreenState
    @Environment(AppState.self) private var appState

    var body: some View {
        let isTiming = appState.activeTimerRideId == brief.id
        let words = brief.advice.short
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                WaitBadge(advice: brief.advice)
                VStack(alignment: .leading, spacing: 2) {
                    if isBest { Text("Best right now").type(13.5, .semibold).foregroundStyle(WaitsPalette.gold) }
                    HStack(spacing: 6) {
                        Text(brief.name).type(brief.name.count > 27 ? 16 : 20, .bold, .serif).lineLimit(brief.name.count > 40 ? 2 : 1).minimumScaleFactor(0.8)
                        if brief.isMustDo { Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WaitsPalette.gold) }
                    }
                    Text("\(Text(words.lead).fontWeight(.bold))\(words.rest)").type(15).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(minHeight: 58)
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                if isTiming {
                    Image(systemName: "stopwatch").font(.system(size: 15, weight: .medium))
                    Text("Line timer running")
                } else if let walk = brief.walk {
                    Image(systemName: "figure.walk").font(.system(size: 15, weight: .medium))
                    Text("\(walk) min walk")
                } else {
                    Text(ParkLine.name(brief.parkName))
                }
                Spacer(minLength: 8)
                RideMainButton(brief: brief, screen: screen)
            }
            .type(14)
            .lineLimit(1)
            .foregroundStyle(WaitsPalette.soft)
        }
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 12, trailing: 14))
        .frame(height: height)
        .floating(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { screen.openRideId = brief.id }
        .contextMenu { RideMenu(brief: brief, screen: screen) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(isBest ? "Best right now: " : "")\(brief.name), \(brief.ride.spokenStatus). \(words.lead)\(words.rest)")
        .accessibilityAction(named: "Ride details") { screen.openRideId = brief.id }
        .accessibilityIdentifier("rideCard")
    }
}

/// When there's no ride to show a card for
private struct DeckPlaceholder: View {
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if viewModel.allRides.isEmpty, let problem = viewModel.errorMessage, !viewModel.isLoading, !viewModel.isLoadingParks {
                title("Couldn’t load the waits")
                detail(problem)
                Spacer(minLength: 0)
                Button { Task { await viewModel.retry() } } label: { Text("Try Again").type(15, .bold).padding(.horizontal, 20) }
                    .buttonStyle(WaitsButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if viewModel.allRides.isEmpty {
                HStack(spacing: 12) {
                    ThinkingOrb(size: 16)
                    title("Getting today’s waits")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if screen.mustDoOnly {
                title("No Must-Dos running here")
                detail("Star a ride on its page to add it.")
                Spacer(minLength: 0)
                Button { screen.mustDoOnly = false } label: { Text("Show Every Ride").type(15, .bold).padding(.horizontal, 20) }
                    .buttonStyle(WaitsButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                title(viewModel.isOffline ? "No signal" : "No rides running right now")
                detail(viewModel.isOffline ? "Waits show again once you’re back online." : "Tap a ride on the map for its page, or All rides for the whole list.")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .floating(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func title(_ text: String) -> some View { Text(text).type(20, .bold, .serif) }
    private func detail(_ text: String) -> some View { Text(text).type(15).foregroundStyle(WaitsPalette.soft).lineLimit(2) }
}
