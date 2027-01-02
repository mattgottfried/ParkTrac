import Foundation
import SwiftData
import UIKit

// MARK: - Booking apps

/// Opens My Disney Experience / the Universal Orlando app for booking.
///
/// Neither app documents a URL scheme (guessed ones didn't work on device) and their
/// websites don't hand off to the apps, so we run the user's own Shortcut
/// ("Open Disney App" / "Open Universal App") when enabled in Settings → Booking Apps —
/// an "Open App" shortcut always works — and otherwise open the website.
enum BookingApp: String {
    case disney, universal, seaworld

    static func `for`(_ resort: ParkGroup) -> BookingApp {
        switch resort {
        case .disney:         return .disney
        case .universal:      return .universal
        case .seaworld:       return .seaworld
        }
    }

    var appName: String {
        switch self {
        case .disney:         return "My Disney Experience"
        case .universal:      return "Universal Orlando"
        case .seaworld:       return "SeaWorld App"
        }
    }
    /// Button label, e.g. "Book in Disney App"
    var shortLabel: String {
        switch self {
        case .disney:         return "Disney App"
        case .universal:      return "Universal App"
        case .seaworld:       return "SeaWorld App"
        }
    }
    var shortcutName: String { "Open \(shortLabel)" }
    /// A button that says what will really open: the website, until the guest's own Shortcut is on (Settings)
    var openTitle: String {
        if UserDefaults.standard.bool(forKey: useShortcutKey) { return shortcutName }
        return shortcutName.replacingOccurrences(of: " App", with: " Website")
    }
    /// UserDefaults key for "use my Shortcut" (Settings → Booking Apps)
    var useShortcutKey: String { "bookingShortcut_\(rawValue)" }

    var websiteURL: URL {
        switch self {
        case .disney:         return URL(string: "https://disneyworld.disney.go.com/")!
        case .universal:      return URL(string: "https://www.universalorlando.com/")!
        case .seaworld:       return URL(string: "https://seaworld.com/orlando/")!
        }
    }

    var shortcutURL: URL? {
        let name = shortcutName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? shortcutName
        return URL(string: "shortcuts://run-shortcut?name=\(name)")
    }

    @MainActor
    func open() {
        if UserDefaults.standard.bool(forKey: useShortcutKey), let url = shortcutURL {
            UIApplication.shared.open(url)
        } else {
            UIApplication.shared.open(websiteURL)
        }
    }
}


// MARK: - Access passes (Disney DAS / Universal AAP)

/// The disability access pass a guest holds at a resort. Both programs set the return
/// time from the ride's current standby wait (rules in `returnDelayMinutes`), and both are
/// booked only in the resort's
/// own app — ThrillTrack opens that app and logs the result, it never books itself.
enum AccessPass {
    case das   // Disney Disability Access Service
    case aap   // Universal Attraction Assistance Pass
    case rap   // SeaWorld Ride Accessibility Program — a paper sheet filled in at the ride entrance

    var label: String {
        switch self {
        case .das: return "DAS"
        case .aap: return "AAP"
        case .rap: return "RAP"
        }
    }
    /// Where the return time comes from ("Book in Disney App"); RAP isn't booked in an app.
    var bookingApp: BookingApp {
        switch self {
        case .das: return .disney
        case .aap: return .universal
        case .rap: return .seaworld
        }
    }
    var bookingAppName: String { self == .das ? "Disney App" : self == .aap ? "Universal App" : "ride entrance" }
    var isBookedInApp: Bool { self != .rap }

    /// What a wait-drop alert adds. Mirrored in server/logic.ts — change both together.
    func alertSentence(postedWait: Int?) -> String {
        let phrase = returnPhrase(postedWait: postedWait)
        return isBookedInApp
            ? "Book your \(label) now to return \(phrase)."
            : "Take your RAP sheet to the ride entrance now to return \(phrase)."
    }

    /// The pass this user holds at `resort` (same UserDefaults keys AppState writes).
    static func held(at resort: ParkGroup) -> AccessPass? {
        let ud = UserDefaults.standard
        switch resort {
        case .disney:    return ud.bool(forKey: "hasDAS") ? .das : nil
        case .universal: return ud.bool(forKey: "hasAAP") ? .aap : nil
        case .seaworld:  return ud.bool(forKey: "hasRAP") ? .rap : nil
        }
    }

    /// Minutes from booking until you may return, from the posted standby wait.
    func returnDelayMinutes(postedWait: Int?) -> Int {
        let wait = max(0, postedWait ?? 0)
        switch self {
        case .aap:
            // Universal AAP: under 30 min posted → return immediately;
            // 30+ → posted wait minus 15 min
            return wait < 30 ? 0 : wait - 15
        case .das, .rap:
            // Disney DAS: return time = posted standby wait (confirmed)
            // SeaWorld RAP: "based on the current wait time", so the posted wait
            return wait
        }
    }

    /// Return time if booked now.
    func estimatedReturn(postedWait: Int?, from now: Date = .now) -> Date {
        now.addingTimeInterval(TimeInterval(returnDelayMinutes(postedWait: postedWait) * 60))
    }

    /// "right away" or "around 2:35 PM" — for alert and ride-card copy.
    func returnPhrase(postedWait: Int?) -> String {
        returnDelayMinutes(postedWait: postedWait) == 0
            ? "right away"
            : "around \(estimatedReturn(postedWait: postedWait).formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Logger

/// Single place that records a booked return time: My Day item, Live Activity, reminder.
/// Used by BookReturnTimeSheet, the ride sheet's "I Booked It", and the notification action.
/// Everything here throws when the record can't be saved, and then starts no countdown or reminder,
/// so callers only say "logged" once it is.
@MainActor
enum ReturnTimeLogger {
    /// - Parameters:
    ///   - isOpenEnded: DAS/AAP — usable any time after `returnStart` until park close.
    ///     Timed passes (Lightning Lane / Express Now) close at `returnEnd`.
    ///   - purchase: what it cost, saved together with the return so a retry can't log it twice.
    static func log(passLabel: String,
                    isOpenEnded: Bool,
                    rideId: String,
                    rideName: String,
                    parkName: String,
                    resort: String,
                    returnStart: Date,
                    returnEnd: Date,
                    purchase: PurchaseLog? = nil,
                    context: ModelContext) throws {
        let item = PlanItem(
            title: rideName,
            kind: isOpenEnded ? "aap" : "ll",
            rideId: rideId,
            parkName: parkName,
            resort: resort
        )
        item.llReturnStart = returnStart
        item.llReturnEnd = isOpenEnded ? .distantFuture : returnEnd
        let records: [(any PersistentModel)?] = [item, purchase]
        try context.insertAndSave(records.compactMap { $0 })

        let passId = "\(rideId)-\(Int(returnStart.timeIntervalSince1970))"
        if isOpenEnded {
            // Count down to when you can come back; after that it reads "valid until park close"
            LiveActivityManager.startReturnTime(
                passLabel: passLabel, rideName: rideName, parkName: parkName,
                returnEnd: returnStart > .now ? returnStart : nil, rideId: rideId, resortRaw: resort)
            Task {
                await NotificationService.shared.requestAuthorization()
                NotificationService.shared.scheduleReturnReady(
                    passId: passId, passLabel: passLabel, rideName: rideName, at: returnStart)
            }
        } else {
            LiveActivityManager.startReturnTime(
                passLabel: passLabel, rideName: rideName, parkName: parkName, returnEnd: returnEnd,
                returnStart: returnStart, rideId: rideId, resortRaw: resort)
            Task {
                await NotificationService.shared.requestAuthorization()
                NotificationService.shared.scheduleLLReminder(
                    passId: passId, passLabel: passLabel, rideName: rideName, returnEnd: returnEnd)
            }
        }
    }

    /// Lightning Lane Multi Pass booked at the return window ThrillTrack saw (ride card /
    /// notification action). Also stops that ride's watch — the user has their booking.
    static func logLightningLaneNow(rideId: String, rideName: String, parkName: String,
                                    returnStart: Date, returnEnd: Date?,
                                    resort: ParkGroup = .disney, passLabel: String = "Lightning Lane",
                                    purchase: PurchaseLog? = nil, context: ModelContext) throws {
        try log(passLabel: passLabel, isOpenEnded: false, rideId: rideId, rideName: rideName,
            parkName: parkName, resort: resort.rawValue, returnStart: returnStart,
            returnEnd: returnEnd ?? returnStart.addingTimeInterval(3600), purchase: purchase, context: context)
        LightningLaneWatchService.shared.remove(rideId: rideId)
    }

    /// DAS/AAP booked right now at the posted wait (ride sheet button / notification action).
    static func logAccessPassNow(_ pass: AccessPass, rideId: String, rideName: String, parkName: String,
                                 resort: ParkGroup, postedWait: Int?, context: ModelContext) throws -> Date {
        let returnStart = pass.estimatedReturn(postedWait: postedWait)
        try log(passLabel: pass.label, isOpenEnded: true, rideId: rideId, rideName: rideName,
            parkName: parkName, resort: resort.rawValue, returnStart: returnStart,
            returnEnd: .distantFuture, context: context)
        return returnStart
    }

    /// Marking a DAS/AAP return "used" means you were called back and actually rode it — unlike
    /// a Lightning Lane return (still just a window you might not use), there's no standby wait
    /// to record since DAS/AAP skip it, so this logs the same `RideLog` a manual "Rode It!"
    /// would, with no wait times. Called from both "mark done" entry points (My Day's checkbox,
    /// the Live Activity "Used It" button) so a guest's ride count/badges/milestones reflect
    /// rides they actually used their pass on, not just ones they booked.
    /// If it can't be saved, the return is open again and no ride is logged.
    @MainActor
    static func markAccessPassUsed(_ item: PlanItem, context: ModelContext) throws {
        let rideId = item.kind == "aap" ? item.rideId : nil
        let logs = rideId.map {
            [RideLog(rideId: $0, rideName: item.title, parkId: "", parkName: item.parkName,
                     resort: item.resort, riddenAt: .now)]
        } ?? []
        let wasDone = item.isDone
        do {
            try context.insertAndSave(logs) { item.isDone = true }   // one save: both or neither
        } catch {
            // Older iOS versions take the new ride out in a rollback but leave the return ticked
            item.isDone = wasDone
            throw error
        }
        guard let rideId else { return }
        RideMilestoneService.checkMilestones(rideId: rideId, rideName: item.title, resort: item.resort, context: context)
    }
}
