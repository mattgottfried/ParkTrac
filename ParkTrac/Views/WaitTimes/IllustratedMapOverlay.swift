import MapKit
import UIKit

/// One park's illustrated map as a MapKit overlay. Geometry is converted to map points once,
/// with a bounding rect per shape so each tile only draws what it touches.
final class IllustratedParkOverlay: NSObject, MKOverlay {
    struct Shape {
        let kind: ParkMapKind
        let rings: [[MKMapPoint]]
        let rect: MKMapRect
        let widthMeters: Double
        let landName: String?
    }

    struct Label {
        let text: String
        let point: MKMapPoint
    }

    let parkName: String
    let resort: String
    let boundary: [[MKMapPoint]]
    let shapes: [Shape]
    let labels: [Label]
    let boundingMapRect: MKMapRect
    let coordinate: CLLocationCoordinate2D
    /// Map points per metre at this park's latitude
    let mapPointsPerMeter: Double

    init(park: ParkMapPark) {
        func points(_ flat: [Int]) -> [MKMapPoint] { ParkMapGeometry.coordinates(flat).map(MKMapPoint.init) }
        func bounds(_ rings: [[MKMapPoint]]) -> MKMapRect {
            var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
            for ring in rings { for p in ring {
                minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y)
            } }
            guard minX.isFinite else { return .null }
            return MKMapRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        parkName = park.name
        resort = park.resort
        boundary = park.boundary.map(points)
        shapes = park.features.compactMap { f in
            guard let kind = ParkMapKind(rawValue: f.k) else { return nil }
            let rings = f.g.map(points).filter { $0.count >= 2 }
            guard !rings.isEmpty else { return nil }
            return Shape(kind: kind, rings: rings, rect: bounds(rings), widthMeters: f.w ?? 4, landName: f.n)
        }
        labels = park.labels.map {
            Label(text: $0.t, point: MKMapPoint(CLLocationCoordinate2D(latitude: Double($0.lat) / 1e6,
                                                                       longitude: Double($0.lon) / 1e6)))
        }
        let rect = bounds(boundary)
        // Pad so walkway casings and labels at the edge aren't clipped
        boundingMapRect = rect.insetBy(dx: -rect.width * 0.05, dy: -rect.height * 0.05)
        coordinate = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        mapPointsPerMeter = MKMapPointsPerMeterAtLatitude(coordinate.latitude)
        super.init()
    }
}

/// Draws an `IllustratedParkOverlay`: sand ground, tinted lands, gardens and trees, water with a
/// light shoreline, cased cream walkways, buildings with a soft drop shadow, coaster track, and
/// land names with a white halo. Widths are in metres where the real world has a width
/// (walkways), screen points otherwise.
final class IllustratedParkRenderer: MKOverlayRenderer {
    private var park: IllustratedParkOverlay { overlay as! IllustratedParkOverlay }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let park = self.park
        let zs = Double(zoomScale)
        // Screen points → renderer units (1 renderer unit = 1 map point here)
        func pt(_ screenPoints: Double) -> CGFloat { CGFloat(screenPoints / zs) }
        let metersPerPoint = 1 / (park.mapPointsPerMeter * zs)
        let tile = mapRect.insetBy(dx: -mapRect.width * 0.1, dy: -mapRect.height * 0.1)

        func path(_ rings: [[MKMapPoint]], closed: Bool) -> CGPath {
            let p = CGMutablePath()
            for ring in rings {
                guard let first = ring.first else { continue }
                p.move(to: point(for: first))
                for m in ring.dropFirst() { p.addLine(to: point(for: m)) }
                if closed { p.closeSubpath() }
            }
            return p
        }
        func fill(_ p: CGPath, _ color: UIColor) {
            context.addPath(p); context.setFillColor(color.cgColor); context.fillPath(using: .evenOdd)
        }
        func stroke(_ p: CGPath, _ color: UIColor, width: CGFloat, dash: [CGFloat]? = nil) {
            context.addPath(p)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width)
            context.setLineCap(.round); context.setLineJoin(.round)
            if let dash { context.setLineDash(phase: 0, lengths: dash) } else { context.setLineDash(phase: 0, lengths: []) }
            context.strokePath()
        }

        // Ground: covers Apple's base map inside the park; everything else stays inside it
        let ground = path(park.boundary, closed: true)
        fill(ground, IllustratedMapStyle.ground)
        context.saveGState()
        context.addPath(ground)
        context.clip(using: .evenOdd)

        let visible = park.shapes.filter { $0.rect.intersects(tile) }
        let showTrack = ParkMapZoomRules.showsTrack(metersPerPoint: metersPerPoint)

        for kind in ParkMapKind.allCases {
            let shapes = visible.filter { $0.kind == kind }
            guard !shapes.isEmpty else { continue }
            switch kind {
            case .land:
                for s in shapes {
                    fill(path(s.rings, closed: true),
                         IllustratedMapStyle.landColor(s.landName ?? "").withAlphaComponent(IllustratedMapStyle.landAlpha))
                }
            case .green:
                for s in shapes { fill(path(s.rings, closed: true), IllustratedMapStyle.green) }
            case .trees:
                for s in shapes {
                    let p = path(s.rings, closed: true)
                    fill(p, IllustratedMapStyle.trees)
                    stroke(p, IllustratedMapStyle.treesEdge, width: pt(1.5))
                }
            case .water:
                for s in shapes {
                    let p = path(s.rings, closed: true)
                    stroke(p, IllustratedMapStyle.waterEdge, width: pt(5))
                    fill(p, IllustratedMapStyle.water)
                }
            case .stream:
                for s in shapes {
                    stroke(path(s.rings, closed: false), IllustratedMapStyle.water,
                           width: max(CGFloat(4 * park.mapPointsPerMeter), pt(1.5)))
                }
            case .plaza:
                for s in shapes {
                    let p = path(s.rings, closed: true)
                    stroke(p, IllustratedMapStyle.pathCasing, width: pt(1.5))
                    fill(p, IllustratedMapStyle.plaza)
                }
            case .service:
                for s in shapes {
                    stroke(path(s.rings, closed: false), IllustratedMapStyle.service,
                           width: pt(ParkMapZoomRules.pathWidthPoints(widthMeters: s.widthMeters,
                                                                      metersPerPoint: metersPerPoint)))
                }
            case .path:
                // Two passes so casings never cut across junctions
                let paths = shapes.map { (path($0.rings, closed: false),
                                          ParkMapZoomRules.pathWidthPoints(widthMeters: $0.widthMeters,
                                                                           metersPerPoint: metersPerPoint)) }
                for (p, w) in paths { stroke(p, IllustratedMapStyle.pathCasing, width: pt(w + 1.6)) }
                for (p, w) in paths { stroke(p, IllustratedMapStyle.path, width: pt(w)) }
            case .building, .attraction:
                let fillColor = kind == .attraction ? IllustratedMapStyle.attraction : IllustratedMapStyle.building
                let edge = kind == .attraction ? IllustratedMapStyle.attractionEdge : IllustratedMapStyle.buildingEdge
                let paths = shapes.map { path($0.rings, closed: true) }
                context.saveGState()
                context.translateBy(x: pt(1.5), y: pt(1.5))
                for p in paths { fill(p, IllustratedMapStyle.shadow) }
                context.restoreGState()
                for p in paths {
                    fill(p, fillColor)
                    stroke(p, edge, width: pt(0.8))
                }
            case .track:
                guard showTrack else { continue }
                for s in shapes {
                    stroke(path(s.rings, closed: false), IllustratedMapStyle.track, width: pt(1.6))
                }
            case .rail:
                guard showTrack else { continue }
                for s in shapes {
                    stroke(path(s.rings, closed: false), IllustratedMapStyle.rail, width: pt(1.4), dash: [pt(4), pt(3)])
                }
            }
        }

        context.restoreGState()

        // Park edge
        stroke(ground, IllustratedMapStyle.groundEdge, width: pt(2))

        // Land names
        guard ParkMapZoomRules.showsLandLabels(metersPerPoint: metersPerPoint), !park.labels.isEmpty else { return }
        let fontSize = pt(12)
        let base = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: fontSize) } ?? base
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let maxWidth = pt(120)
        let tileRect = rect(for: mapRect)

        UIGraphicsPushContext(context)
        for label in park.labels {
            let text = label.text.uppercased()
            let center = point(for: label.point)
            let fillAttrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: IllustratedMapStyle.labelText, .paragraphStyle: paragraph, .kern: pt(0.6),
            ]
            let size = (text as NSString).boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                                       options: [.usesLineFragmentOrigin], attributes: fillAttrs,
                                                       context: nil).size
            let box = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                             width: size.width, height: size.height)
            guard box.insetBy(dx: -pt(4), dy: -pt(4)).intersects(tileRect) else { continue }
            var haloAttrs = fillAttrs
            haloAttrs[.foregroundColor] = IllustratedMapStyle.labelHalo
            haloAttrs[.strokeColor] = IllustratedMapStyle.labelHalo
            haloAttrs[.strokeWidth] = 10.0   // percent of font size, outline only
            (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin], attributes: haloAttrs, context: nil)
            (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin], attributes: fillAttrs, context: nil)
        }
        UIGraphicsPopContext()
    }
}
