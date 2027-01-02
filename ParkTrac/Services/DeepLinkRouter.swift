import Foundation
import UIKit
import UserNotifications

// MARK: - Deep Links

/// App destinations reachable from `thrilltrack://` URLs (Live Activities, Shortcuts),
/// notification taps, and the in-app banners.
///
/// URL forms: `thrilltrack://waittimes`, `thrilltrack://ride/<rideId>`,
/// `thrilltrack://timer`, `thrilltrack://plan`, `thrilltrack://dining`, `thrilltrack://settings`,
/// `thrilltrack://bucketlist`, `thrilltrack://meal/<MealReminder key>`, `thrilltrack://parking`, `thrilltrack://planner`,
/// `thrilltrack://home`, `thrilltrack://savings`, `thrilltrack://passes`, `thrilltrack://activity`,
/// `thrilltrack://log`, `thrilltrack://log/<LogAction>` (`visit`, `dining`, `parking`, …),
/// `thrilltrack://tools`, `thrilltrack://tools/<PocketTool>` (e.g. `tools/calendar`)
enum DeepLink: Equatable {
    case waitTimes
    case ride(id: String)
    /// The ride currently being timed (`AppState.activeTimerRideId`)
    case activeTimer
    case plan
    case dining
    case settings
    case bucketList
    /// The Bucket List, asking about one meal (`MealReminder.Ask.id`), in that restaurant's resort
    case rateMeal(key: String)
    /// Save / find the car (sheet over whatever tab is showing)
    case parking
    /// Smart Planner (My Day), optionally with `DeepLinkRouter.plannerRequest` from Siri
    case planner
    /// The first screen, which is the map (links made before the Home tab went away)
    case home
    case savings
    case passes
    case activity
    /// Quick Log, or straight to one of its forms
    case log(LogAction?)
    /// Passholder Tools (sheet over whatever tab is showing); nil = its main screen
    case tools(PocketTool?)

    static let scheme = "thrilltrack"

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host?.lowercased() {
        case "waittimes": self = .waitTimes
        case "ride":
            guard let id = parts.first, !id.isEmpty else { self = .waitTimes; return }
            self = .ride(id: id)
        case "timer":     self = .activeTimer
        case "plan":      self = .plan
        case "dining":    self = .dining
        case "settings":  self = .settings
        case "bucketlist": self = .bucketList
        case "meal":      self = parts.first.map { .rateMeal(key: $0) } ?? .bucketList
        case "parking":   self = .parking
        case "planner":   self = .planner
        case "home":      self = .home
        case "savings":   self = .savings
        case "passes":    self = .passes
        case "activity":  self = .activity
        case "log":       self = .log(parts.first.flatMap { LogAction(rawValue: $0.lowercased()) })
        case "tools":     self = .tools(parts.first.flatMap { PocketTool(rawValue: $0.lowercased()) })
        default:          return nil
        }
    }

    var url: URL {
        switch self {
        case .waitTimes:       return URL(string: "\(Self.scheme)://waittimes")!
        case .ride(let id):
            let safe = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
            return URL(string: "\(Self.scheme)://ride/\(safe)")!
        case .activeTimer:     return URL(string: "\(Self.scheme)://timer")!
        case .plan:            return URL(string: "\(Self.scheme)://plan")!
        case .dining:          return URL(string: "\(Self.scheme)://dining")!
        case .settings:        return URL(string: "\(Self.scheme)://settings")!
        case .bucketList:      return URL(string: "\(Self.scheme)://bucketlist")!
        case .rateMeal(let key):
            let safe = key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            return URL(string: "\(Self.scheme)://meal/\(safe)")!
        case .parking:         return URL(string: "\(Self.scheme)://parking")!
        case .planner:         return URL(string: "\(Self.scheme)://planner")!
        case .home:            return URL(string: "\(Self.scheme)://home")!
        case .savings:         return URL(string: "\(Self.scheme)://savings")!
        case .passes:          return URL(string: "\(Self.scheme)://passes")!
        case .activity:        return URL(string: "\(Self.scheme)://activity")!
        case .log(let action): return URL(string: "\(Self.scheme)://log" + (action.map { "/\($0.rawValue)" } ?? ""))!
        case .tools(let tool): return URL(string: "\(Self.scheme)://tools\(tool.map { "/\($0.rawValue)" } ?? "")")!
        }
    }

    /// Key under which notifications carry their link in `userInfo`.
    static let userInfoKey = "deepLink"
}

// MARK: - Router

/// Single inbox for navigation requests. `ContentView` consumes `pending` (switching tabs);
/// destination views consume their own follow-ups (`pendingRideId`, `showSmartPlanner`). It also
/// holds the open tab and each tab's pushed screens, so a tab keeps its place and a link can
/// open a screen inside one.
@Observable
final class DeepLinkRouter {
    static let shared = DeepLinkRouter()

    /// Set by anyone who wants to navigate; cleared by ContentView once handled.
    var pending: DeepLink?
    /// Ride sheet ParkMapView should open once that ride is loaded.
    var pendingRideId: String?
    var tab: AppTab = .parks
    var bucketPath: [AppRoute] = []
    var savingsPath: [AppRoute] = []
    var tripsPath: [AppRoute] = []
    /// ContentView presents Settings while true
    var showSettings = false
    /// ContentView presents the parking sheet while true
    var showParking = false
    /// DayPlannerView presents the Smart Planner while true
    var showSmartPlanner = false
    /// "Plan my day…" text from Siri, handed to the Smart Planner once
    var plannerRequest: String?
    /// The meal the Bucket List should ask about once it's loaded
    var rateMeal: String?
    /// Bumped when the Wait Times tab is tapped while already selected.
    var waitTimesReselectCount = 0

    private init() {}

    func open(_ link: DeepLink) { pending = link }

    /// Push a screen on the tab that's showing
    func push(_ route: AppRoute) {
        switch tab {
        case .bucketList:             bucketPath.append(route)
        case .trips:                  tripsPath.append(route)
        case .savings:                savingsPath.append(route)
        case .parks, .log:            show(route, in: .savings)
        }
    }

    /// Switch to a tab with just this screen open on it
    func show(_ route: AppRoute?, in tab: AppTab) {
        self.tab = tab
        let path = route.map { [$0] } ?? []
        switch tab {
        case .bucketList:  bucketPath = path
        case .savings:     savingsPath = path
        case .trips:       tripsPath = path
        case .parks, .log: break
        }
    }

    /// Goes to another resort's area. Screens open on a tab belong to the one you're leaving.
    func enter(_ resort: ParkGroup, appState: AppState) {
        guard appState.selectedResort != resort else { return }
        bucketPath = []
        savingsPath = []
        tripsPath = []
        appState.selectedResort = resort
    }

    @discardableResult
    func open(url: URL) -> Bool {
        guard let link = DeepLink(url: url) else { return false }
        pending = link
        return true
    }
}

// MARK: - Home Screen quick actions

/// Long-press the app icon. Each item's type (Info.plist `UIApplicationShortcutItems`) is a
/// deep-link host, so quick actions go through the same router as URLs.
enum QuickActions {
    static func link(for type: String) -> DeepLink? {
        URL(string: "\(DeepLink.scheme)://\(type)").flatMap(DeepLink.init(url:))
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard let link = link(for: item.type) else { return false }
        DeepLinkRouter.shared.open(link)
        return true
    }
}

/// Only here to receive quick actions while the app is running (cold launches arrive in
/// `AppDelegate.application(_:configurationForConnecting:options:)`). SwiftUI still owns the window.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(QuickActions.handle(shortcutItem))
    }
}

// MARK: - Notification Delegate

/// Routes notification taps into the router and lets alerts show while the app is open
/// (ride-wait alerts fire from the foreground refresh, so without this they were silent).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // A push from the alert server while we're open: pull its state so we don't alert again
        if notification.request.trigger is UNPushNotificationTrigger {
            await InstantAlertsService.shared.sync()
        }
        return [.banner, .list, .sound]
    }

    /// Buttons on wait-drop alerts for DAS / AAP holders. Registered at launch.
    static func registerCategories() {
        let openUniversal = UNNotificationAction(
            identifier: NotificationKeys.openBookingAppAction,
            title: "Book in Universal App", options: [.foreground])
        let openDisney = UNNotificationAction(
            identifier: NotificationKeys.openBookingAppAction,
            title: "Book in Disney App", options: [.foreground])
        // Runs in the background — logs without opening ThrillTrack
        let logged = UNNotificationAction(
            identifier: NotificationKeys.loggedReturnAction,
            title: "I Booked It — Log Return", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: NotificationKeys.aapWaitCategory,
                                   actions: [openUniversal, logged], intentIdentifiers: []),
            UNNotificationCategory(identifier: NotificationKeys.dasWaitCategory,
                                   actions: [openDisney, logged], intentIdentifiers: []),
            // SeaWorld's RAP time comes from the ride entrance, so there's no app to open
            UNNotificationCategory(identifier: NotificationKeys.rapWaitCategory,
                                   actions: [UNNotificationAction(
                                       identifier: NotificationKeys.loggedReturnAction,
                                       title: "I Got a Time — Log Return", options: [])],
                                   intentIdentifiers: []),
            UNNotificationCategory(identifier: NotificationKeys.llWatchCategory,
                                   actions: [openDisney, UNNotificationAction(
                                       identifier: NotificationKeys.loggedLightningLaneAction,
                                       title: "I Booked It — Log Return", options: [])],
                                   intentIdentifiers: []),
        ])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case NotificationKeys.openBookingAppAction:
            guard let raw = info[NotificationKeys.resort] as? String,
                  let resort = ParkGroup(rawValue: raw) else { return }
            // Pull values out first: `info` isn't Sendable, so don't capture it below
            let rideLink = (info[DeepLink.userInfoKey] as? String).flatMap(URL.init(string:))
            await MainActor.run {
                // Land on the ride when they come back, then hand off to the resort's app
                if let rideLink { _ = DeepLinkRouter.shared.open(url: rideLink) }
                BookingApp.for(resort).open()
            }

        case NotificationKeys.loggedReturnAction:
            guard let pass = Self.accessPass(from: info),
                  let resortRaw = info[NotificationKeys.resort] as? String,
                  let resort = ParkGroup(rawValue: resortRaw),
                  let rideId = info[NotificationKeys.rideId] as? String,
                  let rideName = info[NotificationKeys.rideName] as? String else { return }
            let parkName = info[NotificationKeys.parkName] as? String ?? ""
            let postedWait = info[NotificationKeys.postedWait] as? Int
            await MainActor.run {
                do {
                    let returnStart = try ReturnTimeLogger.logAccessPassNow(
                        pass, rideId: rideId, rideName: rideName, parkName: parkName,
                        resort: resort, postedWait: postedWait,
                        context: PersistenceController.container.mainContext)
                    NotificationService.shared.confirmAccessPassLogged(
                        passLabel: pass.label, rideName: rideName, returnStart: returnStart)
                } catch {
                    NotificationService.shared.notifyNotSaved(
                        "Your \(rideName) return wasn't logged", error, link: .ride(id: rideId))
                }
            }

        case NotificationKeys.loggedLightningLaneAction:
            guard let rideId = info[NotificationKeys.rideId] as? String,
                  let rideName = info[NotificationKeys.rideName] as? String,
                  let startTS = info[NotificationKeys.returnStart] as? Double else { return }
            let parkName = info[NotificationKeys.parkName] as? String ?? ""
            let returnStart = Date(timeIntervalSince1970: startTS)
            let returnEnd = (info[NotificationKeys.returnEnd] as? Double).map(Date.init(timeIntervalSince1970:))
            let resort = (info[NotificationKeys.resort] as? String).flatMap(ParkGroup.init(rawValue:)) ?? .disney
            let passLabel = info[NotificationKeys.passLabel] as? String ?? "Lightning Lane"
            await MainActor.run {
                do {
                    try ReturnTimeLogger.logLightningLaneNow(
                        rideId: rideId, rideName: rideName, parkName: parkName,
                        returnStart: returnStart, returnEnd: returnEnd,
                        resort: resort, passLabel: passLabel,
                        context: PersistenceController.container.mainContext)
                    NotificationService.shared.confirmAccessPassLogged(
                        passLabel: passLabel, rideName: rideName, returnStart: returnStart,
                        isOpenEnded: false)
                } catch {
                    NotificationService.shared.notifyNotSaved(
                        "Your \(rideName) return wasn't logged", error, link: .ride(id: rideId))
                }
            }

        default:
            guard let raw = info[DeepLink.userInfoKey] as? String,
                  let url = URL(string: raw) else { return }
            await MainActor.run { _ = DeepLinkRouter.shared.open(url: url) }
        }
    }

    private static func accessPass(from info: [AnyHashable: Any]) -> AccessPass? {
        guard let raw = info[NotificationKeys.resort] as? String,
              let resort = ParkGroup(rawValue: raw) else { return nil }
        if let held = AccessPass.held(at: resort) { return held }
        switch resort {
        case .disney:    return .das
        case .universal: return .aap
        case .seaworld:  return .rap
        }
    }
}
