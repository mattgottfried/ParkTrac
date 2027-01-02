import CoreGraphics
import Foundation
import MapKit

/// A park drawn in our own style from OpenStreetMap shapes. It's kept as shapes, not a picture, so
/// it stays sharp at any zoom, and one file holds the day and the night colors. Made by
/// `tools/park-art`; positions are in drawing units from the middle of the canvas.
final class ParkArt {
    struct Spot: Decodable, Equatable { let name: String; let x: Double; let y: Double; let size: Double }

    struct Layer {
        enum Kind: String, Decodable { case rect, fill, both, line, water, glow, tree, lamp }
        let kind: Kind
        /// Places in `colors`
        let colors: [Int]
        let isInPark: Bool
        let offset: CGPoint
        let width: CGFloat
        let dash: [CGFloat]
        let nightOnly: Bool
        let shapes: [Shape]
    }

    struct Shape {
        /// nil for a tree, a lamp or a land's glow, which are circles
        let path: CGPath?
        let box: CGRect
        let color: Int
    }

    private struct Header: Decodable {
        struct Style: Decodable {
            let kind: Layer.Kind, colors: [Int], clip: Bool, dx: Double, dy: Double, width: Double, dash: [Double], night: Bool, count: Int
        }
        /// "disney", "universal" or "seaworld"
        let resort: String?
        /// Everything around the parks, rather than a park
        let backdrop: Bool?
        let name: String, lat: Double, lon: Double, unitX: Double, unitY: Double, half: Double, grid: Double
        let waterTop: Double, waterBottom: Double
        let colors: [[[Int]]], layers: [Style], names: [Spot], marks: [Spot], restrooms: [Spot]
    }

    let name: String
    let resort: ParkGroup
    /// What's around the resort's parks: it shows their names when you're zoomed out
    let isBackdrop: Bool
    /// What's around a resort can be called the same as one of its parks
    var key: String { isBackdrop ? "around " + name : name }
    let center: CLLocationCoordinate2D
    /// Map points in one drawing unit
    let unit: CGSize
    /// Half the canvas's side
    let half: CGFloat
    let water: ClosedRange<CGFloat>
    let day: [CGColor], night: [CGColor]
    let layers: [Layer]
    let park: CGPath
    let names: [Spot], landmarks: [Spot], restrooms: [Spot]

    /// nil if the file can't be read: the park then shows on Apple's map
    init?(data: Data) {
        guard let raw = try? (data as NSData).decompressed(using: .zlib) as Data, raw.count > 4 else { return nil }
        var bytes = Bytes(raw)
        guard let size = bytes.count32(), let json = bytes.take(size),
              let header = try? JSONDecoder().decode(Header.self, from: json), header.grid > 0,
              let park = bytes.path(grid: header.grid, closed: true) else { return nil }
        var layers: [Layer] = []
        for style in header.layers {
            var shapes: [Shape] = []
            shapes.reserveCapacity(style.count)
            if style.kind != .rect {
                for _ in 0..<style.count {
                    switch style.kind {
                    case .tree, .lamp, .glow:
                        guard let x = bytes.int16(), let y = bytes.int16(), let r = bytes.int16(), let color = bytes.int16() else { return nil }
                        let radius = Double(r) / header.grid
                        shapes.append(Shape(path: nil, box: CGRect(x: Double(x) / header.grid - radius, y: Double(y) / header.grid - radius,
                                                                   width: radius * 2, height: radius * 2), color: Int(color)))
                    default:
                        guard let path = bytes.path(grid: header.grid, closed: style.kind != .line) else { return nil }
                        shapes.append(Shape(path: path, box: path.boundingBoxOfPath.insetBy(dx: -style.width, dy: -style.width), color: 0))
                    }
                }
            }
            guard style.colors.allSatisfy(header.colors.indices.contains) else { return nil }
            layers.append(Layer(kind: style.kind, colors: style.colors, isInPark: style.clip, offset: CGPoint(x: style.dx, y: style.dy),
                                width: style.width, dash: style.dash.map { CGFloat($0) }, nightOnly: style.night, shapes: shapes))
        }
        func palette(_ index: Int) -> [CGColor] {
            header.colors.map { pair in
                let c = pair[index].map { CGFloat($0) / 255 }
                return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
            }
        }
        guard header.colors.allSatisfy({ $0.count == 2 && $0.allSatisfy { $0.count == 4 } }) else { return nil }
        name = header.name
        switch header.resort {
        case "universal": resort = .universal
        case "seaworld":  resort = .seaworld
        default:          resort = .disney
        }
        isBackdrop = header.backdrop ?? false
        center = CLLocationCoordinate2D(latitude: header.lat, longitude: header.lon)
        unit = CGSize(width: header.unitX, height: header.unitY)
        half = header.half
        water = header.waterTop...header.waterBottom
        day = palette(0)
        night = palette(1)
        self.layers = layers
        self.park = park
        names = header.names
        landmarks = header.marks
        restrooms = header.restrooms
    }

    func mapPoint(_ x: Double, _ y: Double) -> MKMapPoint {
        let middle = MKMapPoint(center)
        return MKMapPoint(x: middle.x + x * unit.width, y: middle.y + y * unit.height)
    }

    var mapRect: MKMapRect {
        let corner = mapPoint(-half, -half)
        return MKMapRect(x: corner.x, y: corner.y, width: half * 2 * unit.width, height: half * 2 * unit.height)
    }

    // MARK: Loading

    static let files = ["mk", "epcot", "dhs", "dak", "typhoon", "blizzard", "disney-back", "universal", "epic", "universal-back", "seaworld", "seaworld-back"]

    static func load(_ file: String, in bundle: Bundle = .main) -> ParkArt? {
        bundle.url(forResource: file, withExtension: "parkart").flatMap { try? Data(contentsOf: $0) }.flatMap(ParkArt.init)
    }

    /// Read once, off the main thread, all at the same time
    static let all = Task.detached(priority: .userInitiated) {
        await withTaskGroup(of: (Int, ParkArt?).self) { group in
            for (index, file) in files.enumerated() { group.addTask { (index, load(file)) } }
            var found = [ParkArt?](repeating: nil, count: files.count)
            for await (index, art) in group { found[index] = art }
            return found.compactMap { $0 }
        }
    }

    private struct Bytes {
        private let data: [UInt8]
        private var at = 0
        init(_ data: Data) { self.data = [UInt8](data) }

        mutating func count16() -> Int? {
            guard at + 2 <= data.count else { return nil }
            defer { at += 2 }
            return Int(data[at]) | Int(data[at + 1]) << 8
        }
        mutating func int16() -> Int16? { count16().map { Int16(bitPattern: UInt16($0)) } }
        mutating func count32() -> Int? {
            guard let low = count16(), let high = count16() else { return nil }
            return low | high << 16
        }
        mutating func take(_ count: Int) -> Data? {
            guard count >= 0, at + count <= data.count else { return nil }
            defer { at += count }
            return Data(data[at..<(at + count)])
        }
        /// Its outline, then any holes
        mutating func path(grid: Double, closed: Bool) -> CGPath? {
            guard let rings = count16() else { return nil }
            let path = CGMutablePath()
            for _ in 0..<rings {
                guard let count = count16() else { return nil }
                for index in 0..<count {
                    guard let x = int16(), let y = int16() else { return nil }
                    let point = CGPoint(x: Double(x) / grid, y: Double(y) / grid)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                if closed, count > 0 { path.closeSubpath() }
            }
            return path
        }
    }
}

// MARK: - On the map

final class ParkArtOverlay: NSObject, MKOverlay {
    let art: ParkArt
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect

    init(_ art: ParkArt) {
        self.art = art
        coordinate = art.center
        boundingMapRect = art.mapRect
    }
}

/// Draws the part of the park MapKit asks for, at the zoom it asks for. Called on several threads at once.
final class ParkArtRenderer: MKOverlayRenderer {
    private let art: ParkArt
    var isNight: Bool { didSet { if isNight != oldValue { setNeedsDisplay() } } }

    init(_ overlay: ParkArtOverlay, isNight: Bool) {
        art = overlay.art
        self.isNight = isNight
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let all = rect(for: overlay.boundingMapRect), part = rect(for: mapRect)
        let scaleX = all.width / (art.half * 2), scaleY = all.height / (art.half * 2)
        guard scaleX > 0, scaleY > 0 else { return }
        context.saveGState()
        context.translateBy(x: all.midX, y: all.midY)
        context.scaleBy(x: scaleX, y: scaleY)
        let seen = CGRect(x: (part.minX - all.midX) / scaleX, y: (part.minY - all.midY) / scaleY, width: part.width / scaleX, height: part.height / scaleY)
        art.drawMelting(seen, isNight: isNight, in: context)
        context.restoreGState()
    }
}

extension ParkArt {
    /// The drawing melts into what's under it over this many units
    private static let edge: CGFloat = 70

    /// `draw`, with soft edges
    func drawMelting(_ seen: CGRect, isNight: Bool, in context: CGContext) {
        let inner = half - Self.edge
        if CGRect(x: -inner, y: -inner, width: inner * 2, height: inner * 2).contains(seen) {
            draw(seen, isNight: isNight, in: context)
        } else if seen.intersects(CGRect(x: -half, y: -half, width: half * 2, height: half * 2)) {
            // MapKit draws every overlay onto one picture, so the fade needs a layer of its own:
            // otherwise it also rubs out the drawing underneath
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(seen, isNight: isNight, in: context)
            fadeEdges(in: context)
            context.endTransparencyLayer()
        }
    }

    private func fadeEdges(in context: CGContext) {
        let inner = half - Self.edge
        guard let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                    colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) else { return }
        context.setBlendMode(.destinationOut)
        for (from, to) in [(CGPoint(x: -half, y: 0), CGPoint(x: -inner, y: 0)), (CGPoint(x: half, y: 0), CGPoint(x: inner, y: 0)),
                           (CGPoint(x: 0, y: -half), CGPoint(x: 0, y: -inner)), (CGPoint(x: 0, y: half), CGPoint(x: 0, y: inner))] {
            context.drawLinearGradient(fade, start: from, end: to, options: .drawsBeforeStartLocation)
        }
    }

    /// Draws everything that touches `seen`, in drawing units
    func draw(_ seen: CGRect, isNight: Bool, in context: CGContext) {
        let canvas = CGRect(x: -half, y: -half, width: half * 2, height: half * 2)
        guard seen.intersects(canvas) else { return }
        let colors = isNight ? night : day
        let space = CGColorSpace(name: CGColorSpace.sRGB)
        context.clip(to: canvas)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for layer in layers where isNight || !layer.nightOnly {
            let near = seen.offsetBy(dx: -layer.offset.x, dy: -layer.offset.y)
            let shapes = layer.shapes.filter { $0.box.intersects(near) }
            guard layer.kind == .rect || !shapes.isEmpty else { continue }
            context.saveGState()
            if layer.isInPark {
                context.addPath(park)
                context.clip(using: .evenOdd)
            }
            context.translateBy(x: layer.offset.x, y: layer.offset.y)
            switch layer.kind {
            case .rect:
                context.setFillColor(colors[layer.colors[0]])
                context.fill(seen.intersection(canvas))
            case .fill, .both:
                context.setFillColor(colors[layer.colors[0]])
                if layer.kind == .both { context.setStrokeColor(colors[layer.colors[1]]); context.setLineWidth(layer.width) }
                for shape in shapes {
                    guard let path = shape.path else { continue }
                    context.addPath(path)
                    context.fillPath(using: .evenOdd)
                    if layer.kind == .both { context.addPath(path); context.strokePath() }
                }
            case .line:
                context.setStrokeColor(colors[layer.colors[0]])
                context.setLineWidth(layer.width)
                if !layer.dash.isEmpty { context.setLineDash(phase: 0, lengths: layer.dash) }
                for case let path? in shapes.map(\.path) { context.addPath(path) }
                context.strokePath()
            case .water:
                guard let gradient = CGGradient(colorsSpace: space, colors: layer.colors.map { colors[$0] } as CFArray, locations: nil) else { break }
                for case let path? in shapes.map(\.path) {
                    context.saveGState()
                    context.addPath(path)
                    context.clip(using: .evenOdd)
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: water.lowerBound), end: CGPoint(x: 0, y: water.upperBound),
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                    context.restoreGState()
                }
            case .glow, .lamp:
                let color = colors[layer.colors[0]]
                guard let clear = color.copy(alpha: 0), let gradient = CGGradient(colorsSpace: space, colors: [color, clear] as CFArray, locations: [0, 1]) else { break }
                for shape in shapes {
                    let middle = CGPoint(x: shape.box.midX, y: shape.box.midY)
                    context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: shape.box.width / 2, options: [])
                    if layer.kind == .lamp {
                        context.setFillColor(colors[layer.colors[1]])
                        context.fillEllipse(in: CGRect(x: middle.x - 0.8, y: middle.y - 0.8, width: 1.6, height: 1.6))
                    }
                }
            case .tree:
                let shade = colors[layer.colors[0]], light = colors[layer.colors[2]]
                for shape in shapes {
                    let b = shape.box, r = b.width / 2
                    context.setFillColor(shade)
                    context.fillEllipse(in: CGRect(x: b.minX + 1, y: b.midY + 1.5 - r * 0.85, width: b.width, height: b.height * 0.85))
                    context.setFillColor(colors[shape.color])
                    context.fillEllipse(in: b)
                    context.setFillColor(light)
                    context.fillEllipse(in: CGRect(x: b.midX - r * 0.75, y: b.midY - r * 0.8, width: r * 0.9, height: r * 0.9))
                }
            }
            context.restoreGState()
        }
    }
}
