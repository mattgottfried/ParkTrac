import Foundation

/// The Home sections, in the order you've put them. Raw values are saved — don't rename.
enum HomeSection: String, Codable, CaseIterable, Identifiable {
    case savings, quickLog, today, milestones, upcoming, park, recent

    var id: String { rawValue }
}

/// Which Home sections show and in what order.
struct HomeLayout: Codable, Equatable {
    var order: [HomeSection] = HomeSection.allCases
    var hidden: Set<HomeSection> = []

    var visible: [HomeSection] { order.filter { !hidden.contains($0) } }

    /// Saved by an older version: sections added since then join at the end, and ones this version
    /// doesn't know are skipped rather than failing the whole layout.
    static func decode(_ data: Data) -> HomeLayout {
        struct Raw: Decodable { var order: [String]?; var hidden: [String]? }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return HomeLayout() }
        var order: [HomeSection] = []
        for section in (raw.order ?? []).compactMap(HomeSection.init(rawValue:)) where !order.contains(section) {
            order.append(section)
        }
        order += HomeSection.allCases.filter { !order.contains($0) }
        return HomeLayout(order: order, hidden: Set((raw.hidden ?? []).compactMap(HomeSection.init(rawValue:))))
    }

    func encoded() -> Data? {
        struct Raw: Encodable { let order: [String]; let hidden: [String] }
        return try? JSONEncoder().encode(Raw(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue).sorted()))
    }

    mutating func setVisible(_ section: HomeSection, _ visible: Bool) {
        if visible { hidden.remove(section) } else { hidden.insert(section) }
    }
}
