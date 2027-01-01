import SwiftUI

// Colors, cards and small pieces shared by the passholder tools. Built on `Theme`; nothing here
// replaces it.

// MARK: - Color

enum PocketPalette {
    /// Gold for small words and links. `Theme.accent` is only about 3:1 on white, too light to read.
    static let goldText = Color(light: Color(red: 0.60, green: 0.39, blue: 0.07), dark: Color(red: 0.95, green: 0.73, blue: 0.33))

    /// Resort marks in charts, the calendar and legends. Checked for color blindness and contrast on
    /// the card color in light and dark, in this order. Always shown with the resort's name or symbol.
    static func mark(_ resort: ParkGroup) -> Color {
        switch resort {
        case .disney:    return disney
        case .universal: return universal
        case .seaworld:  return seaworld
        }
    }
    private static let disney = Color(light: Color(red: 0.165, green: 0.420, blue: 0.820),
                                      dark: Color(red: 0.298, green: 0.525, blue: 0.910))
    private static let universal = Color(light: Color(red: 0.722, green: 0.478, blue: 0.071),
                                         dark: Color(red: 0.769, green: 0.541, blue: 0.133))
    private static let seaworld = Color(light: Color(red: 0.071, green: 0.541, blue: 0.431),
                                        dark: Color(red: 0.122, green: 0.620, blue: 0.557))

    /// One hue from faint to full, for the year heatmap (`PocketCalendarModel.heat`)
    static func heat(_ level: Int) -> Color {
        level == 0 ? Theme.hairline : Theme.upcoming.opacity([0, 0.25, 0.45, 0.7, 1][min(level, 4)])
    }
}

/// Wallet card colors. Deep enough for white text in both appearances. Raw values are saved.
enum PocketPassColor: String, CaseIterable, Identifiable {
    case midnight, teal, emerald, gold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .midnight: return "Midnight Blue"
        case .teal:     return "Teal"
        case .emerald:  return "Emerald"
        case .gold:     return "Gold"
        }
    }

    var colors: [Color] {
        switch self {
        case .midnight: return [Color(red: 0.03, green: 0.09, blue: 0.24), Color(red: 0.11, green: 0.27, blue: 0.52)]
        case .teal:     return [Color(red: 0.01, green: 0.18, blue: 0.24), Color(red: 0.03, green: 0.40, blue: 0.47)]
        case .emerald:  return [Color(red: 0.02, green: 0.20, blue: 0.15), Color(red: 0.05, green: 0.42, blue: 0.31)]
        case .gold:     return [Color(red: 0.24, green: 0.15, blue: 0.03), Color(red: 0.53, green: 0.36, blue: 0.08)]
        }
    }

    static func standard(_ resort: ParkGroup) -> PocketPassColor {
        switch resort {
        case .disney:    return .midnight
        case .universal: return .gold
        case .seaworld:  return .teal
        }
    }
}

// MARK: - Outdoor contrast

private struct PocketContrastKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Outdoor Contrast is on: no gray text, firm edges, bolder type
    var pocketContrast: Bool {
        get { self[PocketContrastKey.self] }
        set { self[PocketContrastKey.self] = newValue }
    }
}

/// Put on the root of every tools screen: canvas, and Outdoor Contrast when it's on.
private struct PocketScreenStyle: ViewModifier {
    @Environment(\.legibilityWeight) private var weight

    func body(content: Content) -> some View {
        let strong = PocketPreferences.shared.highContrast
        content
            .scrollContentBackground(.hidden)
            .background((strong ? Color(light: .white, dark: .black) : Theme.canvas).ignoresSafeArea())
            .environment(\.pocketContrast, strong)
            .environment(\.legibilityWeight, strong ? .bold : weight)
    }
}

/// Gray supporting text, full strength with Outdoor Contrast
private struct PocketQuiet: ViewModifier {
    @Environment(\.pocketContrast) private var strong
    func body(content: Content) -> some View {
        content.foregroundStyle(strong ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
    }
}

private struct PocketCardStyle: ViewModifier {
    var padding: CGFloat
    @Environment(\.pocketContrast) private var strong
    func body(content: Content) -> some View {
        content
            .cardStyle(padding: padding)
            .overlay {
                if strong {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(.primary.opacity(0.7), lineWidth: 1.5)
                }
            }
    }
}

extension View {
    func pocketScreen() -> some View { modifier(PocketScreenStyle()) }
    func pocketQuiet() -> some View { modifier(PocketQuiet()) }
    func pocketCard(padding: CGFloat = 16) -> some View { modifier(PocketCardStyle(padding: padding)) }
}

// MARK: - Amounts

/// An amount that counts up when it changes, and is hidden everywhere (VoiceOver too) with
/// Hide Amounts.
struct PocketAmount: View {
    let value: Double
    var whole = false

    var body: some View {
        let hidden = PocketPreferences.shared.hidesAmounts
        Text(PocketMath.money(value, hidden: hidden, whole: whole))
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .accessibilityLabel(hidden ? "Amount hidden" : PocketMath.money(value, whole: whole))
    }
}

/// A sentence that may have hidden amounts in it: VoiceOver says "hidden" instead of reading dots.
struct PocketText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).accessibilityLabel(text.replacingOccurrences(of: PocketMath.hiddenAmount, with: "hidden amount"))
    }
}

/// `PocketMath.money` with Hide Amounts applied, for building sentences
func pocketMoney(_ value: Double, whole: Bool = false) -> String {
    PocketMath.money(value, hidden: PocketPreferences.shared.hidesAmounts, whole: whole)
}

// MARK: - Pieces

/// "Estimated" / "Confirmed" next to a value, so the two never look the same
struct PocketBasis: View {
    let confirmed: Bool

    var body: some View {
        Label(confirmed ? "Confirmed" : "Estimated", systemImage: confirmed ? "checkmark.seal.fill" : "plusminus")
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(confirmed ? Theme.gain : PocketPalette.goldText)
    }
}

/// Figure over label. Stacks in a grid that reflows at large text sizes.
struct PocketMetric: View {
    enum Value: Equatable { case amount(Double), text(String) }

    let value: Value
    let label: String
    var onDark = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                switch value {
                case .amount(let amount): PocketAmount(value: amount, whole: abs(amount) >= 1000)
                case .text(let text):     Text(text).monospacedDigit().contentTransition(.numericText())
                }
            }
            .font(.system(.title3, design: .rounded).weight(.bold))
            .foregroundStyle(onDark ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption)
                .foregroundStyle(onDark ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.secondary))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Columns that fit the text size: two or more normally, one at accessibility sizes
struct PocketGrid<Content: View>: View {
    var minimum: CGFloat = 140
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())]
                                                        : [GridItem(.adaptive(minimum: minimum), spacing: 12)],
                  alignment: .leading, spacing: 12) { content }
    }
}

/// A titled block that folds away and stays that way.
struct PocketFoldingSection<Content: View>: View {
    let title: String
    let key: String
    @ViewBuilder let content: Content
    @AppStorage("pocketFolded") private var folded = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var keys: Set<String> { Set(folded.split(separator: ",").map(String.init)) }

    var body: some View {
        let isFolded = keys.contains(key)
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    folded = keys.symmetricDifference([key]).sorted().joined(separator: ",")
                }
            } label: {
                HStack {
                    Text(title).font(Theme.display(22)).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .rotationEffect(.degrees(isFolded ? -90 : 0))
                        .pocketQuiet()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isFolded ? "Collapsed" : "Expanded")
            if !isFolded { content }
        }
    }
}

/// Resort dot + name, so color is never the only sign
struct PocketResortLabel: View {
    let resort: ParkGroup
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(PocketPalette.mark(resort)).frame(width: 9, height: 9)
            Text(resort.shortName)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Resort and person filters in one row. Hidden when there's only one of something to pick.
struct PocketScopePicker: View {
    /// "" = all
    @Binding var resort: String
    /// "" = everyone
    @Binding var holder: String
    let holders: [PocketBook.Holder]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Resort", selection: $resort) {
                        Text("All Resorts").tag("")
                        ForEach(ParkGroup.allCases) { Text($0.shortName).tag($0.rawValue) }
                    }
                } label: {
                    label(ParkGroup(rawValue: resort)?.shortName ?? "All Resorts", symbol: "mappin.and.ellipse", active: !resort.isEmpty)
                }
                if holders.count > 1 {
                    Menu {
                        Picker("Person", selection: $holder) {
                            Text("Everyone").tag("")
                            ForEach(holders) { Text($0.name).tag($0.key) }
                        }
                    } label: {
                        label(holders.first { $0.key == holder }?.name ?? "Everyone", symbol: "person.2.fill", active: !holder.isEmpty)
                    }
                }
            }
        }
        // Someone who left the party can't stay picked
        .onAppear { if !holder.isEmpty, !holders.contains(where: { $0.key == holder }) { holder = "" } }
    }

    private func label(_ text: String, symbol: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text)
            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(active ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(active ? AnyShapeStyle(Theme.navy) : AnyShapeStyle(Theme.card), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline))
    }
}
