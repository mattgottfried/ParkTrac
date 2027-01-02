import SwiftUI

// MARK: - Type that scales

/// `Theme.figure` and `Theme.display` at a size that follows the Text Size setting.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let font: (CGFloat) -> Font

    init(size: CGFloat, relativeTo style: Font.TextStyle, font: @escaping (CGFloat) -> Font) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.font = font
    }

    func body(content: Content) -> some View { content.font(font(size)) }
}

extension View {
    func figureFont(_ size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ScaledFont(size: size, relativeTo: style) { Theme.figure($0, weight: weight) })
    }

    func displayFont(_ size: CGFloat, relativeTo style: Font.TextStyle = .title3) -> some View {
        modifier(ScaledFont(size: size, relativeTo: style) { Theme.display($0) })
    }
}

/// A label with its figure at the far side, or under it once the text is large enough that a figure
/// would break across lines.
struct SideBySide<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) { leading; trailing }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: 0) {
                leading
                Spacer(minLength: 12)
                // The label wraps before the figure shrinks
                trailing.layoutPriority(1)
            }
        }
    }
}

extension View {
    /// An amount never breaks across lines: "$53.5" over "1" reads as another number.
    func oneLineFigure() -> some View { lineLimit(1).minimumScaleFactor(0.5) }
}

// MARK: - Choices

/// A capsule you can tap, for quick choices. Selected ones also get a checkmark for VoiceOver and
/// anyone who can't tell the fill apart.
struct ChoiceChip: View {
    let title: String
    var symbol: String? = nil
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if isSelected { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                else if let symbol { Image(systemName: symbol).font(.caption) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accentInk) : AnyShapeStyle(.primary))
            .background(isSelected ? AnyShapeStyle(Theme.gold) : AnyShapeStyle(Theme.raised), in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? .clear : Theme.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A row of chips that scrolls sideways, edge to edge.
struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content }.padding(.horizontal, 1)
        }
        .scrollClipDisabled()
    }
}

// MARK: - Money rows

/// A label, a figure, and optionally what it means.
struct FigureRow: View {
    let title: String
    let value: String
    var detail: String? = nil
    var valueColor: Color = .primary
    var isStrong = false

    var body: some View {
        SideBySide(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(isStrong ? .headline : .subheadline)
                if let detail, !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        } trailing: {
            Text(value)
                .figureFont(isStrong ? 20 : 17, weight: isStrong ? .bold : .semibold)
                .foregroundStyle(valueColor)
                .monospacedDigit()
                .oneLineFigure()
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

/// How much of a pass's price has come back. Reads as a sentence to VoiceOver.
struct RecoveryBar: View {
    /// 1 = paid for itself
    let recovered: Double
    var track: Color = Theme.hairline
    var fill: Color = Theme.accent
    var height: CGFloat = 10
    /// What VoiceOver calls it, when it isn't about a pass
    var spokenLabel: String?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(recovered >= 1 ? Theme.gain : fill)
                    .frame(width: max(height, geo.size.width * min(max(recovered, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.5), value: recovered)
        .accessibilityElement()
        .accessibilityLabel(spokenLabel ?? (recovered >= 1 ? "Pass has paid for itself" : "Pass price recovered"))
        .accessibilityValue(Money.percent(recovered))
    }
}

/// One thing that happened: icon, title, detail, and the money it involved.
struct LedgerRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var amount: String? = nil
    var amountDetail: String? = nil
    var amountDetailColor: Color = Theme.gain
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        HStack(alignment: isLarge ? .top : .center, spacing: 12) {
            IconBadge(symbol: symbol, tint: tint, size: 36).accessibilityHidden(true)
            SideBySide {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(isLarge ? nil : 2)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(isLarge ? nil : 2) }
                }
            } trailing: {
                VStack(alignment: isLarge ? .leading : .trailing, spacing: 2) {
                    if let amount {
                        Text(amount).figureFont(16, weight: .semibold).monospacedDigit().oneLineFigure()
                    }
                    if let amountDetail {
                        Text(amountDetail).font(.caption.weight(.semibold)).foregroundStyle(amountDetailColor).monospacedDigit().oneLineFigure()
                    }
                }
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Something went wrong, in words, next to what it's about.
struct InlineNotice: View {
    enum Kind { case info, warning, error }
    let text: String
    var kind: Kind = .info

    private var symbol: String {
        switch kind {
        case .info:    return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error:   return "xmark.octagon.fill"
        }
    }
    private var tint: Color {
        switch kind {
        case .info:    return Theme.upcoming
        case .warning: return .orange
        case .error:   return Theme.loss
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A card's title row, with an optional "See All" on the right.
struct CardTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).displayFont(20).accessibilityAddTraits(.isHeader)
            Spacer()
            // A full-size touch area that doesn't make the heading any taller
            trailing.font(.subheadline.weight(.semibold)).buttonStyle(TextButtonStyle(grow: 12)).padding(-12)
        }
    }
}

/// A button that's only words. A `.frame` put on the button itself doesn't widen where you can tap,
/// so this one is on its label: 44 points, or `grow` points past the words on every side.
struct TextButtonStyle: ButtonStyle {
    var grow: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.accentText)
            .padding(grow)
            .frame(minWidth: grow > 0 ? nil : 44, minHeight: grow > 0 ? nil : 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

extension CardTitle where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

// MARK: - Toolbar

/// Opens Settings from the corner of every main screen.
struct ProfileButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Button { DeepLinkRouter.shared.open(.settings) } label: {
            Image(systemName: "person.crop.circle").font(.title3)
        }
        .accessibilityLabel("Profile and Settings")
        .accessibilityIdentifier("profileButton")
    }
}

/// Which resort the screen is about; tap to change it.
struct ResortMenu: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Menu {
            Picker("Resort", selection: Binding(get: { appState.selectedResort },
                                                set: { DeepLinkRouter.shared.enter($0, appState: appState) })) {
                ForEach(ParkGroup.allCases) { Label($0.rawValue, systemImage: $0.systemImage).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: appState.selectedResort.systemImage)
                Text(appState.selectedResort.shortName).lineLimit(1).minimumScaleFactor(0.6)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Resort: \(appState.selectedResort.rawValue)")
        .accessibilityIdentifier("resortMenu")
    }
}

// MARK: - Saved message

/// What was just saved, with Undo and a way to log the next one. Shown over any tab.
struct SavedToast: View {
    private var center: LogCenter { .shared }

    var body: some View {
        if let saved = center.saved {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.gain)
                VStack(alignment: .leading, spacing: 1) {
                    Text(saved.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !saved.detail.isEmpty {
                        Text(saved.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Button("Undo") { center.undo() }
                    .buttonStyle(TextButtonStyle())
                    .accessibilityIdentifier("undoSave")
                if let again = saved.again {
                    Button {
                        center.dismiss()
                        center.open(again)
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Theme.accentText)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Log Another")
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background(Theme.card.shadow(.drop(color: .black.opacity(0.15), radius: 8, y: 2)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.hairline))
            .padding(.horizontal, 16)
            .frame(maxWidth: 560)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(saved.id)
            // Contained, or this name would replace the one on Undo
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("savedToast")
        }
    }
}

/// Opens Log from inside a screen.
struct LogButton: View {
    let title: String
    let action: LogAction
    var prefill = LogPrefill()

    var body: some View {
        Button { LogCenter.shared.open(action, prefill: prefill) } label: {
            Label(title, systemImage: action.symbol)
        }
    }
}
