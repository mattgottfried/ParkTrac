import MapKit
import SwiftUI
import UIKit

extension WaitHue {
    /// On a white pin by day, on a navy one at night
    var pinColor: UIColor {
        switch self {
        case .short:  return .dayNight(0x178A50, 0x4FD08D)
        case .medium: return .dayNight(0xC27A00, 0xF5B942)
        case .long:   return .dayNight(0xC9342E, 0xFF7A6B)
        case .off:    return .dayNight(0x6B7180, 0x8C94A4)
        }
    }
}

extension UIColor {
    static func dayNight(_ day: UInt32, _ night: UInt32) -> UIColor {
        UIColor { UIColor(Color(rgb: $0.userInterfaceStyle == .dark ? night : day)) }
    }
}

/// A ride's pin: a chip with its number, or a dot where a chip wouldn't fit. The ride you tapped is
/// a gold chip.
final class RideAnnotationView: MKAnnotationView, UIContextMenuInteractionDelegate {
    static let reuseID = "RideAnnotationView"

    private static let fill = UIColor.dayNight(0xFFFFFF, 0x131B2C), ink = UIColor.dayNight(0x101C33, 0xFFFFFF)
    private let shape = CAShapeLayer()
    private let label = UILabel(), badge = UILabel()

    var onTap: (() -> Void)?
    /// Long-press menu (same actions as the ride card's), built on demand
    var menuProvider: (() -> UIMenu?)?
    /// What's drawn now
    private var shown: (pin: MapPin, place: MapPinLayout.Place)?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isOpaque = false
        backgroundColor = .clear
        shape.shadowColor = UIColor.black.cgColor
        layer.addSublayer(shape)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize: 10, weight: .heavy)
        badge.textColor = UIColor(WaitsPalette.onGold)
        badge.backgroundColor = UIColor(WaitsPalette.gold)
        badge.layer.cornerRadius = 8.5
        badge.layer.borderWidth = 1.5
        badge.clipsToBounds = true
        [label, badge].forEach(addSubview)
        displayPriority = .required

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityHint = "Shows its card"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: RideAnnotationView, _: UITraitCollection) in
            if let shown = view.shown { view.draw(shown.pin, shown.place) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        shown = nil
    }

    private static func rounded(_ size: CGFloat) -> UIFont {
        let plain = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        return plain.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? plain
    }
    private static var chipFont: UIFont { UIFontMetrics(forTextStyle: .caption1).scaledFont(for: rounded(15), maximumPointSize: 20) }

    static func chipWidth(_ text: String) -> CGFloat {
        max(36, ceil((text as NSString).size(withAttributes: [.font: chipFont]).width) + 18)
    }

    func configure(_ pin: MapPin, _ place: MapPinLayout.Place) {
        if let shown, shown.pin == pin, shown.place == place { return }
        draw(pin, place)
    }

    private func draw(_ pin: MapPin, _ place: MapPinLayout.Place) {
        shown = (pin, place)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fill = Self.fill.resolvedColor(with: traitCollection).cgColor
        label.isHidden = place.size == .dot
        label.text = pin.label
        alpha = pin.isDimmed ? 0.35 : 1

        switch place.size {
        case .chip:
            let box = CGSize(width: Self.chipWidth(pin.label), height: MapPinLayout.chipHeight)
            bounds = CGRect(origin: .zero, size: box)
            centerOffset = place.offset
            shape.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), cornerRadius: box.height / 2 - 1.25).cgPath
            shape.fillColor = pin.isSelected ? UIColor(WaitsPalette.gold).cgColor : fill
            shape.strokeColor = pin.isSelected ? UIColor.white.cgColor : pin.hue.pinColor.resolvedColor(with: traitCollection).cgColor
            shape.lineWidth = 2.5
            shape.shadowOpacity = 0.25
            shape.shadowRadius = 3
            shape.shadowOffset = CGSize(width: 0, height: 2)
            label.font = Self.chipFont
            label.textColor = pin.isSelected ? UIColor(WaitsPalette.onGold) : Self.ink
            label.frame = bounds.insetBy(dx: 5, dy: 2)
        case .dot:
            // A small dot, with room around it for a finger
            bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
            centerOffset = .zero
            shape.path = UIBezierPath(ovalIn: CGRect(x: 9.5, y: 9.5, width: 13, height: 13)).cgPath
            shape.fillColor = pin.hue.pinColor.resolvedColor(with: traitCollection).cgColor
            shape.strokeColor = fill
            shape.lineWidth = 2
            shape.shadowOpacity = 0.25
            shape.shadowRadius = 2
            shape.shadowOffset = CGSize(width: 0, height: 1)
        }
        shape.shadowPath = shape.path

        switch pin.badge {
        case .none:        badge.text = nil
        case .mustDo:      badge.text = "★"
        case .stop(let n): badge.text = "\(n)"
        }
        badge.isHidden = pin.badge == .none || place.size == .dot
        badge.layer.borderColor = pin.isSelected ? UIColor.white.cgColor : fill
        badge.frame = CGRect(x: -8, y: -9, width: 17, height: 17)
        CATransaction.commit()

        zPriority = MKAnnotationViewZPriority(rawValue: pin.isSelected ? 900 : place.size == .chip ? 500 : 200)
        accessibilityLabel = pin.name
        accessibilityValue = pin.spoken
        accessibilityTraits = pin.isSelected ? [.button, .selected] : .button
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
