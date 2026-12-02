import Foundation
import MapKit
import UIKit

// MARK: - Illustrated park map data
//
// `ParkMaps.json` (bundled) is generated from OpenStreetMap by `tools/park-maps/genmaps.py`:
// each park's boundary plus its lands, gardens, trees, water, walkways, buildings, ride
// buildings and coaster track, in real coordinates — so ride pins, the blue dot and walk
// times stay exactly where they are. The look is ThrillTrack's own palette, drawn by
// `IllustratedParkRenderer`; no official park-map artwork is used.
// Map data © OpenStreetMap contributors (ODbL) — the map shows the attribution.

struct ParkMapFile: Decodable {
    let v: Int
    let attribution: String
    let parks: [ParkMapPark]
}

struct ParkMapPark: Decodable {
    let name: String
    /// `ParkGroup.rawValue`
    let resort: String
    /// Outer ring(s) as flat [lat, lon, lat, lon…] micro-degrees
    let boundary: [[Int]]
    let features: [ParkMapFeature]
    let labels: [ParkMapLabel]
}

struct ParkMapFeature: Decodable {
    /// `ParkMapKind` raw value
    let k: String
    /// Rings (areas, drawn even-odd) or lines, flat micro-degrees
    let g: [[Int]]
    /// Walkway width in metres (paths only)
    let w: Double?
    /// Land name (lands only)
    let n: String?
}

struct ParkMapLabel: Decodable {
    let t: String
    let lat: Int
    let lon: Int
    let kind: String
}

/// Feature kinds in draw order.
enum ParkMapKind: String, CaseIterable {
    case land, green, trees, water, stream, plaza, service, path, building, attraction, track, rail

    var isLine: Bool { self == .path || self == .service || self == .stream || self == .track || self == .rail }
}

enum ParkMapGeometry {
    /// Flat [lat, lon, …] micro-degrees → coordinates.
    static func coordinates(_ flat: [Int]) -> [CLLocationCoordinate2D] {
        guard flat.count >= 2 else { return [] }
        return stride(from: 0, to: flat.count - 1, by: 2).map {
            CLLocationCoordinate2D(latitude: Double(flat[$0]) / 1e6, longitude: Double(flat[$0 + 1]) / 1e6)
        }
    }
}

// MARK: - Style

/// ThrillTrack's own illustrated palette: warm sand ground, soft land tints, cream walkways.
enum IllustratedMapStyle {
    static let ground = UIColor(red: 0.95, green: 0.92, blue: 0.84, alpha: 1)
    static let groundEdge = UIColor(red: 0.74, green: 0.66, blue: 0.52, alpha: 1)
    static let green = UIColor(red: 0.70, green: 0.83, blue: 0.56, alpha: 1)
    static let trees = UIColor(red: 0.42, green: 0.64, blue: 0.40, alpha: 1)
    static let treesEdge = UIColor(red: 0.33, green: 0.53, blue: 0.32, alpha: 1)
    static let water = UIColor(red: 0.47, green: 0.74, blue: 0.88, alpha: 1)
    static let waterEdge = UIColor(red: 0.74, green: 0.89, blue: 0.96, alpha: 1)
    static let plaza = UIColor(red: 0.99, green: 0.96, blue: 0.89, alpha: 1)
    static let path = UIColor(red: 1.00, green: 0.98, blue: 0.92, alpha: 1)
    static let pathCasing = UIColor(red: 0.80, green: 0.72, blue: 0.58, alpha: 1)
    /// Backstage roads: just darker than the ground, so guest walkways stand out
    static let service = UIColor(red: 0.89, green: 0.85, blue: 0.75, alpha: 1)
    /// How strongly a land's tint shows over the ground
    static let landAlpha: CGFloat = 0.75
    static let building = UIColor(red: 0.90, green: 0.86, blue: 0.80, alpha: 1)
    static let buildingEdge = UIColor(red: 0.66, green: 0.60, blue: 0.53, alpha: 1)
    static let attraction = UIColor(red: 0.93, green: 0.78, blue: 0.66, alpha: 1)
    static let attractionEdge = UIColor(red: 0.70, green: 0.50, blue: 0.38, alpha: 1)
    static let shadow = UIColor(white: 0, alpha: 0.14)
    static let track = UIColor(red: 0.62, green: 0.20, blue: 0.18, alpha: 1)
    static let rail = UIColor(red: 0.45, green: 0.33, blue: 0.24, alpha: 1)
    static let labelText = UIColor(red: 0.28, green: 0.20, blue: 0.14, alpha: 1)
    static let labelHalo = UIColor(white: 1, alpha: 0.92)

    /// Tint for a themed land: a hand-picked color when the name says what the land is,
    /// otherwise a stable pastel from the name (never `hashValue` — it changes per launch).
    static func landColor(_ name: String) -> UIColor {
        let lower = name.lowercased()
        for (key, color) in curatedLands where lower.contains(key) { return color }
        let palette: [UIColor] = [
            UIColor(red: 0.98, green: 0.80, blue: 0.62, alpha: 1), UIColor(red: 0.78, green: 0.86, blue: 0.98, alpha: 1),
            UIColor(red: 0.84, green: 0.94, blue: 0.74, alpha: 1), UIColor(red: 0.96, green: 0.78, blue: 0.86, alpha: 1),
            UIColor(red: 0.86, green: 0.80, blue: 0.96, alpha: 1), UIColor(red: 0.98, green: 0.92, blue: 0.62, alpha: 1),
            UIColor(red: 0.72, green: 0.92, blue: 0.90, alpha: 1),
        ]
        return palette[stableHash(name) % palette.count]
    }

    static let curatedLands: [(String, UIColor)] = [
        ("hogsmeade", UIColor(red: 0.80, green: 0.78, blue: 0.90, alpha: 1)),
        ("diagon", UIColor(red: 0.78, green: 0.74, blue: 0.86, alpha: 1)),
        ("ministry", UIColor(red: 0.74, green: 0.72, blue: 0.84, alpha: 1)),
        ("harry potter", UIColor(red: 0.78, green: 0.75, blue: 0.88, alpha: 1)),
        ("jurassic", UIColor(red: 0.72, green: 0.86, blue: 0.62, alpha: 1)),
        ("skull island", UIColor(red: 0.74, green: 0.80, blue: 0.66, alpha: 1)),
        ("seuss", UIColor(red: 0.99, green: 0.78, blue: 0.84, alpha: 1)),
        ("marvel", UIColor(red: 0.74, green: 0.84, blue: 0.98, alpha: 1)),
        ("toon", UIColor(red: 0.99, green: 0.90, blue: 0.56, alpha: 1)),
        ("lost continent", UIColor(red: 0.92, green: 0.84, blue: 0.70, alpha: 1)),
        ("port of entry", UIColor(red: 0.98, green: 0.84, blue: 0.68, alpha: 1)),
        ("nintendo", UIColor(red: 0.99, green: 0.76, blue: 0.70, alpha: 1)),
        ("celestial", UIColor(red: 0.78, green: 0.82, blue: 0.98, alpha: 1)),
        ("dark universe", UIColor(red: 0.74, green: 0.72, blue: 0.80, alpha: 1)),
        ("berk", UIColor(red: 0.76, green: 0.88, blue: 0.76, alpha: 1)),
        ("springfield", UIColor(red: 0.99, green: 0.92, blue: 0.60, alpha: 1)),
        ("dreamworks", UIColor(red: 0.99, green: 0.84, blue: 0.62, alpha: 1)),
        ("kidzone", UIColor(red: 0.99, green: 0.84, blue: 0.62, alpha: 1)),
        ("new york", UIColor(red: 0.86, green: 0.84, blue: 0.82, alpha: 1)),
        ("san francisco", UIColor(red: 0.96, green: 0.82, blue: 0.74, alpha: 1)),
        ("production central", UIColor(red: 0.84, green: 0.86, blue: 0.92, alpha: 1)),
        ("hollywood", UIColor(red: 0.98, green: 0.86, blue: 0.80, alpha: 1)),
        ("world expo", UIColor(red: 0.80, green: 0.90, blue: 0.96, alpha: 1)),
    ]

    /// FNV-1a over UTF-8 — the same value on every launch and device.
    static func stableHash(_ s: String) -> Int {
        var h: UInt32 = 2_166_136_261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return Int(h)
    }
}

// MARK: - Zoom rules

enum ParkMapZoomRules {
    /// Land names appear once the screen shows less than ~2.5 km across (≈6 m per point).
    static func showsLandLabels(metersPerPoint: Double) -> Bool { metersPerPoint < 6 }

    /// Coaster track and the railway read as clutter when zoomed out to a whole resort.
    static func showsTrack(metersPerPoint: Double) -> Bool { metersPerPoint < 3 }

    /// On-screen width for a walkway: its real width, never thinner than a hairline.
    static func pathWidthPoints(widthMeters: Double, metersPerPoint: Double) -> Double {
        max(widthMeters / metersPerPoint, 1.2)
    }
}

// MARK: - Map style choice

/// The Wait Times map's style menu: the illustrated layer is a per-device preference
/// (`illustratedParkMap`), satellite is the existing hybrid toggle.
enum MapStyleChoice: Hashable {
    case illustrated, standard, satellite

    static func current(satellite: Bool, illustrated: Bool) -> MapStyleChoice {
        satellite ? .satellite : (illustrated ? .illustrated : .standard)
    }

    var icon: String {
        switch self {
        case .illustrated: return "paintpalette"
        case .standard: return "map"
        case .satellite: return "globe.americas.fill"
        }
    }
}

// MARK: - Store

/// Loads `ParkMaps.json` once and builds the map overlays lazily.
final class IllustratedMapStore {
    static let shared = IllustratedMapStore()

    private(set) lazy var file: ParkMapFile? = Self.load(from: Bundle.main)
    private(set) lazy var overlays: [IllustratedParkOverlay] = (file?.parks ?? []).map(IllustratedParkOverlay.init)

    var attribution: String { file?.attribution ?? "© OpenStreetMap contributors" }

    func hasMap(for resort: ParkGroup) -> Bool {
        file?.parks.contains { $0.resort == resort.rawValue } ?? false
    }

    static func load(from bundle: Bundle) -> ParkMapFile? {
        guard let url = bundle.url(forResource: "ParkMaps", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> ParkMapFile? {
        try? JSONDecoder().decode(ParkMapFile.self, from: data)
    }
}
