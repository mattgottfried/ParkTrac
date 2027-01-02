import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The house design system: warm gold accent, deep navy heroes, serif display titles, rounded
/// figures and soft cards. Every surface adapts to light and dark; heroes stay navy in both.
enum Theme {
    // MARK: Palette

    static let accent = Color(light: Color(red: 0.76, green: 0.52, blue: 0.12),
                              dark: Color(red: 0.95, green: 0.73, blue: 0.33))      // warm gold
    /// Gold for small text. `accent` itself is only 3:1 on white, too light to read.
    static let accentText = Color(light: Color(red: 0.60, green: 0.39, blue: 0.07), dark: Color(red: 0.95, green: 0.73, blue: 0.33))
    static let accentInk = Color(red: 0.38, green: 0.24, blue: 0.04)
    /// A button's label on a fill of `accent`. On the lighter gold and sand fills, use `accentInk`.
    static let onAccent = Color(light: .white, dark: accentInk)
    static let gold = Color(red: 0.96, green: 0.76, blue: 0.38)                       // on dark heroes
    static let navy = Color(red: 0.04, green: 0.12, blue: 0.26)
    static let deepNavy = Color(red: 0.02, green: 0.06, blue: 0.14)
    static let teal = Color(red: 0.05, green: 0.36, blue: 0.45)
    static let sand = Color(red: 0.98, green: 0.83, blue: 0.55)

    static let canvas = Color(light: Color(red: 0.955, green: 0.950, blue: 0.935),
                              dark: Color(red: 0.035, green: 0.045, blue: 0.07))
    static let card = Color(light: .white, dark: Color(red: 0.085, green: 0.10, blue: 0.14))
    static let raised = Color(light: Color(red: 0.97, green: 0.965, blue: 0.95),
                              dark: Color(red: 0.13, green: 0.15, blue: 0.20))
    static let hairline = Color(light: .black.opacity(0.06), dark: .white.opacity(0.07))

    static let gain = Color(light: Color(red: 0.08, green: 0.49, blue: 0.33),
                            dark: Color(red: 0.36, green: 0.86, blue: 0.60))
    static let loss = Color(light: Color(red: 0.80, green: 0.24, blue: 0.24),
                            dark: Color(red: 1.00, green: 0.47, blue: 0.45))
    static let upcoming = Color(light: Color(red: 0.16, green: 0.42, blue: 0.82),
                                dark: Color(red: 0.45, green: 0.68, blue: 1.00))

    // MARK: Metrics

    enum Radius {
        static let small: CGFloat = 10
        static let medium: CGFloat = 16
        static let card: CGFloat = 22
    }

    enum Space {
        static let gutter: CGFloat = 16
        static let section: CGFloat = 28
    }

    // MARK: Type

    /// Serif display type for screen and section titles; rounded numerals for figures.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    static func figure(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    /// A color that follows the system appearance.
    init(light: Color, dark: Color) {
        #if os(iOS)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #endif
    }
}

// MARK: - Surfaces

/// The app's card: a rounded surface with soft depth in light mode and a fine edge in dark mode.
struct CardStyle: ViewModifier {
    var padding: CGFloat? = 16
    var radius: CGFloat = Theme.Radius.card
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(padding ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Shadow on the shape, not the card: a view shadow is redrawn from everything inside it
            .background(Theme.card.shadow(.drop(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 14, y: 6)),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline))
    }
}

extension View {
    func cardStyle(padding: CGFloat? = 16, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(CardStyle(padding: padding, radius: radius))
    }

    /// The app's canvas behind scrolling screens and lists.
    func canvasBackground() -> some View {
        scrollContentBackground(.hidden).background(Theme.canvas.ignoresSafeArea())
    }
}

/// The colors behind hero cards. Each resort sets its own (`ParkGroup.heroPalette`).
struct HeroPalette: Equatable {
    var deep, base, light, middle, water, glow: Color

    static let navy = HeroPalette(deep: Theme.deepNavy, base: Theme.navy, light: Color(red: 0.10, green: 0.20, blue: 0.36),
                                  middle: Color(red: 0.05, green: 0.22, blue: 0.34), water: Theme.teal, glow: Theme.gold)
}

private struct HeroPaletteKey: EnvironmentKey { static let defaultValue = HeroPalette.navy }

extension EnvironmentValues {
    var heroPalette: HeroPalette {
        get { self[HeroPaletteKey.self] }
        set { self[HeroPaletteKey.self] = newValue }
    }
}

/// A deep mesh with a warm glow, used behind hero headers in both appearances.
/// `MeshGradient` is iOS 18+; iOS 17 gets a layered linear + radial gradient instead.
struct HeroBackground: View {
    /// nil = the resort's own
    var glow: Color? = nil
    @Environment(\.heroPalette) private var palette

    var body: some View {
        let glow = glow ?? palette.glow
        if #available(iOS 18.0, macOS 15.0, *) {
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.62, 0.42], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                palette.deep, palette.base, palette.light,
                palette.base, palette.middle, glow.opacity(0.55),
                palette.deep, palette.water.opacity(0.85), palette.base,
            ])
        } else {
            ZStack {
                LinearGradient(colors: [palette.deep, palette.base, palette.water.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [glow.opacity(0.45), .clear],
                               center: UnitPoint(x: 0.9, y: 0.45), startRadius: 0, endRadius: 220)
            }
        }
    }
}

// MARK: - Building blocks

struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.display(22))
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .padding(.horizontal, Theme.Space.gutter)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A rounded square holding an SF Symbol on a tinted gradient, like Settings icons.
struct IconBadge: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// A headline figure with its label, for stat grids.
struct MetricTile: View {
    let value: String
    let label: String
    var symbol: String? = nil
    var tint: Color = Theme.accent
    var valueColor: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let symbol {
                Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            }
            Text(value)
                .font(Theme.figure(24))
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .cardStyle(padding: 14, radius: Theme.Radius.medium + 2)
    }
}

/// A small capsule label.
struct Chip: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = Theme.accent
    var filled = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(filled ? .white : tint)
        .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.14)), in: Capsule())
    }
}

struct EmptyStateCard: View {
    let title: String
    let detail: String
    let symbol: String
    var action: (label: String, run: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            IconBadge(symbol: symbol, tint: Theme.accent, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                if let action {
                    Button(action: action.run) { Text(action.label).foregroundStyle(Theme.onAccent) }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .padding(.top, 6)
                }
            }
        }
        .cardStyle()
    }
}

/// A list section header in the app's display type, with an optional count.
struct ListSectionHeader: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(Theme.display(20)).foregroundStyle(.primary)
            if let count { Text("\(count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
        }
        .textCase(nil)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

/// The top of a multi-step flow: progress bars, step number, title and a line of guidance.
/// Sits in its own list section with a clear background.
struct FlowStepHeader: View {
    let step: Int
    let total: Int
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(1...total, id: \.self) { i in
                    Capsule().fill(i <= step ? Theme.accent : Theme.hairline).frame(height: 4)
                }
            }
            .padding(.bottom, 6)
            Text("STEP \(step) OF \(total)").font(.caption2.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.accent)
            Text(title).font(Theme.display(28)).lineLimit(2)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
    }
}

/// A full-width primary button pinned above the home indicator.
struct BottomActionBar: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(enabled ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .tint(Theme.accent)
        .disabled(!enabled)
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

// MARK: - Heroes (ThrillTrack)

/// One glassy stat in a hero's pill row.
struct HeroPill: Identifiable {
    let value: String
    let label: String
    var id: String { label }
}

/// The navy hero at the top of a main screen: gold eyebrow, serif title, one big figure,
/// an optional primary action and a row of glassy stat pills. Rounded on every corner so it
/// sits as the first card of a List or ScrollView, under the navigation bar and its buttons.
struct HeroCard<Action: View>: View {
    let eyebrow: String
    let title: String
    var figure: String? = nil
    var figureCaption: String? = nil
    var pills: [HeroPill] = []
    @ViewBuilder var action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow.uppercased())
                    .font(.caption.weight(.heavy))
                    .tracking(2)
                    .lineLimit(1)
                    .liquidMetal()
                Text(title)
                    .font(Theme.display(30))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            if let figure {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(figure)
                        .font(Theme.figure(44))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let figureCaption {
                        Text(figureCaption)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(2)
                    }
                }
            }
            action
            if !pills.isEmpty {
                HStack(spacing: 8) {
                    ForEach(pills) { pill in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pill.value)
                                .font(Theme.figure(17))
                                .foregroundStyle(.white)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text(pill.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HeroBackground() }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

extension HeroCard where Action == EmptyView {
    init(eyebrow: String, title: String, figure: String? = nil, figureCaption: String? = nil, pills: [HeroPill] = []) {
        self.init(eyebrow: eyebrow, title: title, figure: figure, figureCaption: figureCaption, pills: pills) { EmptyView() }
    }
}

/// The gold call-to-action label used inside a hero. Wrap it in a Button or NavigationLink
/// styled `.jelly(ripple: .white, radius: 14)`.
struct HeroButtonLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
            Text(title)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).opacity(0.7)
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(Theme.accentInk)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(LinearGradient(colors: [Theme.sand, Theme.gold], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
