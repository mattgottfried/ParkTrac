import SwiftUI

/// Something you can log. Raw values are saved (pinned actions) — don't rename.
enum LogAction: String, Codable, CaseIterable, Identifiable {
    case visit, dining, merchandise, parking, ride, hotel, experience, saving, expense

    var id: String { rawValue }

    var title: String {
        switch self {
        case .visit:       return "Park Visit"
        case .dining:      return "Dining"
        case .merchandise: return "Merchandise"
        case .parking:     return "Parking"
        case .ride:        return "Ride"
        case .hotel:       return "Hotel"
        case .experience:  return "Experience"
        case .saving:      return "Other Savings"
        case .expense:     return "Other Expense"
        }
    }

    var symbol: String {
        switch self {
        case .visit:       return "ticket.fill"
        case .dining:      return "fork.knife"
        case .merchandise: return "bag.fill"
        case .parking:     return "parkingsign"
        case .ride:        return "sparkles"
        case .hotel:       return "bed.double.fill"
        case .experience:  return "theatermasks.fill"
        case .saving:      return "gift.fill"
        case .expense:     return "creditcard.fill"
        }
    }

    var tint: Color {
        switch self {
        case .visit:       return Theme.accent
        case .dining:      return .orange
        case .merchandise: return .pink
        case .parking:     return Theme.upcoming
        case .ride:        return .purple
        case .hotel:       return .indigo
        case .experience:  return Theme.teal
        case .saving:      return Theme.gain
        case .expense:     return .gray
        }
    }

    /// The purchase form's category, for the actions that open it
    var category: String? {
        switch self {
        case .dining:      return SpendCategory.food
        case .merchandise: return SpendCategory.merchandise
        case .hotel:       return SpendCategory.hotel
        case .experience:  return SpendCategory.experience
        case .expense:     return SpendCategory.other
        case .visit, .parking, .ride, .saving: return nil
        }
    }

    init(category: String) {
        switch category {
        case SpendCategory.food:         self = .dining
        case SpendCategory.merchandise:  self = .merchandise
        case SpendCategory.parking:      self = .parking
        case SpendCategory.hotel:        self = .hotel
        case SpendCategory.experience, SpendCategory.specialEvent: self = .experience
        case SpendCategory.perk:         self = .saving
        default:                         self = .expense
        }
    }
}

/// A request to open Quick Log, or one of its forms directly.
struct LogRequest: Identifiable, Hashable {
    let id = UUID()
    /// nil = the Quick Log menu
    var action: LogAction?
    var prefill = LogPrefill()
}

/// The one place the log sheet is opened from, and where "saved" is shown afterwards.
/// Only touched from views and main-actor tasks.
@Observable
final class LogCenter {
    static let shared = LogCenter()

    /// `ContentView` presents Quick Log while this is set
    var request: LogRequest?

    struct Saved: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let detail: String
        /// "Log Another" opens this form again
        var again: LogAction?
    }

    private(set) var saved: Saved?
    @ObservationIgnored private var undoAction: (() throws -> Void)?
    @ObservationIgnored private var timeout: Task<Void, Never>?

    private init() {}

    func open(_ action: LogAction? = nil, prefill: LogPrefill = LogPrefill()) {
        request = LogRequest(action: action, prefill: prefill)
    }

    /// Call only once the save has succeeded.
    func didSave(_ title: String, detail: String, again: LogAction? = nil, undo: @escaping () throws -> Void) {
        undoAction = undo
        let detail = PersistenceController.storageMode == .inMemory ? "Kept for this session only — storage is unavailable" : detail
        withAnimation(.spring(duration: 0.35)) { saved = Saved(title: title, detail: detail, again: again) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AccessibilityNotification.Announcement("\(title). \(detail)").post()
        timeout?.cancel()
        timeout = Task { @MainActor [weak self] in
            // VoiceOver needs longer to reach the buttons
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 20 : 7))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    @MainActor
    func undo() {
        guard let action = undoAction else { return }
        dismiss()
        attemptUndo(action)
    }

    @MainActor
    private func attemptUndo(_ action: @escaping () throws -> Void) {
        do { try action() } catch {
            // The app-wide banner offers Try Again
            SaveFailureCenter.shared.report(
                SaveFailure("Your undo", error, hint: "The change is waiting to be saved.") { [self] in attemptUndo(action) },
                isWaitingToSave: true)
        }
    }

    func dismiss() {
        timeout?.cancel()
        undoAction = nil
        withAnimation(.easeOut(duration: 0.2)) { saved = nil }
    }
}
