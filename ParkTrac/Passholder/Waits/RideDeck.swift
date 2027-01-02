import SwiftUI

/// Under the map's buttons. Just a slim bar until you tap a ride, then that ride's card. Swiping
/// up anywhere on the controls opens All rides (`SwipeUpForRides`).
struct RideDeck: View {
    let screen: MapScreenState
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 132
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        let rides = screen.board.deck
        Group {
            if let ride = screen.board.brief(screen.currentId) {
                RideCard(brief: ride, height: height, screen: screen)
            } else if rides.isEmpty, hasProblem {
                DeckPlaceholder(screen: screen).frame(height: height)
            } else {
                RideBar(words: words(rides), detail: RideOrder.shortWaits(rides), symbol: rides.isEmpty ? nil : "hand.tap", screen: screen)
            }
        }
        .padding(.horizontal, 12)
        .sensoryFeedback(.selection, trigger: screen.cardId)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Something a button can fix
    private var hasProblem: Bool {
        if viewModel.allRides.isEmpty { return viewModel.errorMessage != nil && !viewModel.isLoading && !viewModel.isLoadingParks }
        return screen.mustDoOnly
    }

    private func words(_ rides: [RideBrief]) -> String {
        if !rides.isEmpty { return "Tap a ride" }
        if viewModel.allRides.isEmpty { return "Getting today’s waits" }
        return viewModel.isOffline ? "No signal, so no waits yet" : "No rides running right now"
    }
}

/// The handle for All rides
private struct RideBar: View {
    let words: String
    let detail: String?
    let symbol: String?
    let screen: MapScreenState

    var body: some View {
        Button { screen.showList() } label: {
            HStack(spacing: 9) {
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(WaitsPalette.gold) }
                Text(words).type(15, .semibold)
                Spacer(minLength: 8)
                if let detail { Text(detail).type(14).monospacedDigit().foregroundStyle(WaitsPalette.soft) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 18)
            .padding(.top, 9)
            .frame(minHeight: 50)
            .overlay(alignment: .top) { Capsule().fill(WaitsPalette.soft.opacity(0.55)).frame(width: 34, height: 4).padding(.top, 6) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .floating(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityLabel([words, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows every ride in a list")
        .accessibilityIdentifier("rideBar")
    }
}

/// Swipe up on what's at the bottom of the map for All rides; down puts a ride's card away.
struct SwipeUpForRides: ViewModifier {
    let screen: MapScreenState
    /// One thing per drag: closing a card moves the controls under your finger
    @GestureState private var isDragging = false
    @State private var hasActed = false

    enum Move { case list, closeCard }

    /// What a drag means so far (pure)
    static func move(_ by: CGSize, hasCard: Bool) -> Move? {
        guard abs(by.height) > 26, abs(by.height) > abs(by.width) * 1.3 else { return nil }
        return by.height < 0 ? .list : hasCard ? .closeCard : nil
    }

    func body(content: Content) -> some View {
        // Ahead of the buttons, so a swipe that starts on one doesn't press it too
        content.highPriorityGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { act(on: $0.translation) }
            // A quick flick is short, but it's headed somewhere
            .onEnded { act(on: $0.predictedEndTranslation) })
            .onChange(of: isDragging) { _, dragging in if !dragging { hasActed = false } }
    }

    private func act(on drag: CGSize) {
        guard !hasActed, screen.panel == nil, !screen.showsList, let move = Self.move(drag, hasCard: screen.cardId != nil) else { return }
        hasActed = true
        switch move {
        case .list:      screen.showList()
        case .closeCard: screen.cardId = nil
        }
    }
}

/// Pulling All rides down from its top goes back to the map, the way it came.
struct PullDownToClose: ViewModifier {
    let close: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // Only when a finger lets go, so a fast scroll to the top doesn't close it
            content.onScrollPhaseChange { old, new, context in
                let pulled = -(context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                if old == .interacting, new != .interacting, pulled > 70 { close() }
            }
        } else {
            content
        }
    }
}

private struct RideCard: View {
    let brief: RideBrief
    let height: CGFloat
    let screen: MapScreenState
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false

    var body: some View {
        let isTiming = appState.activeTimerRideId == brief.id
        let words = brief.advice.short
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                WaitBadge(advice: brief.advice)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(brief.name).type(brief.name.count > 27 ? 16 : 20, .bold, .serif).lineLimit(brief.name.count > 40 ? 2 : 1).minimumScaleFactor(0.8)
                        if brief.isMustDo { Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WaitsPalette.gold) }
                    }
                    Text("\(Text(words.lead).fontWeight(.bold))\(words.rest)").type(15).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.trailing, 30)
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
        .overlay(alignment: .topTrailing) {
            Button { screen.cardId = nil } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(WaitsPalette.soft)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("closeCard")
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { screen.openRideId = brief.id }
        .contextMenu { RideMenu(brief: brief, screen: screen) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(brief.name), \(brief.ride.spokenStatus). \(words.lead)\(words.rest)")
        .accessibilityAction(named: "Ride details") { screen.openRideId = brief.id }
        .accessibilityAction(.escape) { screen.cardId = nil }
        .accessibilityIdentifier("rideCard")
        // It rises in by itself: the room it takes changes once, so the map isn't worked out again and again
        .opacity(hasArrived ? 1 : 0)
        .offset(y: hasArrived || reduceMotion ? 0 : 24)
        .onAppear { withAnimation(.snappy(duration: 0.25)) { hasArrived = true } }
    }
}

/// Nothing to show, and a button that can help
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
            } else {
                title("No Must-Dos running here")
                detail("Star a ride on its page to add it.")
                Spacer(minLength: 0)
                Button { screen.mustDoOnly = false } label: { Text("Show Every Ride").type(15, .bold).padding(.horizontal, 20) }
                    .buttonStyle(WaitsButtonStyle())
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .floating(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func title(_ text: String) -> some View { Text(text).type(20, .bold, .serif) }
    private func detail(_ text: String) -> some View { Text(text).type(15).foregroundStyle(WaitsPalette.soft).lineLimit(2) }
}
