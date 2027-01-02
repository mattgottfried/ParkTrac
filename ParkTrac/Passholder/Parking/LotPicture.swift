import CoreLocation
import SwiftUI

/// A drawn lot: all of it, or one section up close. Tapping it picks a section, then a row.
struct LotPicture: View {
    let map: LotMap
    let spot: ParkingDetails
    /// The car's GPS fix, when there is one
    var fix: CLLocationCoordinate2D?
    var me: CLLocationCoordinate2D?
    /// Shows your section up close instead of the whole lot
    var zoomsIn = false
    /// What covers the picture's lower edge
    var covered: CGFloat = 0
    var onPick: ((_ section: String, _ row: String?) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let isNight = scheme == .dark
            let samples = ParkingService.shared.allSamples(for: map.resort)
            let mine = spot.lot == map.lot.name ? map.section(spot.section) : nil
            let close = zoomsIn ? mine : nil
            let frame = close.map { map.frame($0, geo.size) } ?? map.wholeFrame(geo.size, bottom: covered + 20)
            let line = mine.flatMap { map.line(of: spot.row, in: $0, samples: samples) }
            let car = map.car(spot, at: fix, samples: samples).map(frame.place)
            ZStack(alignment: .topLeading) {
                LotGround(map: map, frame: frame, isNight: isNight)
                Canvas { context, _ in
                    context.withCGContext { cg in
                        UIGraphicsPushContext(cg)
                        map.drawMarks(frame, mine: mine, line: line, pin: car, isClose: close != nil, isNight: isNight, in: cg)
                        UIGraphicsPopContext()
                    }
                }
                if let here = me.map({ frame.place(map.point($0)) }), CGRect(origin: .zero, size: geo.size).insetBy(dx: 8, dy: 8).contains(here) {
                    Circle().fill(Color(rgb: 0x1F7AF5)).frame(width: 16, height: 16)
                        .padding(3).background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .position(here)
                        .accessibilityHidden(true)
                }
                if let car {
                    CarPin()
                        .position(x: car.x, y: car.y - CarPin.height / 2)
                        .animation(.spring(duration: 0.35), value: car)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { pick(frame.meters($0.location), close: close, samples: samples) }, including: onPick == nil ? .none : .all)
            .overlay(alignment: .bottomTrailing) { MapCredit().padding(.trailing, 8).padding(.bottom, covered + 7) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("lotPicture")
    }

    private var spoken: String {
        let place = spot.lot == map.lot.name ? spot.locationText : ""
        return place.isEmpty ? "Map of the \(map.lot.name) parking lot" : "Map of the \(map.lot.name) parking lot. Your car: \(place)"
    }

    private func pick(_ p: CGPoint, close: LotMap.Section?, samples: [ParkingSample]) {
        let c = map.coordinate(p)
        guard let section = map.section(at: c) else { return }
        // Up close, a tap on your own section is a row. From far away the rows are too thin to hit.
        onPick?(section.name, section.name == close?.name ? map.row(at: c, in: section, samples: samples) : nil)
    }
}

/// The drawing under the names, made once for each place, size and time of day
private struct LotGround: View {
    let map: LotMap
    let frame: LotMap.Frame
    let isNight: Bool
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    private struct Key: Hashable { let lot: String; let frame: LotMap.Frame; let isNight: Bool }
    private static let made = NSCache<NSString, UIImage>()

    var body: some View {
        let key = Key(lot: map.lot.name, frame: frame, isNight: isNight)
        ZStack {
            Color(rgb: LotMap.Ink.ground(isNight))
            if let image { Image(uiImage: image).resizable().transition(.opacity) }
        }
        .frame(width: frame.size.width, height: frame.size.height)
        .task(id: key) {
            guard frame.size.width > 1, frame.size.height > 1 else { return }
            let name = "\(key)" as NSString
            if let ready = Self.made.object(forKey: name) { image = ready; return }
            let arts = await ParkArt.all.value, map = map, frame = frame, isNight = isNight, scale = displayScale
            let picture = await Task.detached(priority: .userInitiated) { map.ground(frame, isNight: isNight, arts: arts, scale: scale) }.value
            Self.made.setObject(picture, forKey: name)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = picture }
        }
    }
}

extension LotMap {
    func ground(_ frame: Frame, isNight: Bool, arts: [ParkArt], scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: frame.size, format: format).image {
            drawGround(frame, isNight: isNight, arts: arts.filter { $0.resort == resort }, in: $0.cgContext)
        }
    }
}

/// The gold pin your car has on every map of ours
struct CarPin: View {
    static let height: CGFloat = 62

    var body: some View {
        ZStack(alignment: .top) {
            Drop().fill(Color(rgb: LotMap.Ink.gold)).overlay(Drop().stroke(.white, lineWidth: 2.5))
            Image(systemName: "car.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(Color(rgb: 0x10254C)).frame(height: 49)
        }
        .frame(width: 48, height: Self.height)
        .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
        .accessibilityHidden(true)
    }

    private struct Drop: Shape {
        func path(in r: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * (x - 4) / 52, y: r.minY + r.height * (y - 2) / 68) }
            var path = Path()
            path.move(to: at(30, 70))
            path.addCurve(to: at(4, 28), control1: at(24, 58), control2: at(4, 50))
            path.addCurve(to: at(30, 2), control1: at(4, 13.6), control2: at(15.6, 2))
            path.addCurve(to: at(56, 28), control1: at(44.4, 2), control2: at(56, 13.6))
            path.addCurve(to: at(30, 70), control1: at(56, 50), control2: at(36, 58))
            path.closeSubpath()
            return path
        }
    }
}

/// The drawings are made from OpenStreetMap, which asks to be named wherever one shows
struct MapCredit: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Link(destination: URL(string: "https://www.openstreetmap.org/copyright")!) {
            Text("© OpenStreetMap contributors")
                .font(.system(size: 10.5))
                .foregroundStyle(scheme == .dark ? Color(rgb: 0xC9D2E3) : Color(rgb: 0x27303F))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background((scheme == .dark ? Color(rgb: 0x0E162C) : .white).opacity(0.78), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}
