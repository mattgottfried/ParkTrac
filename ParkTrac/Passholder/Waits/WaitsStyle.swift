import SwiftUI

/// Navy and gold for everything that floats on the map, the All rides list and the ride page. It's
/// dark by day too, so screens using it set their color scheme to dark and take their colors from
/// here instead of `Theme`.
struct WaitsPalette: Equatable {
    let page: Color, card: Color, raised: Color, line: Color
    let bar: Color, past: Color, track: Color
    let shade: Color, edge: Color

    static let ink = Color.white
    static let soft = Color(rgb: 0xBECBE0)
    static let gold = Color(rgb: 0xF5C261)
    static let onGold = Color(rgb: 0x38240A)

    static let day = WaitsPalette(page: Color(rgb: 0x081733), card: Color(rgb: 0x0E2247), raised: Color(rgb: 0x1B3563), line: Color(rgb: 0x29426F),
                                  bar: Color(rgb: 0x7E9ACB), past: Color(rgb: 0x405B8E), track: Color(rgb: 0x3A5485),
                                  shade: Color(red: 8 / 255, green: 20 / 255, blue: 48 / 255).opacity(0.34), edge: .clear)
    static let night = WaitsPalette(page: Color(rgb: 0x070B15), card: Color(rgb: 0x131B2C), raised: Color(rgb: 0x22304C), line: Color(rgb: 0x2A3853),
                                    bar: Color(rgb: 0x6C86B4), past: Color(rgb: 0x3D4F73), track: Color(rgb: 0x36486B),
                                    shade: .black.opacity(0.5), edge: .white.opacity(0.1))

    static func of(_ scheme: ColorScheme) -> WaitsPalette { scheme == .dark ? .night : .day }
}

extension WaitHue {
    /// On navy
    var color: Color {
        switch self {
        case .short:  return Color(rgb: 0x4FD08D)
        case .medium: return Color(rgb: 0xF5B942)
        case .long:   return Color(rgb: 0xFF7A6B)
        case .off:    return Color(rgb: 0xA6B0C2)
        }
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

private struct WaitsPaletteKey: EnvironmentKey { static let defaultValue = WaitsPalette.day }

extension EnvironmentValues {
    var waits: WaitsPalette {
        get { self[WaitsPaletteKey.self] }
        set { self[WaitsPaletteKey.self] = newValue }
    }
}

/// All rides is navy by day too, and the clock only turns white on a dark screen. So while that
/// page covers the map, the app tells the system it's dark and keeps its day colors here.
@Observable
final class NavyPage {
    static let shared = NavyPage()
    private init() {}
    /// The colors from before; nil when All rides isn't showing
    var palette: WaitsPalette?
}

extension View {
    /// For a sheet: day or night like the map. One opened from All rides would stay dark otherwise.
    func likeTheMap(_ palette: WaitsPalette) -> some View {
        presentationBackground(Theme.canvas)   // what's under it shows through otherwise
            .preferredColorScheme(palette == .night ? .dark : .light)
    }
}

/// Picks the day or night palette from the real color scheme, then makes what's inside dark.
private struct OnNavy: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    /// Set when something outside has already picked
    let palette: WaitsPalette?

    func body(content: Content) -> some View {
        content
            .foregroundStyle(WaitsPalette.ink)
            .tint(WaitsPalette.gold)
            .environment(\.waits, palette ?? NavyPage.shared.palette ?? .of(scheme))
            .environment(\.colorScheme, .dark)
    }
}

/// A size that grows with the phone's text size
private struct ScaledType: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight, design: Font.Design

    init(_ size: CGFloat, _ weight: Font.Weight, _ design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight, design: design)) }
}

private struct Floating<S: InsettableShape>: ViewModifier {
    @Environment(\.waits) private var palette
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(palette.card.shadow(.drop(color: palette.shade, radius: 9, y: 4)), in: shape)
            .overlay(shape.strokeBorder(palette.edge).allowsHitTesting(false))
    }
}

extension View {
    func onNavy(_ palette: WaitsPalette? = nil) -> some View { modifier(OnNavy(palette: palette)) }

    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, _ design: Font.Design = .default) -> some View {
        modifier(ScaledType(size, weight, design))
    }

    /// The navy shape behind everything that floats on the map
    func floating(_ shape: some InsettableShape = Capsule(style: .continuous)) -> some View { modifier(Floating(shape: shape)) }
}

// MARK: - Shared pieces

/// A ride's wait in its colored outline
struct WaitBadge: View {
    enum Size { case row, card, page }
    let advice: RideAdvice
    var size = Size.card

    private var box: CGSize {
        switch size {
        case .row:  return CGSize(width: 52, height: 50)
        case .card: return CGSize(width: 60, height: 58)
        case .page: return CGSize(width: 92, height: 84)
        }
    }
    private var number: CGFloat { size == .row ? 20 : size == .card ? 25 : 40 }

    private var words: String {
        switch advice.call {
        case .down:                                return "Down"
        case .closed:                              return "Closed"
        case .noSignal:                            return "No signal"
        case .unposted:                            return "No info"
        case .open:                                return "Open"
        case .go, .unsure, .lastChance, .later:    return ""
        }
    }

    var body: some View {
        let hue = WaitHue(wait: advice.wait).color
        VStack(spacing: -1) {
            if let wait = advice.wait {
                Text("\(wait)").type(number, .bold, .rounded).monospacedDigit().contentTransition(.numericText())
                Text("min").type(size == .page ? 14 : size == .card ? 12 : 11).foregroundStyle(WaitsPalette.soft)
            } else {
                Text(words).type(size == .page ? 19 : 13, .bold).foregroundStyle(WaitsPalette.soft).multilineTextAlignment(.center)
            }
        }
        .lineLimit(advice.wait == nil ? 2 : 1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 3)
        .frame(width: box.width, height: box.height)
        .overlay {
            RoundedRectangle(cornerRadius: size == .row ? 16 : size == .card ? 18 : 26, style: .continuous)
                .strokeBorder(hue, lineWidth: size == .row ? 2.5 : size == .card ? 3 : 4)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Gold for the thing to do, navy once it's done
struct WaitsButtonStyle: ButtonStyle {
    @Environment(\.waits) private var palette
    var isQuiet = false
    var height: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isQuiet ? WaitsPalette.gold : WaitsPalette.onGold)
            .frame(minHeight: height)
            .background(isQuiet ? palette.raised : WaitsPalette.gold, in: Capsule(style: .continuous))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// A round 44-point button
struct RoundIcon: View {
    let name: String
    var isOn = false

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(isOn ? WaitsPalette.gold : WaitsPalette.ink)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}
