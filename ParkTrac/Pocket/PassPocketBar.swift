import CoreLocation
import SwiftData
import SwiftUI

/// The day bar above the tabs: today's visit at the selected resort, one line until it's opened.
/// Shows only while you're on a visit, or standing in a park with no visit logged yet.
struct PassPocketBar: View {
    let resort: ParkGroup
    @State private var day = PocketMath.day(.now)
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // The stack stays when there's nothing in it, so the clock below keeps running
        VStack(spacing: 0) {
            if PocketPreferences.shared.showsBar {
                PocketDayBar(resort: resort, day: day)
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { day = PocketMath.day(.now) } }
        .task(id: day) {
            guard let midnight = PocketMath.calendar.date(byAdding: .day, value: 1, to: day) else { return }
            try? await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSinceNow + 1)))
            if !Task.isCancelled { day = PocketMath.day(.now) }
        }
    }
}

/// Which of a resort's parks a location is in, from the parks' own coordinates.
enum PocketNearPark {
    /// Park centers are about this far from their gates. Tighter than the map's 2 km, which also
    /// covers hotels next door.
    static let radius: CLLocationDistance = 900

    static func name(at coordinate: CLLocationCoordinate2D?, parks: [ParkEntity]) -> String? {
        guard let coordinate, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let here = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let nearest = parks.compactMap { park -> (name: String, meters: CLLocationDistance)? in
            guard let center = park.coordinate, CLLocationCoordinate2DIsValid(center) else { return nil }
            return (park.name, here.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude)))
        }
        .min { $0.meters < $1.meters }
        guard let nearest, nearest.meters <= radius else { return nil }
        return PocketRecords.park(in: nearest.name) ?? nearest.name
    }
}

private struct PocketDayBar: View {
    let resort: ParkGroup
    @Query private var visits: [VisitSaving]
    @Query private var purchases: [PurchaseLog]
    @Query private var rides: [RideLog]
    @Query private var reservations: [DiningReservation]
    @Query(sort: \Guest.name) private var guests: [Guest]
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: PocketDraft?

    init(resort: ParkGroup, day: Date) {
        self.resort = resort
        let raw = resort.rawValue
        let end = PocketMath.calendar.date(byAdding: .day, value: 1, to: day) ?? day
        _visits = Query(filter: #Predicate<VisitSaving> { $0.resort == raw && $0.date >= day && $0.date < end }, sort: \.date)
        _purchases = Query(filter: #Predicate<PurchaseLog> { $0.resort == raw && $0.date >= day && $0.date < end }, sort: \.date)
        _rides = Query(filter: #Predicate<RideLog> { $0.resort == raw && $0.riddenAt >= day && $0.riddenAt < end }, sort: \.riddenAt)
        _reservations = Query(filter: #Predicate<DiningReservation> { $0.resort == raw && $0.date >= day && $0.date < end }, sort: \.date)
    }

    var body: some View {
        let preferences = PocketPreferences.shared
        let book = PocketBook(visits: visits, purchases: purchases, rides: rides,
                              passes: PocketPassCard.all(appState: appState, guests: guests, periods: []),
                              me: appState.raterOneLabel, hidden: UndoDeleteCenter.shared.hiddenIds)
        let today = book.ledger.days().values.first
        let atPark = PocketNearPark.name(at: LocationService.shared.userCoordinate, parks: viewModel.parksByGroup[resort] ?? [])
        let active = PocketActiveDay.current(today: today, resort: resort, arrivedAt: preferences.arrivals[resort.rawValue],
                                             endedOn: preferences.ends[resort.rawValue], atPark: atPark)
        VStack(spacing: 0) {
            if let active {
                // Landscape phones have no room to open it
                let isOpen = preferences.isBarOpen && height != .compact
                VStack(alignment: .leading, spacing: 12) {
                    PocketDayLine(active: active, resort: resort, isOpen: isOpen, canOpen: height != .compact,
                                  suggestion: PocketSuggestions.visit(today: today, resort: resort, atPark: atPark),
                                  draft: $draft)
                    if isOpen {
                        PocketDayDetail(active: active, resort: resort, suggestion: PocketSuggestions.visit(today: today, resort: resort, atPark: atPark),
                                        nextReservation: reservations.first { !$0.isCompleted && $0.date > .now && !UndoDeleteCenter.shared.isHidden($0) },
                                        draft: $draft)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Theme.navy)
                .environment(\.colorScheme, .dark)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Today's visit")
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: active)
        .pocketDraftSheet(item: $draft)
    }
}

/// The one line that's always there: where, how long, and either the value or Log Visit
private struct PocketDayLine: View {
    let active: PocketActiveDay
    let resort: ParkGroup
    let isOpen: Bool
    let canOpen: Bool
    let suggestion: PocketVisitDraft?
    @Binding var draft: PocketDraft?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Button {
                guard canOpen else { PocketRouter.shared.open(nil); return }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { PocketPreferences.shared.isBarOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "figure.walk").foregroundStyle(Theme.gold)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(active.start == nil && active.totals.entries == 0 ? "At \(active.park ?? resort.shortName)?" : active.park ?? resort.shortName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            if let elapsed = active.elapsedText(now: context.date) {
                                Text(elapsed).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    if !active.needsVisit {
                        PocketAmount(value: active.totals.value, whole: true)
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                    }
                    Image(systemName: canOpen ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("dayBar")
            .accessibilityHint(canOpen ? (isOpen ? "Hides the details" : "Shows today's value, spending and quick actions") : "Opens Passholder Tools")

            if active.needsVisit, let suggestion {
                Button("Log Visit") { draft = .visit(suggestion) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accentInk)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(Theme.gold, in: Capsule())
                    .contentShape(Rectangle().inset(by: -4))
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.white)
    }
}

private struct PocketDayDetail: View {
    let active: PocketActiveDay
    let resort: ParkGroup
    let suggestion: PocketVisitDraft?
    let nextReservation: DiningReservation?
    @Binding var draft: PocketDraft?

    var body: some View {
        let totals = active.totals
        let spot = ParkingService.shared.spot(for: resort)
        VStack(alignment: .leading, spacing: 12) {
            PocketGrid(minimum: 76) {
                PocketMetric(value: .amount(totals.value), label: "Visit value, est.", onDark: true)
                PocketMetric(value: .amount(totals.spent), label: "Spent", onDark: true)
                PocketMetric(value: .text("\(totals.rides)"), label: totals.rides == 1 ? "Ride" : "Rides", onDark: true)
            }
            if nextReservation != nil || spot != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let next = nextReservation {
                        Label("\(next.restaurantName), \(PocketRecords.formatted(next.date, .dateTime.hour().minute()))", systemImage: "fork.knife")
                    }
                    if let spot { Label("Parked: \(spot.title)", systemImage: "car.fill") }
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    action("Purchase", "cart.fill") { draft = .purchase(PocketPurchaseDraft(resort: resort)) }
                    if !active.needsVisit {
                        action("Another Visit", "ticket.fill") { draft = .visit(PocketVisitDraft(resort: resort, park: active.park)) }
                    } else if suggestion == nil {
                        action("Visit", "ticket.fill") { draft = .visit(PocketVisitDraft(resort: resort)) }
                    }
                    action("Ride", "figure.jumprope") { DeepLinkRouter.shared.open(.waitTimes) }
                    action("Discount", "percent") { PocketRouter.shared.open(.calculator) }
                    action("Reservation", "calendar.badge.plus") { draft = .reservation(resort: resort) }
                    action("Parking", "car.fill") { DeepLinkRouter.shared.open(.parking) }
                    action("All Tools", "square.grid.2x2.fill") { PocketRouter.shared.open(nil) }
                    action(active.needsVisit && active.start == nil ? "Not Today" : "End Visit", "xmark") {
                        PocketPreferences.shared.endVisit(at: resort.rawValue)
                    }
                }
            }
            .scrollClipDisabled()
        }
        .padding(.bottom, 6)
    }

    private func action(_ title: String, _ symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
