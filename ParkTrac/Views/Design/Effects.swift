import SwiftUI

// Motion effects in the spirit of web libraries like React Bits, Aceternity and Motion Primitives:
// jelly presses with a ripple, flowing light borders, liquid-metal figures, 3D carousel cards
// and a "thinking" orb for loading. Every effect stands still when Reduce Motion is on.

// MARK: - Jelly press + ripple

/// A press that squishes with a springy wobble and sends a soft ripple out from the center.
struct JellyButtonStyle: ButtonStyle {
    var rippleColor: Color = .white
    var cornerRadius: CGFloat = Theme.Radius.card

    func makeBody(configuration: Configuration) -> some View {
        JellyBody(configuration: configuration, rippleColor: rippleColor, cornerRadius: cornerRadius)
    }

    private struct JellyBody: View {
        let configuration: Configuration
        let rippleColor: Color
        let cornerRadius: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var ripple = 0

        var body: some View {
            configuration.label
                .overlay {
                    if !reduceMotion {
                        RippleRing(trigger: ripple, color: rippleColor)
                            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(x: configuration.isPressed ? 0.965 : 1, y: configuration.isPressed ? 0.95 : 1)
                .brightness(configuration.isPressed ? -0.02 : 0)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.45), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed { ripple += 1 }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: ripple)
        }
    }
}

/// An expanding, fading ring that plays once each time `trigger` changes.
private struct RippleRing: View {
    let trigger: Int
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let size = max(geo.size.width, geo.size.height) * 1.6
            Circle()
                .fill(RadialGradient(colors: [color.opacity(0), color.opacity(0.22), color.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: size / 2))
                .frame(width: size, height: size)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .keyframeAnimator(initialValue: RippleFrame(), trigger: trigger) { content, f in
                    content.scaleEffect(f.scale).opacity(f.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(0.05, duration: 0.001)
                        CubicKeyframe(1.0, duration: 0.6)
                    }
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(1, duration: 0.001)
                        LinearKeyframe(1, duration: 0.15)
                        CubicKeyframe(0, duration: 0.45)
                    }
                }
        }
    }

    private struct RippleFrame { var scale = 0.0; var opacity = 0.0 }
}

extension ButtonStyle where Self == JellyButtonStyle {
    static var jelly: JellyButtonStyle { JellyButtonStyle() }
    static func jelly(ripple: Color = .white, radius: CGFloat = Theme.Radius.card) -> JellyButtonStyle {
        JellyButtonStyle(rippleColor: ripple, cornerRadius: radius)
    }
}

// MARK: - Flowing border

/// A thin border with a band of light that travels around the shape.
struct FlowingBorder: ViewModifier {
    var colors: [Color]
    var cornerRadius: CGFloat
    var lineWidth: CGFloat
    var period: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let angle = reduceMotion ? 35 : (t / period).truncatingRemainder(dividingBy: 1) * 360
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                let gradient = AngularGradient(colors: colors + [colors.first ?? .clear],
                                               center: .center, angle: .degrees(angle))
                ZStack {
                    shape.strokeBorder(gradient, lineWidth: lineWidth)
                    // The glow is two faint wide strokes: a blur here would be redone on every
                    // frame, behind whatever is scrolling
                    shape.strokeBorder(gradient, lineWidth: lineWidth * 3.3).opacity(0.28)
                    shape.strokeBorder(gradient, lineWidth: lineWidth * 6.6).opacity(0.12)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    /// A border with a comet of light running around it. Defaults to the app's gold.
    func flowingBorder(_ tint: Color = Theme.gold, radius: CGFloat = Theme.Radius.card,
                       lineWidth: CGFloat = 1.5, period: Double = 4) -> some View {
        modifier(FlowingBorder(colors: [tint.opacity(0), tint.opacity(0), tint.opacity(0.15), tint, .white, tint, tint.opacity(0.15), tint.opacity(0)],
                               cornerRadius: radius, lineWidth: lineWidth, period: period))
    }
}

// MARK: - Liquid metal

/// Fills text or symbols with a brushed gold that has a slow sheen gliding across it.
struct LiquidMetal: ViewModifier {
    var base: [Color] = [Color(red: 0.98, green: 0.88, blue: 0.62), Theme.gold, Color(red: 0.72, green: 0.50, blue: 0.18), Theme.gold, Color(red: 1.0, green: 0.93, blue: 0.74)]
    var period: Double = 3.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .foregroundStyle(LinearGradient(colors: base, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                // The sheen: a narrow white band swept across, masked to the content's own shape.
                // Only the band is redrawn as it moves.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                    let phase = reduceMotion ? 0.3 : (context.date.timeIntervalSinceReferenceDate / period).truncatingRemainder(dividingBy: 1)
                    LinearGradient(stops: [
                        .init(color: .white.opacity(0), location: max(0, phase * 1.6 - 0.45)),
                        .init(color: .white.opacity(0.85), location: max(0, phase * 1.6 - 0.3)),
                        .init(color: .white.opacity(0), location: max(0, phase * 1.6 - 0.15)),
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .mask(content)
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
            }
    }
}

extension View {
    func liquidMetal() -> some View { modifier(LiquidMetal()) }
}

// MARK: - 3D carousel cards

extension View {
    /// Cards in a horizontal scroller turn in 3D and settle flat as they reach the middle.
    func carousel3D() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .rotation3DEffect(.degrees(phase.value * -18), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .scaleEffect(1 - abs(phase.value) * 0.06)
                .opacity(1 - abs(phase.value) * 0.25)
        }
    }

    /// Cards in a vertical list rise into place with a slight forward tilt as they scroll in.
    func riseIn() -> some View {
        scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .rotation3DEffect(.degrees(phase.value > 0 ? phase.value * 14 : 0), axis: (x: 1, y: 0, z: 0),
                                  anchor: .top, perspective: 0.5)
                .scaleEffect(phase.value > 0 ? 1 - phase.value * 0.05 : 1)
                .opacity(phase.isIdentity ? 1 : 1 - abs(phase.value) * 0.35)
        }
    }
}

// MARK: - Thinking orb

/// A glowing, slowly churning orb with orbiting sparks, for "looking that up" moments.
struct ThinkingOrb: View {
    var size: CGFloat = 22
    var colors: [Color] = [Theme.gold, Color(red: 0.30, green: 0.85, blue: 0.95), Color(red: 0.55, green: 0.45, blue: 1.0), Theme.gold]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let pulse = 1 + 0.06 * sin(t * 3)
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: colors, center: .center, angle: .degrees(t * 120)))
                    .blur(radius: size * 0.18)
                    .opacity(0.65)
                    .scaleEffect(1.25 * pulse)
                Circle()
                    .fill(AngularGradient(colors: colors.reversed(), center: .center, angle: .degrees(-t * 200)))
                    .overlay(
                        Circle().fill(RadialGradient(colors: [.white.opacity(0.85), .clear],
                                                     center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.45))
                    )
                    .scaleEffect(pulse)
                Canvas { ctx, canvas in
                    let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                    for i in 0..<5 {
                        let speed = 1.4 + Double(i) * 0.35
                        let a = t * speed + Double(i) * 1.26
                        let r = size * (0.62 + 0.08 * sin(t * 2 + Double(i)))
                        let p = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r * 0.55)
                        let d = size * 0.09
                        ctx.opacity = 0.5 + 0.5 * sin(a * 2)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)), with: .color(.white))
                    }
                }
                .frame(width: size * 1.8, height: size * 1.8)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size * 1.4, height: size * 1.4)
        .accessibilityLabel("Loading")
    }
}
