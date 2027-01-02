import CoreLocation
import MapKit
import UIKit

/// A parking lot drawn like the park maps: each section in a soft color of its own over the
/// resort's drawing. Outlines and row lines are real (`ParkingLayouts`, from OpenStreetMap), so
/// every picture of one needs its credit. Positions are in meters from the lot's middle, y down.
struct LotMap {
    struct Section {
        let name: String
        let layout: ParkingLayout
        let outline: CGPath
        let box: CGRect
        let lines: [(a: CGPoint, b: CGPoint)]
        let rows: [String]
        let tint: UInt32
        /// The roomiest place in it, for its name
        let middle: CGPoint

        /// "301–310"
        var range: String { rows.count > 1 ? "\(rows[0])–\(rows[rows.count - 1])" : rows.first ?? "" }
    }

    let lot: ParkingLot
    let sections: [Section]
    /// Where you walk in
    let gate: CGPoint
    var resort: ParkGroup { lot.name == "Epic Universe" ? .universal : .disney }
    private let origin: MKMapPoint
    private let meters: Double

    /// The lots with a drawing: Magic Kingdom, EPCOT, Hollywood Studios, Animal Kingdom, Epic Universe
    static func named(_ name: String) -> LotMap? { all[name] }
    private static let all: [String: LotMap] = Dictionary(uniqueKeysWithValues: Set(ParkingLayouts.presets.map(\.lot)).compactMap { name in
        ParkingLots.lot(named: name).flatMap(LotMap.init).map { (name, $0) }
    })
    /// Every drawn lot at a resort. The first time, working them out is slow enough to do away from
    /// the main thread.
    static func drawn(at resort: ParkGroup) -> [LotMap] {
        all.values.filter { $0.resort == resort }.sorted { $0.lot.name < $1.lot.name }
    }

    /// Nearly everyone walks to the trams and boats here, not to the park itself
    private static let ticketCenter = CLLocationCoordinate2D(latitude: 28.40495, longitude: -81.58014)

    private init?(_ lot: ParkingLot) {
        let layouts = lot.allSections.compactMap { ParkingLayouts.layout(lot: lot.name, section: $0) }
        let corners = layouts.flatMap(\.outline)
        guard !corners.isEmpty, let park = ParkingLots.park(of: lot.name) else { return nil }
        let latitudes = corners.map(\.latitude), longitudes = corners.map(\.longitude)
        let middle = CLLocationCoordinate2D(latitude: (latitudes.min()! + latitudes.max()!) / 2, longitude: (longitudes.min()! + longitudes.max()!) / 2)
        let origin = MKMapPoint(middle), meters = MKMetersPerMapPointAtLatitude(middle.latitude)
        func at(_ c: CLLocationCoordinate2D) -> CGPoint {
            let p = MKMapPoint(c)
            return CGPoint(x: (p.x - origin.x) * meters, y: (p.y - origin.y) * meters)
        }
        self.lot = lot
        self.origin = origin
        self.meters = meters
        gate = at(lot.name == "Magic Kingdom" ? Self.ticketCenter : park)
        sections = layouts.enumerated().map { index, layout in
            let ring = layout.outline.map(at), outline = CGMutablePath()
            outline.addLines(between: ring)
            outline.closeSubpath()
            return Section(name: layout.section, layout: layout, outline: outline, box: outline.boundingBoxOfPath,
                           lines: layout.rowLines.map { (at($0.a), at($0.b)) }, rows: lot.rows(for: layout.section),
                           tint: Self.tint(layout.section, index), middle: Self.roomiest(in: outline, ring: ring))
        }
    }

    // MARK: Places

    func point(_ c: CLLocationCoordinate2D) -> CGPoint {
        let p = MKMapPoint(c)
        return CGPoint(x: (p.x - origin.x) * meters, y: (p.y - origin.y) * meters)
    }

    func coordinate(_ p: CGPoint) -> CLLocationCoordinate2D {
        MKMapPoint(x: origin.x + p.x / meters, y: origin.y + p.y / meters).coordinate
    }

    func section(_ name: String?) -> Section? { sections.first { $0.name == name } }
    func section(at c: CLLocationCoordinate2D) -> Section? { sections.first { ParkingGeometry.contains($0.layout.outline, c) } }

    /// GPS can be a row or two off; further than this and you're not at the car
    static let reach = 80.0

    /// Whether a fix can be this section's (or, with none picked, this lot's)
    func isNear(_ c: CLLocationCoordinate2D, section name: String? = nil) -> Bool {
        (section(name).map { [$0] } ?? sections).contains { ParkingGeometry.distance(c, toArea: $0.layout.outline) <= Self.reach }
    }

    /// Which of the section's lines on the ground is this row?
    func line(of row: String?, in section: Section, samples: [ParkingSample]) -> Int? {
        guard let row else { return nil }
        return ParkingGuess.line(ofRow: row, layout: section.layout, rows: section.rows, samples: own(samples, section), park: ParkingLots.park(of: lot.name))
    }

    func row(at c: CLLocationCoordinate2D, in section: Section, samples: [ParkingSample]) -> String? {
        ParkingGuess.mappedRow(at: c, layout: section.layout, rows: section.rows, samples: own(samples, section), park: ParkingLots.park(of: lot.name))
    }

    private func own(_ samples: [ParkingSample], _ section: Section) -> [ParkingSample] {
        samples.filter { $0.lot == lot.name && $0.section == section.name && section.rows.contains($0.row) }
    }

    /// Where to draw the car: on its row, as near the GPS fix as the row gets. Without a fix (or
    /// with one from somewhere else), the middle of its row or section.
    func car(_ spot: ParkingDetails, at c: CLLocationCoordinate2D?, samples: [ParkingSample]) -> CGPoint? {
        guard spot.lot == lot.name else { return nil }
        guard let section = section(spot.section) else { return c.flatMap { isNear($0) ? point($0) : nil } }
        let fix = c.flatMap { isNear($0, section: section.name) ? point($0) : nil }
        guard let index = line(of: spot.row, in: section, samples: samples) else { return fix ?? section.middle }
        let (a, b) = section.lines[index], along = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let length = along.x * along.x + along.y * along.y
        let share = fix.map { length > 0 ? (($0.x - a.x) * along.x + ($0.y - a.y) * along.y) / length : 0.5 } ?? 0.5
        let t = min(max(share, 0.08), 0.92)
        return CGPoint(x: a.x + along.x * t, y: a.y + along.y * t)
    }

    func place(of spot: ParkingDetails, samples: [ParkingSample]) -> CLLocationCoordinate2D? {
        car(spot, at: nil, samples: samples).map(coordinate)
    }

    // MARK: What the picture shows

    /// A picture's top left corner in meters, and its scale
    struct Frame: Hashable {
        let left: CGFloat, top: CGFloat, scale: CGFloat, size: CGSize

        func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - left) * scale, y: (p.y - top) * scale) }
        func meters(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / scale + left, y: p.y / scale + top) }

        static func fitting(_ box: CGRect, in size: CGSize, insets: UIEdgeInsets) -> Frame {
            let room = CGRect(origin: .zero, size: size).inset(by: insets)
            let scale = min(room.width / max(box.width, 1), room.height / max(box.height, 1))
            return Frame(left: box.midX - room.midX / scale, top: box.midY - room.midY / scale, scale: scale, size: size)
        }
    }

    /// The whole lot and the way in
    func wholeFrame(_ size: CGSize, bottom: CGFloat = 18) -> Frame {
        let box = sections.reduce(CGRect(origin: gate, size: .zero)) { $0.union($1.box) }
        return .fitting(box, in: size, insets: UIEdgeInsets(top: 16, left: 12, bottom: bottom, right: 12))
    }

    /// One section, with room for the car's pin above its rows and the numbers beside them
    func frame(_ section: Section, _ size: CGSize) -> Frame {
        .fitting(section.box, in: size, insets: UIEdgeInsets(top: 58, left: 44, bottom: 24, right: 44))
    }

    // MARK: Colors

    private static let tints: [UInt32] = [0x7CC9A0, 0x84B8EE, 0xB9A2E6, 0xA9D08A, 0xEFD685, 0xF2A48F, 0xF0A9C0, 0x8FD3CB]

    /// Neighbors never share one
    private static func tint(_ section: String, _ index: Int) -> UInt32 {
        let picked: [String: Int] = [
            "Crush": 0, "Dory": 1, "Rocket": 2, "Gamora": 3, "HeiHei": 4, "Moana": 5, "Eve": 6, "WALL-E": 7,
            "Woody": 0, "Aladdin": 1, "Jafar": 2, "Zurg": 3, "Simba": 4, "Peter Pan": 5, "Hook": 6, "Scar": 7,
            "Mulan": 2, "Rapunzel": 3, "Ursula": 0, "Cruella": 1,
        ]
        return tints[(picked[section] ?? index) % tints.count]
    }

    /// The point furthest from every edge, looked for on a grid
    private static func roomiest(in outline: CGPath, ring: [CGPoint]) -> CGPoint {
        let box = outline.boundingBoxOfPath
        var best = CGPoint(x: box.midX, y: box.midY), most: CGFloat = -1
        for i in 1..<24 {
            for j in 1..<24 {
                let p = CGPoint(x: box.minX + box.width * CGFloat(i) / 24, y: box.minY + box.height * CGFloat(j) / 24)
                guard outline.contains(p) else { continue }
                var nearest = CGFloat.greatestFiniteMagnitude
                for k in ring.indices { nearest = min(nearest, distance(p, ring[k], ring[(k + 1) % ring.count])) }
                // Of places with about as much room, the one nearest the middle
                let score = nearest - hypot(p.x - box.midX, p.y - box.midY) * 0.12
                if score > most { most = score; best = p }
            }
        }
        return best
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length)) : 0
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
}

// MARK: - Drawing

extension LotMap {
    enum Ink {
        static let gold: UInt32 = 0xF5C261
        static func name(_ isNight: Bool) -> UInt32 { isNight ? 0xFFF1CF : 0x22355E }
        static func halo(_ isNight: Bool) -> UInt32 { isNight ? 0x121B33 : 0xFFF9EC }
        /// The ground past the edge of every drawing
        static func ground(_ isNight: Bool) -> UInt32 { isNight ? 0x1C3A3C : 0xB9DB9A }
        static func section(_ tint: UInt32, _ isNight: Bool) -> UInt32 { isNight ? mix(tint, 0x1A2440, 0.42) : tint }

        static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
            func part(_ shift: UInt32) -> UInt32 {
                let x = Double(a >> shift & 255), y = Double(b >> shift & 255)
                return UInt32((x + (y - x) * t).rounded()) << shift
            }
            return part(16) | part(8) | part(0)
        }
    }

    /// The resort's drawing and every section. Slow enough to do away from the main thread.
    func drawGround(_ frame: Frame, isNight: Bool, arts: [ParkArt], in context: CGContext) {
        let canvas = CGRect(origin: .zero, size: frame.size)
        context.setFillColor(UIColor(rgb: Ink.ground(isNight)).cgColor)
        context.fill(canvas)
        // What's around the parks first, then the parks on top of it
        for art in arts.sorted(by: { $0.isBackdrop && !$1.isBackdrop }) {
            let middle = frame.place(point(art.center))
            let x = art.unit.width * meters * frame.scale, y = art.unit.height * meters * frame.scale
            guard x > 0, y > 0 else { continue }
            context.saveGState()
            context.clip(to: canvas)
            context.translateBy(x: middle.x, y: middle.y)
            context.scaleBy(x: x, y: y)
            art.drawMelting(CGRect(x: -middle.x / x, y: -middle.y / y, width: canvas.width / x, height: canvas.height / y), isNight: isNight, in: context)
            context.restoreGState()
        }
        for section in sections { draw(section, frame, isNight: isNight, isMine: false, in: context) }
    }

    private func draw(_ section: Section, _ frame: Frame, isNight: Bool, isMine: Bool, in context: CGContext) {
        context.saveGState()
        context.scaleBy(x: frame.scale, y: frame.scale)
        context.translateBy(x: -frame.left, y: -frame.top)
        Self.paint(section, edge: (isMine ? 2.6 : 1.6) / frame.scale, hasLines: true, isNight: isNight, isMine: isMine, in: context)
        context.restoreGState()
    }

    /// One section, in the lot's meters. The main map (`LotRenderer`) draws with this too.
    static func paint(_ section: Section, edge: CGFloat, hasLines: Bool, isNight: Bool, isMine: Bool, in context: CGContext) {
        let fill = Ink.section(section.tint, isNight)
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(isMine ? 1 : 0.84)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.addPath(section.outline)
        context.setFillColor(UIColor(rgb: fill).cgColor)
        context.setStrokeColor(UIColor(rgb: Ink.mix(fill, 0xFFFFFF, isNight ? 0.25 : 0.75)).cgColor)
        context.setLineWidth(edge)
        context.drawPath(using: .fillStroke)
        guard hasLines else { return }
        context.setStrokeColor(isNight ? UIColor(rgb: 0x0C1430).withAlphaComponent(0.45).cgColor : UIColor.white.withAlphaComponent(0.62).cgColor)
        context.setLineWidth(4)
        for (a, b) in section.lines {
            context.move(to: CGPoint(x: a.x + (b.x - a.x) * 0.035, y: a.y + (b.y - a.y) * 0.035))
            context.addLine(to: CGPoint(x: b.x + (a.x - b.x) * 0.035, y: b.y + (a.y - b.y) * 0.035))
        }
        context.strokePath()
    }

    /// Your section and row, and the names: quick, so it can follow every change
    func drawMarks(_ frame: Frame, mine: Section?, line: Int?, pin: CGPoint?, isClose: Bool, isNight: Bool, in context: CGContext) {
        context.setLineJoin(.round)   // or the letters' edges get spikes
        if let mine { draw(mine, frame, isNight: isNight, isMine: true, in: context) }
        var obstacles: [ParkNameLayout.Obstacle] = []
        if let mine, let line {
            let a = frame.place(mine.lines[line].a), b = frame.place(mine.lines[line].b)
            context.saveGState()
            context.setLineCap(.round)
            for (color, width) in [(isNight ? 0x0B1228 : 0xFFFFFF, isClose ? 15.0 : 9), (Ink.gold, isClose ? 10 : 5.5)] as [(UInt32, CGFloat)] {
                context.setStrokeColor(UIColor(rgb: color).cgColor)
                context.setLineWidth(width)
                context.move(to: a)
                context.addLine(to: b)
                context.strokePath()
            }
            context.restoreGState()
            for step in 0...8 {
                let t = CGFloat(step) / 8
                obstacles.append(.init(rect: CGRect(x: a.x + (b.x - a.x) * t - 8, y: a.y + (b.y - a.y) * t - 8, width: 16, height: 16), weight: 0.8))
            }
        }
        if let pin { obstacles.append(.init(rect: CGRect(x: pin.x - 26, y: pin.y - 62, width: 52, height: 62), weight: 1.4)) }
        if isClose, let mine { obstacles += drawNumbers(frame, mine, isNight: isNight, in: context) }

        let shown = CGRect(origin: .zero, size: frame.size)
        let named = sections.sorted { $0.name == mine?.name && $1.name != mine?.name }.compactMap { section -> (Section, Lettering, CGPoint)? in
            let isMine = section.name == mine?.name
            let letters = Lettering(name: section.name, range: isClose && isMine ? "" : section.range, size: isMine ? (isClose ? 23 : 19) : 16.5, isNight: isNight)
            let at = frame.place(section.middle)
            return shown.insetBy(dx: 18, dy: 12).contains(at) ? (section, letters, at) : nil
        }
        func rect(_ size: CGSize, _ at: CGPoint) -> CGRect { CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height) }
        func places(_ names: [(Section, Lettering, CGPoint)]) -> [String: ParkNameLayout.Place] {
            ParkNameLayout.places(names.map { .init(id: $0.0.name, center: $0.2, size: $0.1.size) }, around: obstacles, width: frame.size.width, previous: [:])
        }
        // Yours first: the others make room for it
        for group in [named.filter { $0.0.name == mine?.name }, named.filter { $0.0.name != mine?.name }] {
            let places = places(group)
            for (section, letters, at) in group {
                guard let place = places[section.name], place.isShown else { continue }
                var spot = CGPoint(x: at.x + place.offset.x, y: at.y + place.offset.y)
                if section.name == mine?.name {
                    if !isClose { spot = clearPlace(for: section, letters.size, near: spot, frame) }
                    obstacles.append(.init(rect: rect(letters.size, spot), weight: 1.4))
                }
                letters.draw(at: spot)
            }
        }
    }

    /// Pushed onto the next section by the pin, your section's name would read as that one's: then
    /// it goes below its own, or beside it
    private func clearPlace(for section: Section, _ size: CGSize, near spot: CGPoint, _ frame: Frame) -> CGPoint {
        let low = frame.place(CGPoint(x: section.box.minX, y: section.box.maxY)), high = frame.place(CGPoint(x: section.box.maxX, y: section.box.minY))
        let beside: CGFloat = low.y - size.height / 2
        let tries: [CGPoint] = [spot, CGPoint(x: (low.x + high.x) / 2, y: low.y + size.height / 2 + 2),
                                CGPoint(x: low.x - size.width / 2 - 6, y: beside), CGPoint(x: high.x + size.width / 2 + 6, y: beside)]
        let room = CGRect(origin: .zero, size: frame.size).insetBy(dx: 4, dy: 28)
        func onOthers(_ p: CGPoint) -> Int {
            [-0.42, 0, 0.42].filter { share in
                let c = frame.meters(CGPoint(x: p.x + size.width * share, y: p.y))
                return sections.contains { $0.name != section.name && $0.outline.contains(c) }
            }.count
        }
        var best = spot, fewest = onOthers(spot)
        for p in tries.dropFirst() where fewest > 0 {
            let box = CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)
            let count = onOthers(p)
            if room.contains(box), count < fewest { best = p; fewest = count }
        }
        return best
    }

    /// The first, middle and last row's numbers, at the end of their lines
    private func drawNumbers(_ frame: Frame, _ section: Section, isNight: Bool, in context: CGContext) -> [ParkNameLayout.Obstacle] {
        guard section.rows.count > 2 else { return [] }
        let samples = ParkingService.shared.allSamples(for: resort)
        var taken: [ParkNameLayout.Obstacle] = []
        for row in [section.rows[0], section.rows[section.rows.count / 2], section.rows[section.rows.count - 1]] {
            guard let index = line(of: row, in: section, samples: samples) else { continue }
            var a = frame.place(section.lines[index].a), b = frame.place(section.lines[index].b)
            // The left end, or the top one where rows run up and down
            if abs(a.x - b.x) > abs(a.y - b.y) ? a.x > b.x : a.y > b.y { swap(&a, &b) }
            let length = max(hypot(a.x - b.x, a.y - b.y), 1), out = CGPoint(x: (a.x - b.x) / length, y: (a.y - b.y) / length)
            let letters = Lettering(name: row, range: "", size: 14, isNight: isNight, isNumber: true)
            let gap = 9 + abs(out.x) * letters.size.width / 2 + abs(out.y) * letters.size.height / 2
            let at = CGPoint(x: a.x + out.x * gap, y: a.y + out.y * gap)
            letters.draw(at: at)
            let box = CGRect(x: at.x - letters.size.width / 2, y: at.y - letters.size.height / 2, width: letters.size.width, height: letters.size.height)
            taken.append(.init(rect: box.insetBy(dx: -7, dy: -3), weight: 1.4))
        }
        return taken
    }
}

/// A name in the map's lettering, with its rows under it
private struct Lettering {
    private let lines: [(edge: NSAttributedString, fill: NSAttributedString, size: CGSize)]
    let size: CGSize

    init(name: String, range: String, size: CGFloat, isNight: Bool, isNumber: Bool = false) {
        func line(_ text: String, _ font: UIFont) -> (NSAttributedString, NSAttributedString, CGSize) {
            let fill = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(rgb: LotMap.Ink.name(isNight))])
            let halo = UIColor(rgb: LotMap.Ink.halo(isNight))
            let edge = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: halo, .strokeColor: halo, .strokeWidth: 24])
            return (edge, fill, fill.size())
        }
        lines = (name.isEmpty ? [] : [line(name, isNumber ? Self.rounded(size, .bold) : Self.serif(size))])
            + (range.isEmpty ? [] : [line(range, Self.rounded(12, .semibold))])
        self.size = CGSize(width: (lines.map(\.size.width).max() ?? 0) + 4, height: lines.reduce(0) { $0 + $1.size.height } - (lines.count > 1 ? 4 : 0))
    }

    func draw(at middle: CGPoint) {
        var y = middle.y - size.height / 2
        for line in lines {
            let corner = CGPoint(x: middle.x - line.size.width / 2, y: y)
            line.edge.draw(at: corner)
            line.fill.draw(at: corner)
            y += line.size.height - 4
        }
    }

    static func serif(_ size: CGFloat) -> UIFont {
        let plain = UIFont.systemFont(ofSize: size, weight: .bold).fontDescriptor
        let serif = plain.withDesign(.serif) ?? plain
        return UIFont(descriptor: serif.withSymbolicTraits([.traitItalic, .traitBold]) ?? serif, size: size)
    }

    private static func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let plain = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        return UIFont(descriptor: plain.withDesign(.rounded) ?? plain, size: size)
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
