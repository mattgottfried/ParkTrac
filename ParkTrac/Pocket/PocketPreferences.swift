import Foundation
import Observation

// MARK: - Layout

/// A block of the Passholder Tools screen. Raw values are saved on the phone — don't rename them.
enum PocketSection: String, Codable, CaseIterable, Identifiable {
    case today, passes, quickLog, nearby, calendar, records, planning, benefits

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today:    return "Today"
        case .passes:   return "Pass Wallet"
        case .quickLog: return "Log Again"
        case .nearby:   return "Discounts Near Me"
        case .calendar: return "This Month"
        case .records:  return "Records"
        case .planning: return "Planning"
        case .benefits: return "Benefits"
        }
    }
}

/// Which blocks show, and in what order. Every tool stays reachable from All Tools in any preset.
enum PocketPreset: String, Codable, CaseIterable, Identifiable {
    case passholder, inThePark, planning, minimal, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .passholder: return "Passholder"
        case .inThePark:  return "In the Park"
        case .planning:   return "Planning"
        case .minimal:    return "Minimal"
        case .custom:     return "Custom"
        }
    }

    var detail: String {
        switch self {
        case .passholder: return "Passes, savings and records first"
        case .inThePark:  return "Today, fast logging and discounts nearby"
        case .planning:   return "Dates, blockouts and the months ahead"
        case .minimal:    return "Just today and fast logging"
        case .custom:     return "Pick the blocks and their order"
        }
    }

    var symbol: String {
        switch self {
        case .passholder: return "creditcard.fill"
        case .inThePark:  return "figure.walk"
        case .planning:   return "calendar"
        case .minimal:    return "circle.grid.2x1.fill"
        case .custom:     return "slider.horizontal.3"
        }
    }

    /// nil for Custom, which uses the saved list
    var sections: [PocketSection]? {
        switch self {
        case .passholder: return [.today, .passes, .quickLog, .calendar, .records, .benefits]
        case .inThePark:  return [.today, .quickLog, .nearby, .passes]
        case .planning:   return [.planning, .calendar, .passes, .benefits]
        case .minimal:    return [.today, .quickLog]
        case .custom:     return nil
        }
    }

    static func suggested(hasPass: Bool) -> PocketPreset { hasPass ? .passholder : .inThePark }
}

struct PocketLayout: Codable, Equatable {
    /// nil until you choose one: then it follows whether you have a pass
    var preset: PocketPreset? = nil
    var custom: [PocketSection] = PocketPreset.passholder.sections ?? []

    func sections(hasPass: Bool) -> [PocketSection] {
        (preset ?? .suggested(hasPass: hasPass)).sections ?? custom
    }

    /// Turning a block on or off, or moving one, always makes the layout Custom, starting from
    /// what was showing.
    mutating func customize(hasPass: Bool, _ change: (inout [PocketSection]) -> Void) {
        var sections = sections(hasPass: hasPass)
        change(&sections)
        custom = sections
        preset = .custom
    }

    /// Unknown blocks or presets (from a newer version) are dropped instead of losing the layout
    static func decode(_ data: Data?) -> PocketLayout {
        struct Raw: Decodable { var preset: String?; var custom: [String]? }
        guard let data, let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return PocketLayout() }
        var layout = PocketLayout()
        layout.preset = raw.preset.flatMap(PocketPreset.init(rawValue:))
        if let custom = raw.custom { layout.custom = custom.compactMap(PocketSection.init(rawValue:)) }
        return layout
    }
}

// MARK: - Preferences

/// Display choices for the passholder tools. Kept on this phone: one person may want amounts hidden
/// while the other doesn't.
@Observable
final class PocketPreferences {
    static let shared = PocketPreferences()

    enum Key {
        static let layout = "pocketLayout"
        static let hidesAmounts = "pocketHidesAmounts"
        static let highContrast = "pocketHighContrast"
        static let showsBar = "pocketShowsBar"
        static let setupDone = "pocketSetupDone"
        static let arrivals = "pocketArrivals"
        static let ends = "pocketEnds"
        static let barOpen = "pocketBarOpen"
        static let passColors = "pocketPassColors"
    }

    var layout: PocketLayout { didSet { store.set(try? JSONEncoder().encode(layout), forKey: Key.layout) } }
    /// Replaces every amount on these screens, for VoiceOver too
    var hidesAmounts: Bool { didSet { store.set(hidesAmounts, forKey: Key.hidesAmounts) } }
    /// Stronger text and edges for reading in the sun
    var highContrast: Bool { didSet { store.set(highContrast, forKey: Key.highContrast) } }
    var showsBar: Bool { didSet { store.set(showsBar, forKey: Key.showsBar) } }
    var isBarOpen: Bool { didSet { store.set(isBarOpen, forKey: Key.barOpen) } }
    /// Setup was finished or skipped
    var setupDone: Bool { didSet { store.set(setupDone, forKey: Key.setupDone) } }
    /// "I'm Here" and "End Visit" by resort, for the day bar. Only today's count.
    private(set) var arrivals: [String: Date] { didSet { store.set(arrivals, forKey: Key.arrivals) } }
    private(set) var ends: [String: Date] { didSet { store.set(ends, forKey: Key.ends) } }
    /// Wallet card color by card id; absent = the resort's own
    var passColors: [String: String] { didSet { store.set(passColors, forKey: Key.passColors) } }

    @ObservationIgnored private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        layout = PocketLayout.decode(store.data(forKey: Key.layout))
        hidesAmounts = store.bool(forKey: Key.hidesAmounts)
        highContrast = store.bool(forKey: Key.highContrast)
        showsBar = store.object(forKey: Key.showsBar) as? Bool ?? true
        isBarOpen = store.bool(forKey: Key.barOpen)
        setupDone = store.bool(forKey: Key.setupDone)
        arrivals = store.dictionary(forKey: Key.arrivals) as? [String: Date] ?? [:]
        ends = store.dictionary(forKey: Key.ends) as? [String: Date] ?? [:]
        passColors = store.dictionary(forKey: Key.passColors) as? [String: String] ?? [:]
    }

    func arrive(at resort: String, now: Date = .now) {
        ends[resort] = nil
        arrivals[resort] = now
    }

    /// Hides the day bar for the rest of the day at this resort
    func endVisit(at resort: String, now: Date = .now) {
        arrivals[resort] = nil
        ends[resort] = now
    }
}
