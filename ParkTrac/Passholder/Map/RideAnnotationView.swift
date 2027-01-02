import MapKit
import SwiftUI
import UIKit

extension MapPin.Tint {
    var color: UIColor {
        switch self {
        case .short:   return UIColor(red: 0.13, green: 0.65, blue: 0.36, alpha: 1)
        case .medium:  return UIColor(red: 0.98, green: 0.74, blue: 0.10, alpha: 1)
        case .long:    return UIColor(red: 0.86, green: 0.21, blue: 0.20, alpha: 1)
        case .neutral: return .systemGray
        case .down:    return UIColor(red: 0.95, green: 0.50, blue: 0.10, alpha: 1)
        case .closed:  return .systemGray2
        case .walk:    return UIColor(red: 0.05, green: 0.58, blue: 0.62, alpha: 1)
        }
    }
}

/// A ride's pin. Large and navy for your plan and Must-Dos, a white chip for the rest, and a dot
/// where a chip wouldn't fit.
final class RideAnnotationView: MKAnnotationView, UIContextMenuInteractionDelegate {
    static let reuseID = "RideAnnotationView"

    private let shape = CAShapeLayer(), track = CAShapeLayer(), ring = CAShapeLayer()
    private let label = UILabel(), badge = UILabel(), nameTag = UILabel()

    var onTap: (() -> Void)?
    /// Long-press menu (same actions as the ride card's context menu), built on demand
    var menuProvider: (() -> UIMenu?)?
    /// What's drawn now
    private var shown: (pin: MapPin, size: MapPinSize)?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isOpaque = false
        backgroundColor = .clear
        for line in [track, ring] { line.fillColor = nil; line.lineWidth = 4; line.lineCap = .round }
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.28
        shape.shadowRadius = 3
        shape.shadowOffset = CGSize(width: 0, height: 2)
        [shape, track, ring].forEach(layer.addSublayer)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize: 12, weight: .heavy)
        badge.layer.cornerRadius = 10
        badge.layer.borderWidth = 1.5
        badge.layer.borderColor = UIColor.white.cgColor
        badge.clipsToBounds = true
        nameTag.textAlignment = .center
        nameTag.font = .systemFont(ofSize: 13, weight: .bold)
        nameTag.backgroundColor = UIColor(Theme.gold)
        nameTag.textColor = UIColor(Theme.deepNavy)
        nameTag.layer.cornerRadius = 11
        nameTag.clipsToBounds = true
        [label, badge, nameTag].forEach(addSubview)
        displayPriority = .required

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = "Shows wait predictions and details"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: RideAnnotationView, _: UITraitCollection) in
            if let shown = view.shown { view.draw(shown.pin, shown.size) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        shown = nil
    }

    private static var chipFont: UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 14, weight: .bold), maximumPointSize: 19)
    }

    static func chipWidth(_ text: String) -> CGFloat {
        max(34, ceil((text as NSString).size(withAttributes: [.font: chipFont]).width) + 16)
    }

    func configure(_ pin: MapPin, size: MapPinSize) {
        if let shown, shown.pin == pin, shown.size == size { return }
        draw(pin, size)
    }

    private func draw(_ pin: MapPin, _ size: MapPinSize) {
        shown = (pin, size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let color = pin.tint.color
        badge.isHidden = true
        nameTag.isHidden = true
        label.isHidden = size == .dot
        track.isHidden = size != .full
        ring.isHidden = size != .full
        label.text = pin.text
        alpha = pin.isDimmed ? 0.35 : 1

        switch size {
        case .full:   drawFull(pin, color)
        case .chip:
            let box = CGSize(width: Self.chipWidth(pin.text), height: MapPinLayout.chipHeight)
            bounds = CGRect(origin: .zero, size: box)
            centerOffset = .zero
            let path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: box.height / 2).cgPath
            shape.path = path
            shape.shadowPath = path
            shape.fillColor = UIColor(Theme.card).resolvedColor(with: traitCollection).cgColor
            shape.strokeColor = color.cgColor
            shape.lineWidth = 2.5
            label.font = Self.chipFont
            label.textColor = .label
            label.frame = bounds.insetBy(dx: 5, dy: 2)
        case .dot:
            // A small dot, with room around it for a finger
            bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
            centerOffset = .zero
            let path = UIBezierPath(ovalIn: CGRect(x: 9, y: 9, width: 12, height: 12)).cgPath
            shape.path = path
            shape.shadowPath = path
            shape.fillColor = color.cgColor
            shape.strokeColor = UIColor.white.cgColor
            shape.lineWidth = 1.5
        }

        zPriority = MKAnnotationViewZPriority(rawValue: pin.badge == .next ? 900 : size == .full ? 700 : size == .chip ? 500 : 200)
        accessibilityLabel = pin.name
        accessibilityValue = pin.spoken
    }

    private func drawFull(_ pin: MapPin, _ color: UIColor) {
        let d = MapPinLayout.fullDiameter, tip = MapPinLayout.tip
        bounds = CGRect(x: 0, y: 0, width: d, height: d + tip)
        centerOffset = CGPoint(x: 0, y: -(d + tip) / 2)
        let isNext = pin.badge == .next
        let path = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: d, height: d))
        let point = UIBezierPath()
        // Drawn the same way round as the circle, or the overlap would be a hole
        point.move(to: CGPoint(x: d / 2 + 9, y: d - 4))
        point.addLine(to: CGPoint(x: d / 2, y: d + tip))
        point.addLine(to: CGPoint(x: d / 2 - 9, y: d - 4))
        point.close()
        path.append(point)
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath
        shape.fillColor = UIColor(isNext ? Theme.gold : Theme.navy).cgColor
        // A navy pin needs an edge on the dark map
        let isDark = traitCollection.userInterfaceStyle == .dark
        shape.strokeColor = isDark && !isNext ? UIColor.white.withAlphaComponent(0.45).cgColor : nil
        shape.lineWidth = 1
        let circle = UIBezierPath(arcCenter: CGPoint(x: d / 2, y: d / 2), radius: d / 2 - 4.5,
                                  startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        track.path = circle
        track.strokeColor = (isNext ? UIColor(Theme.deepNavy).withAlphaComponent(0.18) : UIColor.white.withAlphaComponent(0.2)).cgColor
        ring.path = circle
        ring.strokeColor = color.cgColor
        ring.strokeEnd = pin.ring
        label.font = .monospacedDigitSystemFont(ofSize: pin.text.count > 3 ? 12 : 17, weight: .bold)
        label.textColor = isNext ? UIColor(Theme.deepNavy) : .white
        label.frame = CGRect(x: 8, y: 8, width: d - 16, height: d - 16)

        badge.frame = CGRect(x: -6, y: -5, width: 20, height: 20)
        badge.isHidden = false
        switch pin.badge {
        case .none:        badge.isHidden = true
        case .mustDo:      badge.text = "★"
        case .next:        badge.text = "1"
        case .stop(let n): badge.text = "\(n)"
        }
        badge.backgroundColor = UIColor(isNext ? Theme.deepNavy : Theme.gold)
        badge.textColor = isNext ? .white : UIColor(Theme.deepNavy)

        // The only ride named on the map: where you're going next
        if isNext {
            nameTag.isHidden = false
            nameTag.text = pin.name
            let width = min(ceil(nameTag.intrinsicContentSize.width) + 18, 190)
            nameTag.frame = CGRect(x: d / 2 - width / 2, y: d + tip + 3, width: width, height: 22)
        }
    }

    @objc private func tapped() { onTap?() }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard menuProvider != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.menuProvider?()
        }
    }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }
}
