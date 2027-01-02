import CoreGraphics
import CoreLocation
import MapKit

/// What the numbers on the map mean. The raw values are saved (`mapLens`), so they keep their old names.
enum MapLens: String, CaseIterable, Identifiable {
    case wait = "Wait Now"
    case usual = "vs Usual"
    case walk = "Walk"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .wait:  return "Waits"
        case .usual: return "Compared with usual"
        case .walk:  return "Walking time"
        }
    }
}

/// One ride on the map, worked out before anything is drawn (pure). A pin is drawn again only
/// when this, its size or its place changes.
struct MapPin: Equatable, Identifiable {
    enum Badge: Equatable { case none, mustDo, stop(Int) }

    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    /// Empty for a ride with nothing to say, like one that's closed: always a dot
    let text: String
    let hue: WaitHue
    let badge: Badge
    /// The ride on the card: gold
    let isSelected: Bool
    /// At a park other than the one you're looking at
    let isDimmed: Bool
    let spoken: String
    /// Decides which pins keep their number when there isn't room for all of them
    let rank: Int

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

enum MapPins {
    /// - Parameter stops: today's planned rides, next first
    static func build(_ rides: [RideBrief], lens: MapLens, stops: [String], focusedPark: String?, selected: String?) -> [MapPin] {
        rides.compactMap { brief in
            guard let place = brief.ride.coordinate else { return nil }
            let (text, hue) = face(brief, lens: lens)
            let stop = stops.firstIndex(of: brief.id)
            let badge: MapPin.Badge = stop.map { .stop($0 + 1) } ?? (brief.isMustDo ? .mustDo : .none)
            let isSelected = brief.id == selected
            let isDimmed = focusedPark != nil && brief.ride.parkId != focusedPark && !isSelected
            return MapPin(id: brief.id, name: brief.name, latitude: place.latitude, longitude: place.longitude,
                          text: text, hue: hue, badge: badge, isSelected: isSelected, isDimmed: isDimmed,
                          spoken: spoken(brief, lens: lens, badge: badge),
                          rank: rank(badge, wait: brief.advice.wait, isSelected: isSelected, isDimmed: isDimmed))
        }
    }

    /// What the pin says, and its color. A ride that's down says so whatever the numbers mean.
    private static func face(_ brief: RideBrief, lens: MapLens) -> (String, WaitHue) {
        let advice = brief.advice
        switch advice.call {
        case .down:                         return ("Down", .off)
        case .closed, .noSignal, .unposted: return ("", .off)
        case .open where lens != .walk:     return ("Open", .off)
        default: break
        }
        switch lens {
        case .wait:
            return (advice.wait.map { "\($0)" } ?? "", WaitHue(wait: advice.wait))
        case .usual:
            guard let wait = advice.wait, let usual = advice.usual else { return ("", .off) }
            let gap = wait - usual
            return (gap == 0 ? "Same" : gap > 0 ? "+\(gap)" : "−\(-gap)", gap >= 5 ? .long : gap <= -5 ? .short : .off)
        case .walk:
            guard let walk = brief.walk else { return ("", .off) }
            return ("\(walk)m", walk <= 4 ? .short : walk <= 6 ? .medium : .long)
        }
    }

    private static func spoken(_ brief: RideBrief, lens: MapLens, badge: MapPin.Badge) -> String {
        var words = brief.ride.spokenStatus
        switch lens {
        case .wait:  break
        case .usual: words += brief.advice.gapText.map { ", \($0)" } ?? ""
        case .walk:  words += brief.walk.map { ", \($0) minute walk" } ?? ""
        }
        switch badge {
        case .none:        break
        case .mustDo:      words += ", Must-Do"
        case .stop(1):     words += ", next in your plan"
        case .stop(let n): words += ", stop \(n) in your plan"
        }
        return words
    }

    private static func rank(_ badge: MapPin.Badge, wait: Int?, isSelected: Bool, isDimmed: Bool) -> Int {
        if isSelected { return 100_000 }
        let base: Int
        switch badge {
        case .stop(let n): base = 3000 - n
        case .mustDo:      base = 2000
        case .none:        base = 0
        }
        // Then the big rides, which are the ones with the long waits
        return base + min(wait ?? -1, 400) - (isDimmed ? 10_000 : 0)
    }
}

/// The selected ride's large gold pin, a chip with its number, or a dot
enum MapPinSize: Equatable { case selected, chip, dot }

/// Which pins are chips and which are dots, so numbers never sit on top of each other, and where a
/// chip moves so it doesn't cover a landmark (pure).
enum MapPinLayout {
    struct Item {
        let id: String
        let point: CGPoint
        let isSelected: Bool
        /// It has something to say
        let wantsChip: Bool
        let rank: Int
        let chipWidth: CGFloat
    }

    struct Place: Equatable {
        var size: MapPinSize
        /// From the ride's spot
        var offset = CGPoint.zero
    }

    static let selectedSize = CGSize(width: 56, height: 66)
    static let chipHeight: CGFloat = 28

    private static let tries: [CGPoint] = [(0, 0), (0, 16), (18, 0), (-18, 0), (0, -16), (0, 27), (28, 0), (-28, 0), (22, 18), (-22, 18), (0, -27),
                                           (22, -18), (-22, -18), (36, 0), (-36, 0)].map { CGPoint(x: $0.0, y: $0.1) }

    /// - Parameter landmarks: what chips should stay off, in the same coordinates
    static func places(_ items: [Item], landmarks: [CGRect] = []) -> [String: Place] {
        var taken: [CGRect] = []
        var places: [String: Place] = [:]
        for item in items.sorted(by: { ($0.rank, $1.id) > ($1.rank, $0.id) }) {
            if item.isSelected {
                // Its tip is on the ride
                places[item.id] = Place(size: .selected)
                taken.append(CGRect(x: item.point.x - selectedSize.width / 2, y: item.point.y - selectedSize.height, width: selectedSize.width, height: selectedSize.height))
                continue
            }
            places[item.id] = Place(size: .dot)
            guard item.wantsChip else { continue }
            func box(_ by: CGPoint) -> CGRect {
                CGRect(x: item.point.x + by.x - item.chipWidth / 2, y: item.point.y + by.y - chipHeight / 2, width: item.chipWidth, height: chipHeight)
            }
            func isFree(_ by: CGPoint) -> Bool { let b = box(by).insetBy(dx: -1, dy: -1); return !taken.contains { $0.intersects(b) } }
            /// How much of the chip would be on a landmark
            func covered(_ by: CGPoint) -> CGFloat {
                let b = box(by)
                return landmarks.reduce(0) { sum, mark in
                    let shared = mark.intersection(b)
                    return shared.isNull ? sum : sum + shared.width * shared.height
                } / (b.width * b.height)
            }
            var best: CGPoint?
            if isFree(.zero), covered(.zero) < 0.1 {
                best = .zero
            } else if covered(.zero) >= 0.1 {
                best = tries.filter(isFree).map { ($0, covered($0) + hypot($0.x, $0.y) / 300) }.min { $0.1 < $1.1 }?.0
            }
            guard let best else { continue }
            places[item.id] = Place(size: .chip, offset: best)
            taken.append(box(best))
        }
        return places
    }
}

/// Where the map should go: these places, in the space the controls and the card leave clear.
struct MapCamera: Equatable {
    let id: Int
    let rect: MKMapRect

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    /// Around every place, at least `minimumMeters` across
    static func rect(around places: [CLLocationCoordinate2D], minimumMeters: Double = 500) -> MKMapRect? {
        guard let first = places.first else { return nil }
        let rect = places.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 0, height: 0))) }
        let least = minimumMeters * MKMapPointsPerMeterAtLatitude(first.latitude)
        return rect.insetBy(dx: -max(0, least - rect.width) / 2, dy: -max(0, least - rect.height) / 2)
    }

    /// The whole map's rect that puts `rect` in the middle of the part that isn't covered (pure)
    static func whole(fitting rect: MKMapRect, in size: CGSize, top: CGFloat, bottom: CGFloat, side: CGFloat) -> MKMapRect {
        let clearWidth = max(size.width - side * 2, 60), clearHeight = max(size.height - top - bottom, 60)
        let scale = max(rect.width / clearWidth, rect.height / clearHeight)
        let width = size.width * scale, height = size.height * scale
        return MKMapRect(x: rect.midX - width / 2, y: rect.midY - (top + clearHeight / 2) * scale, width: width, height: height)
    }

    /// The part of the map you can see between the controls and the card (pure)
    static func clear(of whole: MKMapRect, in size: CGSize, top: CGFloat, bottom: CGFloat) -> MKMapRect {
        guard size.height > top + bottom else { return whole }
        let scale = whole.height / size.height
        return MKMapRect(x: whole.minX, y: whole.minY + top * scale, width: whole.width, height: whole.height - (top + bottom) * scale)
    }
}

/// Close to the ride whose page is open, in the strip of map above it. Closing the page goes back.
struct MapCloseUp: Equatable {
    let id: String
    let latitude: Double
    let longitude: Double
    /// What the page covers
    let bottom: CGFloat
}

extension MKMapRect {
    init(_ region: MKCoordinateRegion) {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude + region.span.latitudeDelta / 2,
                                                  longitude: region.center.longitude - region.span.longitudeDelta / 2))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude - region.span.latitudeDelta / 2,
                                                  longitude: region.center.longitude + region.span.longitudeDelta / 2))
        self.init(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }
}
