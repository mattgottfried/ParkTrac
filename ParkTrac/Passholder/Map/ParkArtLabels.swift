import MapKit
import SwiftUI
import UIKit

/// Keeps the drawn map's names readable however it's turned: a name stays on its spot unless a pin,
/// a landmark or another name is in the way. Then it slides over a little, or hides (pure).
enum ParkNameLayout {
    struct Name {
        let id: String
        let center: CGPoint
        let size: CGSize
        /// Where it may move to, as an offset. Nil is anywhere.
        var allows: ((CGPoint) -> Bool)? = nil
    }
    /// Something a name shouldn't cover, and how much it matters
    struct Obstacle { let rect: CGRect; let weight: CGFloat }
    struct Place: Equatable { var offset: CGPoint; var isShown: Bool }

    /// Every 10 points up to about 60 away, nearest first
    private static let tries: [(by: CGPoint, price: CGFloat)] = {
        let steps: [CGFloat] = Array(stride(from: -60, through: 60, by: 10))
        var found: [(by: CGPoint, price: CGFloat)] = []
        for x in steps {
            for y in steps {
                let away: CGFloat = hypot(x, y)
                if away <= 62 { found.append((by: CGPoint(x: x, y: y), price: away / 900)) }
            }
        }
        return found.sorted { $0.price < $1.price }
    }()

    /// - Parameter previous: where each name was, so they don't jump about while the map turns
    static func places(_ names: [Name], around obstacles: [Obstacle], width: CGFloat, previous: [String: CGPoint]) -> [String: Place] {
        var taken = obstacles
        var places: [String: Place] = [:]
        for name in names {
            let half = name.size.width / 2, area = max(name.size.width * name.size.height, 1)
            func box(_ by: CGPoint) -> CGRect {
                var x = name.center.x + by.x
                // A name near the side of the screen moves in, so all of it can be read
                if name.center.x > -40, name.center.x < width + 40, name.size.width < width - 8 { x = min(max(x, half + 4), width - 4 - half) }
                return CGRect(x: x - half, y: name.center.y + by.y - name.size.height / 2, width: name.size.width, height: name.size.height)
            }
            func cost(_ by: CGPoint) -> CGFloat {
                let b = box(by)
                if let allows = name.allows, !allows(CGPoint(x: b.midX - name.center.x, y: by.y)) { return 1_000 }
                return taken.reduce(0) { sum, other in
                    let shared = b.intersection(other.rect)
                    return shared.isNull ? sum : sum + shared.width * shared.height * other.weight
                } / area
            }
            var best = previous[name.id] ?? .zero
            var least = cost(best)
            // Back to its own spot as soon as that's clear
            if best != .zero, cost(.zero) <= 0.03 { best = .zero; least = 0 }
            if least > 0.03 {
                var found = best, lowest = least - 0.01
                // Nearest first, so once the way there alone costs more, nothing better is left
                for (by, price) in tries {
                    guard price < lowest else { break }
                    let new = cost(by) + price
                    if new < lowest { lowest = new; found = by }
                }
                best = found
                least = cost(best)
            }
            let b = box(best)
            // Never half a name at the side of the screen
            let isWhole = b.minX >= -2 && b.maxX <= width + 2
            let isShown = least < 0.16 && isWhole
            if isShown { taken.append(Obstacle(rect: b, weight: 1.6)) }
            places[name.id] = Place(offset: CGPoint(x: b.midX - name.center.x, y: best.y), isShown: isShown)
        }
        return places
    }
}

/// When the illustrated landmarks show, by how many screen points one of a drawing's units takes;
/// 1.17 is the whole park on the screen (pure). Closer in they'd cover the paths, so they go.
enum ParkLandmarks {
    static let wholePark = 1.17
    /// A backdrop shows a whole resort, and only while you're looking at all of it, so its landmarks
    /// never need to go: SeaWorld's parks fill the screen at 3 or 4.
    static func show(at size: Double, isBackdrop: Bool) -> Bool { size > 0.45 && (isBackdrop || size < wholePark * 1.6) }
    /// A park's stop growing once all of it is on the screen
    static func scale(at size: Double, isBackdrop: Bool) -> Double { min(size, isBackdrop ? wholePark * 3.5 : wholePark) }
}

/// A name, a landmark or a restroom on the drawn map. They're laid on top of the drawing, so they
/// stay upright when the map turns.
final class ParkLabelAnnotation: NSObject, MKAnnotation {
    enum Kind { case name, landmark, restroom }
    let kind: Kind
    let spot: ParkArt.Spot
    let park: String
    /// A whole park's, for when you're looking at the whole resort
    let isBackdrop: Bool
    let coordinate: CLLocationCoordinate2D
    /// The parking section it names
    let section: LotMap.Section?
    /// That section's rows, "301–310"
    var rows: String { section?.range ?? "" }
    var id: String { "\(park)|\(spot.name)" }

    init(_ kind: Kind, _ spot: ParkArt.Spot, in art: ParkArt) {
        self.kind = kind
        self.spot = spot
        park = art.key
        isBackdrop = art.isBackdrop
        coordinate = art.mapPoint(spot.x, spot.y).coordinate
        section = nil
    }

    /// A parking section's name
    init(_ section: LotMap.Section, in lot: LotMap) {
        kind = .name
        spot = .init(name: section.name, x: 0, y: 0, size: 12.5)
        park = "lot:" + lot.lot.name
        isBackdrop = false
        coordinate = lot.coordinate(section.middle)
        self.section = section
    }

    static func all(in art: ParkArt) -> [ParkLabelAnnotation] {
        art.landmarks.map { .init(.landmark, $0, in: art) } + art.restrooms.map { .init(.restroom, $0, in: art) } + art.names.map { .init(.name, $0, in: art) }
    }
}

final class ParkLabelView: MKAnnotationView {
    static let reuseID = "ParkLabelView"
    private let name = OutlinedLabel(), picture = UIImageView()
    private(set) var nameSize = CGSize.zero
    private var pictureSide: CGFloat = 0
    private var showsRows = false

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // Taps go to the pins and the map
        isUserInteractionEnabled = false
        isEnabled = false
        canShowCallout = false
        displayPriority = .required
        collisionMode = .none
        frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        addSubview(name)
        alpha = 0
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (view: ParkLabelView, _: UITraitCollection) in
            view.setUp()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var annotation: MKAnnotation? { didSet { showsRows = false; setUp() } }

    /// A parking section's row numbers, under its name
    func show(rows: Bool) {
        guard rows != showsRows else { return }
        showsRows = rows
        setUp()
    }

    private func setUp() {
        guard let label = annotation as? ParkLabelAnnotation else { return }
        name.isHidden = label.kind != .name
        // Official land names can be long: the drawing says where they break
        name.numberOfLines = 0
        name.textAlignment = .center
        picture.isHidden = label.kind == .name
        picture.transform = .identity
        picture.backgroundColor = nil
        switch label.kind {
        case .name:
            zPriority = MKAnnotationViewZPriority(rawValue: 150)
            let isNight = traitCollection.userInterfaceStyle == .dark
            name.text = showsRows && !label.rows.isEmpty ? label.spot.name + "\n" + label.rows : label.spot.name
            name.font = Self.font(label.spot.size * 1.17)
            name.textColor = isNight ? UIColor(red: 1, green: 0.945, blue: 0.812, alpha: 1) : UIColor(red: 0.133, green: 0.208, blue: 0.369, alpha: 1)
            name.halo = isNight ? UIColor(red: 0.071, green: 0.106, blue: 0.2, alpha: 1) : UIColor(red: 1, green: 0.976, blue: 0.925, alpha: 1)
            // Not sizeToFit: it keeps the last name's width and breaks this one in the middle of a word
            name.bounds.size = name.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
            nameSize = name.bounds.size
            name.center = .zero
        case .landmark:
            zPriority = MKAnnotationViewZPriority(rawValue: 100)
            picture.image = UIImage(named: "Landmarks/" + label.spot.name)
            pictureSide = 0
        case .restroom:
            zPriority = MKAnnotationViewZPriority(rawValue: 120)
            picture.image = UIImage(systemName: "toilet.circle.fill", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [.white, UIColor(red: 0.29, green: 0.44, blue: 0.79, alpha: 1)]))
            picture.frame = CGRect(x: -11, y: -11, width: 22, height: 22)
        }
        isAccessibilityElement = label.kind != .landmark
        accessibilityLabel = label.section == nil ? label.spot.name.replacingOccurrences(of: "\n", with: " ")
            : label.spot.name + " parking" + (label.rows.isEmpty ? "" : ", rows " + label.rows)
        accessibilityTraits = .staticText
    }

    private static func font(_ size: CGFloat) -> UIFont {
        let plain = UIFont.systemFont(ofSize: size, weight: .bold).fontDescriptor
        let serif = plain.withDesign(.serif) ?? plain
        let font = UIFont(descriptor: serif.withSymbolicTraits([.traitItalic, .traitBold]) ?? serif, size: size)
        return UIFontMetrics(forTextStyle: .caption1).scaledFont(for: font, maximumPointSize: size * 1.3)
    }

    func placeName(_ place: ParkNameLayout.Place, animated: Bool) {
        let move = CGAffineTransform(translationX: place.offset.x, y: place.offset.y), shown: CGFloat = place.isShown ? 1 : 0
        guard name.transform != move || alpha != shown else { return }
        UIView.animate(withDuration: animated ? 0.2 : 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.name.transform = move
            self.alpha = shown
        }
    }

    func show(landmark isShown: Bool) {
        let shown: CGFloat = isShown ? 1 : 0
        guard alpha != shown else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = shown }
    }

    /// A landmark stands on its spot and grows with the map up to a point. While the map moves it's only
    /// stretched; once it settles it's drawn again at its real size, so it's sharp.
    func resize(side: CGFloat, hasSettled: Bool) {
        if hasSettled || pictureSide == 0 {
            guard abs(side - pictureSide) > 0.5 || picture.transform != .identity else { return }
            pictureSide = side
            picture.transform = .identity
            // The picture's feet are three quarters of the way down
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.75)
            picture.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            picture.center = .zero
        } else {
            picture.transform = CGAffineTransform(scaleX: side / pictureSide, y: side / pictureSide)
        }
    }
}

/// Text with a soft edge, so it reads on any color
private final class OutlinedLabel: UILabel {
    var halo = UIColor.white { didSet { setNeedsDisplay() } }
    private var edge: CGFloat { font.pointSize * 0.27 }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = super.sizeThatFits(size)
        return CGSize(width: ceil(text.width + edge * 2), height: ceil(text.height + edge))
    }

    override func drawText(in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let inside = rect.insetBy(dx: edge, dy: edge / 2), color = textColor
        context.setLineWidth(edge)
        context.setLineJoin(.round)
        context.setTextDrawingMode(.stroke)
        textColor = halo
        super.drawText(in: inside)
        context.setTextDrawingMode(.fill)
        textColor = color
        super.drawText(in: inside)
    }
}

/// Appears once the map is turned. Tapping it turns the map back to north.
final class MapCompassButton: UIButton {
    private let needle = CAShapeLayer(), tail = CAShapeLayer()
    static let side: CGFloat = 44

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        backgroundColor = UIColor(Theme.navy)
        layer.cornerRadius = Self.side / 2
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        for (shape, tip, color) in [(needle, -15.0, UIColor(red: 1, green: 0.42, blue: 0.37, alpha: 1)), (tail, 15.0, .white)] {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: tip))
            path.addLine(to: CGPoint(x: 5, y: 0))
            path.addLine(to: CGPoint(x: -5, y: 0))
            path.close()
            shape.path = path.cgPath
            shape.fillColor = color.cgColor
            shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer.addSublayer(shape)
        }
        accessibilityLabel = "Turn the map back to north"
        alpha = 0
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func point(north heading: CLLocationDirection) {
        let turned = min(heading, 360 - heading)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let turn = CATransform3DMakeRotation(-heading * .pi / 180, 0, 0, 1)
        needle.transform = turn
        tail.transform = turn
        CATransaction.commit()
        let show = turned > 0.5
        guard show == isHidden else { return }
        isHidden = false
        UIView.animate(withDuration: 0.2, animations: { self.alpha = show ? 1 : 0 }) { _ in self.isHidden = self.alpha == 0 }
    }
}
