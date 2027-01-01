import Foundation

// MARK: - Universal search (pure, unit tested)

enum PocketSearchKind: String, CaseIterable, Identifiable {
    case tool, ride, restaurant, shop, hotel, benefit, reservation, purchase, visit, setting

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tool:        return "Tools"
        case .ride:        return "Rides"
        case .restaurant:  return "Restaurants"
        case .shop:        return "Shops"
        case .hotel:       return "Hotels"
        case .benefit:     return "Benefits"
        case .reservation: return "Reservations"
        case .purchase:    return "Purchases"
        case .visit:       return "Visits"
        case .setting:     return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .tool:        return "square.grid.2x2.fill"
        case .ride:        return "figure.jumprope"
        case .restaurant:  return "fork.knife"
        case .shop:        return "bag.fill"
        case .hotel:       return "bed.double.fill"
        case .benefit:     return "tag.fill"
        case .reservation: return "calendar"
        case .purchase:    return "cart.fill"
        case .visit:       return "ticket.fill"
        case .setting:     return "gearshape.fill"
        }
    }
}

struct PocketSearchItem: Identifiable, Equatable {
    let id: String
    let kind: PocketSearchKind
    let title: String
    let subtitle: String
    /// Worked out once when the index is built, not on each keystroke
    fileprivate let titleWords: [Substring]
    fileprivate let titleKey: String
    fileprivate let allKey: String

    /// `keywords`: other words that should find it ("AP", "renew", the park)
    init(id: String, kind: PocketSearchKind, title: String, subtitle: String, keywords: String = "") {
        self.id = "\(kind.rawValue):\(id)"
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        titleKey = PocketSearch.key(title)
        titleWords = titleKey.split(separator: " ")
        allKey = " " + PocketSearch.key("\(title) \(subtitle) \(keywords)")
    }
}

struct PocketSearchGroup: Identifiable, Equatable {
    let kind: PocketSearchKind
    let items: [PocketSearchItem]
    var id: PocketSearchKind { kind }
}

enum PocketSearch {
    /// Lowercase, no accents, and punctuation as spaces, so "be our guest", "Café" and "50's" all match
    /// however they're typed. Apostrophes and ™ vanish instead ("casey's" = "caseys").
    static func key(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        for character in folded {
            if character.isLetter || character.isNumber { out.append(character) }
            else if "'’‘`™®©".contains(character) { continue }
            else if out.last != " " { out.append(" ") }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Every word typed must start a word of the item. Titles beat details, and whole-title
    /// matches beat both. nil = no match.
    static func score(_ item: PocketSearchItem, query: String) -> Int? {
        let words = query.split(separator: " ")
        guard !words.isEmpty, words.allSatisfy({ item.allKey.contains(" \($0)") }) else { return nil }
        if item.titleKey == query { return 100 }
        if item.titleKey.hasPrefix(query) { return 80 }
        let inTitle = words.filter { word in item.titleWords.contains { $0.hasPrefix(word) } }.count
        if inTitle == words.count { return 60 }
        return inTitle > 0 ? 30 : 10
    }

    /// Groups with the best match first; ties keep the order of `PocketSearchKind`.
    static func run(_ text: String, in items: [PocketSearchItem], kinds: Set<PocketSearchKind>? = nil,
                    limit: Int? = 6) -> [PocketSearchGroup] {
        let query = key(text)
        guard !query.isEmpty else { return [] }
        var hits: [PocketSearchKind: [(item: PocketSearchItem, score: Int)]] = [:]
        for item in items where kinds?.contains(item.kind) ?? true {
            if let score = score(item, query: query) { hits[item.kind, default: []].append((item, score)) }
        }
        return PocketSearchKind.allCases.enumerated()
            .compactMap { order, kind -> (group: PocketSearchGroup, best: Int, order: Int)? in
                guard let found = hits[kind] else { return nil }
                // Stable: equal scores stay in index order (newest first for purchases and visits)
                let sorted = found.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)
                let shown = limit.map { Array(sorted.prefix($0)) } ?? sorted
                return (PocketSearchGroup(kind: kind, items: shown.map(\.item)), sorted[0].score, order)
            }
            .sorted { ($1.best, $0.order) < ($0.best, $1.order) }
            .map(\.group)
    }
}

// MARK: - Matching map places to the app's own lists

/// Apple Maps knows where a place is; the app's lists know whether the pass discount applies.
/// A pin appears only when both clearly mean the same place.
enum PocketMatcher {
    /// "Disney's Days of Christmas", "The Emporium" → "days of christmas", "emporium". EPCOT shops are
    /// listed as "Canada — Northwest Mercantile"; the map knows them by the second half.
    static func key(_ name: String) -> String {
        let own = name.components(separatedBy: " — ").last ?? name
        var words = PocketSearch.key(own).split(separator: " ").map(String.init)
        while let first = words.first, ["the", "disneys", "universals"].contains(first), words.count > 1 { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// Exact after cleaning up, else the only listed place whose full name starts the map's name or
    /// the other way round ("Be Our Guest" / "Be Our Guest Restaurant"). Two candidates = no match.
    static func match(_ mapName: String, in places: [PocketPlace]) -> PocketPlace? {
        let name = key(mapName)
        guard !name.isEmpty else { return nil }
        let keyed = places.map { (place: $0, key: key($0.name)) }
        let exact = keyed.filter { $0.key == name }
        if !exact.isEmpty { return sameVerdict(exact.map(\.place)) }
        let partial = keyed.filter { entry in
            let (short, long) = entry.key.count < name.count ? (entry.key, name) : (name, entry.key)
            return short.split(separator: " ").count >= 2 && long.hasPrefix(short + " ")
        }
        return partial.count == 1 ? partial[0].place : nil
    }

    /// The same name listed in several parks is fine only if the discount rule agrees everywhere
    private static func sameVerdict(_ places: [PocketPlace]) -> PocketPlace? {
        Set(places.map(\.eligible)).count == 1 ? places.first : nil
    }
}
