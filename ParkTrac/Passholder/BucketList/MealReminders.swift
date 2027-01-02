import Foundation
import SwiftData
import UserNotifications

/// What you said "no" to, and the phone notifications. The answers are in iCloud's key-value store,
/// so neither phone asks again about a meal one of them answered.
@MainActor @Observable
final class MealReminders {
    static let shared = MealReminders()
    /// Settings: notifications only. The card on the Bucket List always asks.
    nonisolated static let enabledKey = "mealReminders"
    private static let dismissedKey = "dismissedMeals"
    /// Notification ids: this and the meal's key
    private static let prefix = "ate-"

    private(set) var dismissed: Set<String>
    @ObservationIgnored private let cloud = NSUbiquitousKeyValueStore.default
    @ObservationIgnored private let defaults = UserDefaults.standard
    /// When each meal's notification was first set for, so looking again doesn't put it off or send a second one
    private static let plannedKey = "plannedMealReminders"
    @ObservationIgnored private var syncCount = 0

    private init() {
        dismissed = Set(cloud.array(forKey: Self.dismissedKey) as? [String] ?? [])
            .union(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { _ in
            MainActor.assumeIsolated { MealReminders.shared.readCloud() }
        }
    }

    private func readCloud() {
        let all = dismissed.union(cloud.array(forKey: Self.dismissedKey) as? [String] ?? [])
        let kept = MealReminder.prune(all, now: .now, timeZone: ParkGroup.orlando)
        // Both phones answered before hearing from each other: the last one replaced the other's
        if !kept.isSubset(of: cloud.array(forKey: Self.dismissedKey) as? [String] ?? []) { cloud.set(kept.sorted(), forKey: Self.dismissedKey) }
        guard kept != dismissed else { return }
        dismissed = kept
        defaults.set(kept.sorted(), forKey: Self.dismissedKey)
        let center = UNUserNotificationCenter.current(), ids = kept.map { Self.prefix + $0 }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func dismiss(_ ask: MealReminder.Ask) {
        dismissed = MealReminder.prune(dismissed, now: .now, timeZone: ParkGroup.orlando).union([ask.id])
        let list = dismissed.sorted()
        defaults.set(list, forKey: Self.dismissedKey)
        cloud.set(list, forKey: Self.dismissedKey)
        clearNotification(ask)
    }

    func clearNotification(_ ask: MealReminder.Ask) {
        let center = UNUserNotificationCenter.current(), ids = [Self.prefix + ask.id]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    // MARK: Notifications

    /// Asked when you save a reservation or a meal, not before: that's when it makes sense
    func askPermission() {
        #if DEBUG
        guard DemoData.requested == nil else { return }
        #endif
        guard isEnabled else { return }
        Task { await NotificationService.shared.requestAuthorization() }
    }

    private var isEnabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }

    /// Makes the phone's waiting notifications match what's saved. Run when the app opens and when
    /// you leave it, which is after anything you could have changed.
    func sync(context: ModelContext, now: Date = .now) {
        Task { await update(context: context, now: now) }
    }

    /// For Siri and Shortcuts, which save with the app closed: wait for this before finishing.
    func update(context: ModelContext, now: Date = .now) async {
        syncCount += 1
        let run = syncCount
        var wanted: [(ask: MealReminder.Ask, at: Date)] = []
        if isEnabled {
            // Couldn't read? Then what's waiting stays.
            guard let asks = try? Self.upcoming(context, dismissed: dismissed, now: now) else { return }
            let before = defaults.dictionary(forKey: Self.plannedKey) as? [String: Double] ?? [:]
            var planned: [String: Double] = [:]
            for ask in asks {
                // A reservation you move is a new time
                let key = "\(ask.id)|\(Int(ask.meal.over.timeIntervalSince1970))"
                guard let at = before[key].map(Date.init(timeIntervalSince1970:)) ?? MealReminder.notifyAt(ask.meal, now: now, timeZone: ParkGroup.orlando)
                else { continue }
                planned[key] = at.timeIntervalSince1970
                if at > now { wanted.append((ask, at)) }
            }
            defaults.set(planned, forKey: Self.plannedKey)
        }
        let center = UNUserNotificationCenter.current()
        // iOS keeps 64 for the whole app: the soonest few are plenty
        let requests = wanted.sorted { $0.at < $1.at }.prefix(10).map { Self.request($0.ask, at: $0.at, now: now) }
        let ids = Set(requests.map(\.identifier))
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !ids.contains($0) }
        guard run == syncCount else { return }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for request in requests where run == syncCount { try? await center.add(request) }
    }

    private static func request(_ ask: MealReminder.Ask, at date: Date, now: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "How was \(ask.place.name)?"
        content.body = "Rate it and tick it off your Bucket List."
        content.sound = .default
        content.threadIdentifier = "meals"
        content.userInfo = [DeepLink.userInfoKey: DeepLink.rateMeal(key: ask.id).url.absoluteString]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSince(now)), repeats: false)
        return UNNotificationRequest(identifier: prefix + ask.id, content: content, trigger: trigger)
    }

    private static func upcoming(_ context: ModelContext, dismissed: Set<String>, now: Date) throws -> [MealReminder.Ask] {
        let oldest = now.addingTimeInterval(-Double(MealReminder.days) * 86_400), food = SpendCategory.food
        let reservations = try context.fetch(FetchDescriptor<DiningReservation>(predicate: #Predicate { $0.date > oldest }))
        let purchases = try context.fetch(FetchDescriptor<PurchaseLog>(predicate: #Predicate { $0.date > oldest && $0.category == food && !$0.isRefund }))
        let meals = meals(reservations, purchases)
        guard !meals.isEmpty else { return [] }
        return MealReminder.everyMeal(meals, places: try context.fetch(FetchDescriptor<BucketRestaurant>()).map(MealReminder.Place.init), dismissed: dismissed,
                                      now: now, timeZone: ParkGroup.orlando)
    }

    // MARK: Reading what's saved

    private static var oldest: Date { .now.addingTimeInterval(-Double(MealReminder.days) * 86_400) }

    static func reservations(at resort: ParkGroup) -> FetchDescriptor<DiningReservation> {
        let raw = resort.rawValue, oldest = oldest
        return FetchDescriptor(predicate: #Predicate { $0.resort == raw && $0.date > oldest })
    }

    static func purchases(at resort: ParkGroup) -> FetchDescriptor<PurchaseLog> {
        let raw = resort.rawValue, oldest = oldest, food = SpendCategory.food
        return FetchDescriptor(predicate: #Predicate { $0.resort == raw && $0.date > oldest && $0.category == food })
    }

    static func meals(_ reservations: [DiningReservation], _ purchases: [PurchaseLog]) -> [MealReminder.Meal] {
        let hidden = UndoDeleteCenter.shared
        let booked = reservations.filter { !hidden.isHidden($0) }.map {
            MealReminder.reservation($0.restaurantName, resort: $0.resort, date: $0.date, isMobileOrder: $0.isMobileOrder,
                                     pickupEnd: $0.pickupWindowEnd, isCompleted: $0.isCompleted)
        }
        let bought = purchases.filter { !$0.isRefund && !hidden.isHidden($0) }.map {
            MealReminder.purchase($0.note, park: $0.park, resort: $0.resort, date: $0.date)
        }
        return booked + bought
    }
}

extension MealReminder.Place {
    init(_ restaurant: BucketRestaurant) {
        self.init(id: restaurant.id, name: restaurant.name, park: restaurant.park, resort: restaurant.resort,
                  isDone: restaurant.isVisited || restaurant.isClosed || !restaurant.countsTowardList)
    }
}
