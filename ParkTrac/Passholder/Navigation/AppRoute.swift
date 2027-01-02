import SwiftUI

/// Every screen that can be pushed on Home, Savings or My Trips. One list, so a link works the
/// same from any of them and a deep link can go straight there.
enum AppRoute: Hashable {
    // Money
    case valueLines(SavingsQuery, ValuePart)
    /// What one pass, or everyone's, got back and from what
    case savingsBreakdown(SavingsQuery, title: String)
    case savingsCharts(SavingsQuery, title: String)
    case passes
    case pass(ParkGroup, holder: String)
    case closedPass(id: String)
    case activity(ActivityFilter)
    /// One saved record (`RecordKeys` key)
    case entry(String)
    case spending
    case howItWorks
    case admissionValue(ParkGroup)
    case offers
    case epicReservations
    case milestones
    /// Passholder Tools; nil = its main screen
    case tools(PocketTool?)
    case passYearRecap(passId: String)
    // Trips
    case myDay, tripPlanner, vacationCalendar, dining, bucketList, visitHistory, rideCounter, recaps, stats, badges, crowdCalendar
}

extension View {
    func appDestinations() -> some View {
        navigationDestination(for: AppRoute.self) { AppRouteView(route: $0) }
    }
}

struct AppRouteView: View {
    let route: AppRoute
    @Environment(AppState.self) private var appState

    var body: some View {
        switch route {
        case .valueLines(let query, let part): ValueLinesView(query: query, part: part)
        case .savingsBreakdown(let query, let title): SavingsBreakdownView(query: query, title: title)
        case .savingsCharts(let query, let title):    SavingsChartsView(query: query, title: title)
        case .passes:                          PassWalletView()
        case .pass(let resort, let holder):    PassDetailView(resort: resort, holder: holder)
        case .closedPass(let id):              ClosedPassView(passId: id)
        case .activity(let filter):            ActivityView(filter: filter)
        case .entry(let key):                  EntryDetailView(key: key)
        case .spending:                        SpendingView()
        case .howItWorks:                      HowValuesWorkView()
        case .admissionValue(let resort):      AdmissionValueView(resort: resort)
        case .offers:                          APOffersView()
        case .epicReservations:                EpicReservationsView()
        case .milestones:                      MilestonesView()
        case .tools(let tool):                 if let tool { tool.screen } else { PocketToolsView() }
        case .passYearRecap(let id):           PassYearRecapView(passId: id)
        case .myDay:                           DayPlannerView(embedded: true)
        case .tripPlanner:                     TripPlannerView()
        case .vacationCalendar:                VacationCalendarRoute()
        case .dining:                          MyDiningView()
        case .bucketList:                      BucketListView(embedded: true)
        case .visitHistory:                    VisitHistoryView()
        case .rideCounter:                     RideCounterView()
        case .recaps:                          DayRecapListView()
        case .stats:                           StatsView(embedded: true)
        case .badges:                          BadgesView()
        case .crowdCalendar:                   CrowdCalendarView(resort: appState.selectedResort)
        }
    }
}

/// The calendar needs a trip; without one, the planner is where you'd make it.
private struct VacationCalendarRoute: View {
    var body: some View {
        if let trip = TripService.shared.trip { VacationCalendarView(trip: trip) } else { TripPlannerView() }
    }
}
