import CoreGraphics
import CoreLocation
import MapKit

/// What the numbers on the map mean.
enum MapLens: String, CaseIterable, Identifiable {
    case wait = "Wait Now"
    case usual = "vs Usual"
    case walk = "Walk"
    var id: String { rawValue }
}

/// One ride on the map, worked out before anything is drawn (pure). A pin is drawn again only
/// when this or its size changes.
struct MapPin: Equatable, Identifiable {
    enum Tint: Equatable { case short, medium, long, neutral, down, closed, walk }
    enum Badge: Equatable { case none, mustDo, next, stop(Int) }

    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    let text: String
    let tint: Tint
    /// How far round the ring goes, 0–1
    let ring: Double
    let badge: Badge
    /// At a park other than the one you're looking at
    let isDimmed: Bool
    let spoken: String
    /// Decides which pins keep their number when there isn't room for all of them
    let rank: Int

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

enum MapPins {
    /// - Parameters:
    ///   - stops: today's planned rides, next first
    ///   - walks: minutes on foot by ride id
    static func build(rides: [DisplayRide], lens: MapLens, usuals: [String: Int], walks: [String: Int],
                      stops: [String], mustDo: Set<String>, focusedPark: String?) -> [MapPin] {
        rides.compactMap { ride in
            guard let place = ride.coordinate else { return nil }
            let now = RidePinContent(ride)
            let isDown = ride.status == "DOWN"
            let wait = isDown ? nil : ride.waitMinutes
            var text = isDown ? "Down" : now.text
            var tint = tint(now.tint)
            var ring = isDown ? 1 : ringLength(minutes: wait, full: 90)
            var spoken = ride.spokenStatus
            // A ride that's down says so whatever the numbers mean
            if !isDown {
                switch lens {
                case .wait: break
                case .usual:
                    let gap = wait.flatMap { wait in usuals[ride.id].map { wait - $0 } }
                    text = gap.map { $0 == 0 ? "Same" : $0 > 0 ? "+\($0)" : "−\(-$0)" } ?? "—"
                    tint = gap.map { $0 >= 15 ? .long : $0 >= 5 ? .medium : .short } ?? .neutral
                    ring = gap == nil ? 0 : 1
                    spoken += gap.map { $0 == 0 ? ", same as usual" : ", \(abs($0)) minutes \($0 > 0 ? "longer" : "shorter") than usual" } ?? ", usual wait not known"
                case .walk:
                    let walk = walks[ride.id]
                    text = walk.map { "\($0)m" } ?? "—"
                    tint = walk == nil ? .neutral : .walk
                    ring = ringLength(minutes: walk, full: 20)
                    spoken += walk.map { ", \($0) minute walk" } ?? ", walk not known"
                }
            }
            let stop = stops.firstIndex(of: ride.id)
            let badge: MapPin.Badge = stop.map { $0 == 0 ? .next : .stop($0 + 1) } ?? (mustDo.contains(ride.id) ? .mustDo : .none)
            switch badge {
            case .next:            spoken += ", next in your plan"
            case .stop(let n):     spoken += ", stop \(n) in your plan"
            case .mustDo:          spoken += ", Must-Do"
            case .none:            break
            }
            let isDimmed = focusedPark != nil && ride.parkId != focusedPark
            return MapPin(id: ride.id, name: ride.name, latitude: place.latitude, longitude: place.longitude,
                          text: text, tint: tint, ring: ring, badge: badge, isDimmed: isDimmed, spoken: spoken,
                          rank: rank(badge, wait: wait, isDimmed: isDimmed))
        }
    }

    /// Full at `full` minutes, and never so short you can't see its color
    static func ringLength(minutes: Int?, full: Int) -> Double {
        guard let minutes else { return 0 }
        return min(max(Double(minutes) / Double(full), 0.08), 1)
    }

    private static func tint(_ tint: RidePinContent.Tint) -> MapPin.Tint {
        switch tint {
        case .short:  return .short
        case .medium: return .medium
        case .long:   return .long
        case .noWait: return .neutral
        case .down:   return .down
        case .closed: return .closed
        }
    }

    private static func rank(_ badge: MapPin.Badge, wait: Int?, isDimmed: Bool) -> Int {
        let base: Int
        switch badge {
        case .next:        base = 4000
        case .stop(let n): base = 3000 - n
        case .mustDo:      base = 2000
        case .none:        base = 0
        }
        // Then the big rides, which are the ones with the long waits
        return base + min(wait ?? -1, 400) - (isDimmed ? 10_000 : 0)
    }
}

enum MapPinSize: Equatable { case full, chip, dot }

/// Which pins are drawn large, as a chip or as a dot, so numbers never sit on top of each other (pure).
enum MapPinLayout {
    struct Item {
        let id: String
        let point: CGPoint
        let wantsFull: Bool
        let isNext: Bool
        let rank: Int
        let chipWidth: CGFloat
    }

    static let fullDiameter: CGFloat = 46
    static let tip: CGFloat = 8
    static let chipHeight: CGFloat = 28

    static func sizes(_ items: [Item]) -> [String: MapPinSize] {
        var taken: [CGRect] = []
        var sizes: [String: MapPinSize] = [:]
        for item in items.sorted(by: { ($0.rank, $1.id) > ($1.rank, $0.id) }) {
            // A large pin stands on its spot; the others are centered on it
            let full = CGRect(x: item.point.x - fullDiameter / 2, y: item.point.y - fullDiameter - tip,
                              width: fullDiameter, height: fullDiameter + tip)
            let chip = CGRect(x: item.point.x - item.chipWidth / 2, y: item.point.y - chipHeight / 2,
                              width: item.chipWidth, height: chipHeight)
            func isFree(_ rect: CGRect) -> Bool { !taken.contains { $0.intersects(rect.insetBy(dx: -1, dy: -1)) } }
            if item.isNext || (item.wantsFull && isFree(full)) {
                sizes[item.id] = .full
                taken.append(full)
            } else if isFree(chip) {
                sizes[item.id] = .chip
                taken.append(chip)
            } else {
                sizes[item.id] = .dot
            }
        }
        return sizes
    }
}

/// Where the map should go: these places, in the space the controls and the list leave clear.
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

    /// The part of the map you can see between the controls and the list (pure)
    static func clear(of whole: MKMapRect, in size: CGSize, top: CGFloat, bottom: CGFloat) -> MKMapRect {
        guard size.height > top + bottom else { return whole }
        let scale = whole.height / size.height
        return MKMapRect(x: whole.minX, y: whole.minY + top * scale, width: whole.width, height: whole.height - (top + bottom) * scale)
    }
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
