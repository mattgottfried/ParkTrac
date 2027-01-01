import Foundation
import SwiftUI

/// How the passholder screens are set up. Things about your passes (how admission is valued,
/// favorite places) go through iCloud so both phones agree; layout stays on this phone.
@Observable
final class PassholderPrefs {
    static let shared = PassholderPrefs()

    @ObservationIgnored private let cloud = NSUbiquitousKeyValueStore.default
    @ObservationIgnored private let local: UserDefaults

    private enum Key {
        static let admission = "admissionPreferences"
        static let favorites = "favoritePlaces"
        static let home = "homeLayout"
        static let pinned = "pinnedLogActions"
        static let confirm = "discountsConfirmedByDefault"
        static let holders = "lastVisitHolders"
        static let seenMilestones = "seenMilestones"
    }

    init(local: UserDefaults = .standard) {
        self.local = local
        admission = Self.decode(cloud.data(forKey: Key.admission) ?? local.data(forKey: Key.admission)) ?? [:]
        favorites = (cloud.array(forKey: Key.favorites) ?? local.array(forKey: Key.favorites)) as? [String] ?? []
        home = local.data(forKey: Key.home).map(HomeLayout.decode) ?? HomeLayout()
        pinned = (local.stringArray(forKey: Key.pinned) ?? []).compactMap(LogAction.init(rawValue:))
        confirmsDiscounts = local.bool(forKey: Key.confirm)
        lastHolders = local.dictionary(forKey: Key.holders) as? [String: [String]] ?? [:]
        seenMilestones = Set(local.stringArray(forKey: Key.seenMilestones) ?? [])
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: cloud, queue: .main) { [weak self] _ in self?.reloadFromCloud() }
    }

    // MARK: iCloud

    /// How new visits value admission, by resort raw value
    private(set) var admission: [String: AdmissionPreference]
    /// Pinned restaurants and shops (`PlaceKey` text)
    private(set) var favorites: [String]

    func admissionPreference(for resort: ParkGroup) -> AdmissionPreference {
        admission[resort.rawValue] ?? AdmissionPreference()
    }

    func setAdmissionPreference(_ value: AdmissionPreference, for resort: ParkGroup) {
        admission[resort.rawValue] = value
        guard let data = try? JSONEncoder().encode(admission) else { return }
        cloud.set(data, forKey: Key.admission)
        local.set(data, forKey: Key.admission)
    }

    func isFavorite(_ place: PlaceKey) -> Bool { favorites.contains(place.text) }

    func toggleFavorite(_ place: PlaceKey) {
        if let index = favorites.firstIndex(of: place.text) { favorites.remove(at: index) } else { favorites.insert(place.text, at: 0) }
        cloud.set(favorites, forKey: Key.favorites)
        local.set(favorites, forKey: Key.favorites)
    }

    func favorites(resort: String, category: String) -> [PlaceKey] {
        favorites.compactMap(PlaceKey.init(text:)).filter { $0.resort == resort && $0.category == category }
    }

    private func reloadFromCloud() {
        if let value: [String: AdmissionPreference] = Self.decode(cloud.data(forKey: Key.admission)), value != admission { admission = value }
        if let value = cloud.array(forKey: Key.favorites) as? [String], value != favorites { favorites = value }
    }

    // MARK: This phone

    var home: HomeLayout {
        didSet { if home != oldValue { local.set(home.encoded(), forKey: Key.home) } }
    }

    /// Quick Log actions moved to the front, in order
    private(set) var pinned: [LogAction]
    func togglePin(_ action: LogAction) {
        if let index = pinned.firstIndex(of: action) { pinned.remove(at: index) } else { pinned.append(action) }
        local.set(pinned.map(\.rawValue), forKey: Key.pinned)
    }
    var orderedActions: [LogAction] { pinned + LogAction.allCases.filter { !pinned.contains($0) } }

    /// Remembers whether you check discounts against the receipt
    var confirmsDiscounts: Bool {
        didSet { if confirmsDiscounts != oldValue { local.set(confirmsDiscounts, forKey: Key.confirm) } }
    }

    /// Who came last time, by resort raw value
    private(set) var lastHolders: [String: [String]]
    func setLastHolders(_ holders: [String], for resort: ParkGroup) {
        guard lastHolders[resort.rawValue] != holders else { return }
        lastHolders[resort.rawValue] = holders
        local.set(lastHolders, forKey: Key.holders)
    }

    private(set) var seenMilestones: Set<String>
    func markMilestonesSeen(_ ids: some Sequence<String>) {
        let new = seenMilestones.union(ids)
        guard new != seenMilestones else { return }
        seenMilestones = new
        local.set(new.sorted(), forKey: Key.seenMilestones)
    }

    private static func decode<T: Decodable>(_ data: Data?) -> T? {
        data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

/// A restaurant, shop or other place, as one line of text so it can be pinned.
struct PlaceKey: Hashable, Identifiable {
    let resort: String
    let category: String
    let park: String
    let name: String

    var text: String { [resort, category, park, name].joined(separator: "|") }
    var id: String { text }

    init(resort: String, category: String, park: String, name: String) {
        self.resort = resort
        self.category = category
        self.park = park
        self.name = name
    }

    init?(text: String) {
        // Only the name can hold a "|"
        let parts = text.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, !parts[3].isEmpty else { return nil }
        self.init(resort: parts[0], category: parts[1], park: parts[2], name: parts[3])
    }
}

/// Light, dark, or the way the app always looked: each resort's own.
enum Appearance: String, CaseIterable, Identifiable {
    case system = "Match iPhone"
    case resort = "Match Resort"
    case light = "Light"
    case dark = "Dark"

    static let key = "appearance"
    var id: String { rawValue }

    func scheme(for resort: ParkGroup) -> ColorScheme? {
        switch self {
        case .system: return nil
        case .resort: return resort.theme.preferredColorScheme
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}
