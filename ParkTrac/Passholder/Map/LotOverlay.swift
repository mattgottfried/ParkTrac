import MapKit
import UIKit

/// A parking lot on the main map: the same sections, colors and row lines as Log Parking's picture
/// (`LotMap`), laid over the drawn parks.
final class LotOverlay: NSObject, MKOverlay {
    let lot: LotMap
    /// What it covers, in the lot's meters, with room for the edges
    let box: CGRect
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    static let margin: CGFloat = 8

    init(_ lot: LotMap) {
        self.lot = lot
        box = lot.sections.reduce(CGRect.null) { $0.union($1.box) }.insetBy(dx: -Self.margin, dy: -Self.margin)
        let a = MKMapPoint(lot.coordinate(CGPoint(x: box.minX, y: box.minY)))
        let b = MKMapPoint(lot.coordinate(CGPoint(x: box.maxX, y: box.maxY)))
        boundingMapRect = MKMapRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        coordinate = MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate
    }
}

/// Draws the part of a lot MapKit asks for. Called on several threads at once.
final class LotRenderer: MKOverlayRenderer {
    private let lot: LotOverlay
    var isNight: Bool { didSet { if isNight != oldValue { setNeedsDisplay() } } }
    /// Smaller than this, in screen points for each meter, row lines would only be a gray haze
    private static let linesFrom: CGFloat = 0.16

    init(_ overlay: LotOverlay, isNight: Bool) {
        lot = overlay
        self.isNight = isNight
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let all = rect(for: lot.boundingMapRect), part = rect(for: mapRect), box = lot.box
        let scale = all.width / box.width, point = scale * zoomScale
        guard scale > 0, point > 0 else { return }
        let seen = CGRect(x: (part.minX - all.minX) / scale + box.minX, y: (part.minY - all.minY) / scale + box.minY,
                          width: part.width / scale, height: part.height / scale)
        // From far away an edge can't be wider than the margin, or the lot's sides would be cut off
        let edge = min(1.6 / point, LotOverlay.margin * 1.5)
        context.saveGState()
        context.translateBy(x: all.minX, y: all.minY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        for section in lot.lot.sections where section.box.insetBy(dx: -LotOverlay.margin, dy: -LotOverlay.margin).intersects(seen) {
            LotMap.paint(section, edge: edge, hasLines: point > Self.linesFrom, isNight: isNight, isMine: false, in: context)
        }
        context.restoreGState()
    }
}

/// When a section's name shows on the main map, and where it may go (pure)
enum LotNames {
    /// Screen points for each meter: a section is then about as wide as its name
    static let namesFrom = 0.3
    /// Close enough for the row numbers as well
    static let rowsFrom = 0.8

    /// The middle of a name that made room for something must still be on its own section, or it
    /// would name the one beside it
    /// - Parameters:
    ///   - offset: how far it moved on the screen, in points
    ///   - perMeter: screen points for each meter
    ///   - heading: how far the map is turned, in degrees
    static func isOnItsSection(_ section: LotMap.Section, movedBy offset: CGPoint, perMeter: Double, heading: Double) -> Bool {
        guard offset != .zero, perMeter > 0 else { return true }
        let onGround = offset.applying(CGAffineTransform(rotationAngle: heading * .pi / 180))
        return section.outline.contains(CGPoint(x: section.middle.x + onGround.x / perMeter, y: section.middle.y + onGround.y / perMeter))
    }
}
