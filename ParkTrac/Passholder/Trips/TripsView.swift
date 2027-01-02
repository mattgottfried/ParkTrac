import SwiftUI
import SwiftData

/// The My Trips tab: what's planned, what's booked, and everything you've already done.
struct TripsView: View {
    @Environment(AppState.self) private var appState
    @State private var showsCustomize = false

    var body: some View {
        @Bindable var router = DeepLinkRouter.shared
        let resort = appState.selectedResort
        NavigationStack(path: $router.tripsPath) {
            ScrollView {
                VStack(spacing: 16) {
                    TripHero(resort: resort)
                    NextUpCard(resort: resort)
                    TripCards()
                    group("Plan") {
                        row(.myDay, "My Day", "Today's plan, guests and return times", "list.bullet.clipboard.fill", Theme.accent, id: "openMyDay")
                        row(.tripPlanner, "Trip Planner", "Dates, resorts, checklist and pass prices", "airplane", Theme.upcoming)
                        if TripService.shared.trip != nil {
                            row(.vacationCalendar, "Vacation Calendar", "Each day of the trip", "calendar", .indigo)
                        }
                        row(.crowdCalendar, "Crowd Calendar", "Busy days and event nights", "person.3.fill", .orange)
                    }
                    group("Booked") {
                        row(.dining, "Dining", "Reservations, mobile orders and meals", "fork.knife", .orange, id: "openDining")
                        if resort == .universal {
                            row(.epicReservations, "Epic Universe Reservations", "Booked days and days to watch", "globe.americas.fill", .indigo)
                        }
                    }
                    group("Looking Back") {
                        row(.activity(ActivityFilter(resorts: [resort.rawValue])), "Activity", "Every visit, purchase, ride and stay", "clock.arrow.circlepath", Theme.teal, id: "openActivity")
                        row(.visitHistory, "Visit History", "Rides by day, with weather and photos", "ticket.fill", Theme.accent)
                        row(.rideCounter, "Ride Counter", "How many times you've ridden each", "sparkles", .purple)
                        row(.recaps, "Recaps", "Days and years to look back on and share", "star.fill", .pink)
                    }
                    group("Collect") {
                        row(.badges, "Badges", "Ride and resort challenges", "rosette", Theme.accent)
                        row(.stats, "Stats", "Ratings, top rides, wait accuracy, weather", "chart.bar.fill", Theme.teal, id: "openStats")
                    }
                    Button("Customize My Trips", systemImage: "slider.horizontal.3") { showsCustomize = true }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(TextButtonStyle())
                        .accessibilityIdentifier("customizeTrips")
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.section)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("My Trips")
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
        }
        .sheet(isPresented: $showsCustomize) {
            NavigationStack {
                CustomizeTripsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showsCustomize = false } } }
            }
        }
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(title)
            rows()
        }
        .buttonStyle(.plain)
        .cardStyle()
    }

    private func row(_ route: AppRoute, _ title: String, _ detail: String, _ symbol: String, _ tint: Color, id: String = "") -> some View {
        NavigationLink(value: route) { LinkRow(title: title, detail: detail, symbol: symbol, tint: tint) }
            .accessibilityIdentifier(id)
    }
}

/// The trip coming up, under way, or a nudge to add one.
private struct TripHero: View {
    let resort: ParkGroup

    var body: some View {
        if let trip = TripService.shared.trip, trip.resorts.contains(resort), let countdown = TripService.shared.countdownText {
            NavigationLink(value: AppRoute.tripPlanner) {
                HeroCard(eyebrow: (trip.startDate..<max(trip.endDate, trip.startDate.addingTimeInterval(1))).formatted(.interval.month().day()),
                         title: countdown,
                         pills: trip.checklist.isEmpty ? [] : [
                            HeroPill(value: "\(trip.checklist.filter(\.isDone).count)/\(trip.checklist.count)", label: "Checklist"),
                         ])
            }
            .buttonStyle(.plain)
        } else {
            EmptyStateCard(title: "No \(resort.tabName) trip planned", detail: "Add dates to see a countdown, a day-by-day calendar and a checklist.",
                           symbol: "airplane", action: (label: "Plan a Trip", run: { DeepLinkRouter.shared.tripsPath.append(.tripPlanner) }))
        }
    }
}
