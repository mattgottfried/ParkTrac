import SwiftUI

// The light look: cream page, white cards, serif titles, one gold button. Every screen outside the
// map is built from these, so a change here changes them all.

// MARK: - Title row

/// A page's own title row in place of the system's bar: serif title, round buttons, and a back
/// button when the page was pushed. Stays put while the page scrolls.
private struct PageTitle<Buttons: View>: ViewModifier {
    let title: String
    let buttons: Buttons
    @Environment(\.isPresented) private var isPushed
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 10) {
                    if isPushed {
                        Button { dismiss() } label: { RoundButtonLabel("chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Back")
                            .accessibilityIdentifier("pageBack")
                    }
                    Text(title).type(isPushed ? 26 : 30, .bold, .serif).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("pageTitle")
                    Spacer(minLength: 4)
                    buttons
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, 4)
                .padding(.bottom, 10)
                .background(Theme.canvas)
                .background(SwipeBack())
            }
            .navigationTitle(title)   // what the next page's back menu calls it
            .toolbar(.hidden, for: .navigationBar)
    }
}

extension View {
    func pageTitle<Buttons: View>(_ title: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        modifier(PageTitle(title: title, buttons: buttons()))
    }

    func pageTitle(_ title: String) -> some View { pageTitle(title) { EmptyView() } }
}

/// Hiding the system's bar also turns off swiping back from the left edge. This turns it on again.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let navigation = navigationController else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }
    }
}

// MARK: - Sheets

/// A sheet: title, a line under it, a close button, content that scrolls, and the buttons pinned at
/// the bottom. Set the detents where it's presented, or on this view.
struct SheetPage<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    /// nil = just close. Set it to ask about unsaved changes first.
    var onClose: (() -> Void)?
    var spacing: CGFloat = 16
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            SheetHeader(title: title, subtitle: subtitle) { if let onClose { onClose() } else { dismiss() } }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 8)
                .background(Theme.canvas)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) { footer }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Theme.canvas)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.canvas)
    }
}

extension SheetPage where Footer == EmptyView {
    init(title: String, subtitle: String? = nil, onClose: (() -> Void)? = nil, spacing: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, onClose: onClose, spacing: spacing, content: content) { EmptyView() }
    }
}

struct SheetHeader: View {
    let title: String
    var subtitle: String?
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).type(27, .bold, .serif).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Button(action: close) { RoundButtonLabel("xmark", tint: .primary) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeSheet")
        }
    }
}

// MARK: - Buttons

/// A round white button's label. Give the button itself an accessibility label.
struct RoundButtonLabel: View {
    let symbol: String
    var isOn: Bool
    var tint: Color

    init(_ symbol: String, isOn: Bool = false, tint: Color = Theme.accentText) {
        self.symbol = symbol
        self.isOn = isOn
        self.tint = tint
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(isOn ? WaitsPalette.onGold : tint)
            .frame(width: 44, height: 44)
            .background(isOn ? Theme.gold : Theme.card, in: Circle())
            .contentShape(Circle())
    }
}

/// The big buttons: gold for the one thing to do on a screen, white for the other.
struct WideButtonStyle: ButtonStyle {
    var isGold = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(17, .semibold)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isGold ? WaitsPalette.onGold : Color.primary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isGold ? Theme.gold : Theme.card, in: Capsule())
            .contentShape(Capsule())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

/// A small capsule at the end of a row: gold, or quiet with an outline.
struct SmallButtonStyle: ButtonStyle {
    var isGold = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .type(15, .bold)
            .lineLimit(1)
            .foregroundStyle(isGold ? WaitsPalette.onGold : Color.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(isGold ? Theme.gold : Theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(isGold ? .clear : Theme.hairline))
            .contentShape(Capsule())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

extension ButtonStyle where Self == WideButtonStyle {
    static var wideGold: WideButtonStyle { WideButtonStyle() }
    static var wideWhite: WideButtonStyle { WideButtonStyle(isGold: false) }
}

extension ButtonStyle where Self == SmallButtonStyle {
    static var smallGold: SmallButtonStyle { SmallButtonStyle() }
    static var smallQuiet: SmallButtonStyle { SmallButtonStyle(isGold: false) }
}

// MARK: - Choices and fields

/// Two to four choices side by side, the chosen one in gold.
struct CapsulePicker<Value: Hashable>: View {
    let choices: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.value) { choice in
                let isOn = choice.value == selection
                Button { selection = choice.value } label: {
                    Text(choice.title).type(15, .semibold).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isOn ? WaitsPalette.onGold : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(isOn ? Theme.gold : .clear, in: Capsule())
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background(Theme.card, in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// The white box around a text field
    func fieldBox() -> some View {
        type(17)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// A date or time in gold that opens a calendar or a wheel when tapped.
struct DatePick: View {
    let label: String
    @Binding var date: Date
    var parts: DatePickerComponents = .date
    var range: ClosedRange<Date> = .distantPast ... .distantFuture
    /// How it reads; nil = "Jan 1, 2027" or "10:35 AM"
    var text: String?
    @State private var isOpen = false
    @Environment(\.timeZone) private var timeZone

    private var shown: String {
        if let text { return text }
        var style = Date.FormatStyle(timeZone: timeZone)
        if parts.contains(.date) { style = style.month(.abbreviated).day().year() }
        if parts.contains(.hourAndMinute) { style = style.hour().minute() }
        return date.formatted(style)
    }

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 5) {
                Text(shown).type(16, .semibold).monospacedDigit()
                Image(systemName: "chevron.down").type(12, .bold)
            }
            .foregroundStyle(Theme.accentText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(shown)
        .popover(isPresented: $isOpen) {
            Group {
                if parts.contains(.date) {
                    DatePicker(label, selection: $date, in: range, displayedComponents: parts).datePickerStyle(.graphical).frame(width: 330)
                } else {
                    DatePicker(label, selection: $date, in: range, displayedComponents: parts).datePickerStyle(.wheel).frame(width: 260)
                }
            }
            .labelsHidden()
            .tint(Theme.accent)
            .padding(12)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// A figure with round minus and plus buttons.
struct RoundStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var text: (Int) -> String = { "\($0)" }

    var body: some View {
        HStack(spacing: 12) {
            button("minus", enabled: value > range.lowerBound) { value = max(range.lowerBound, value - step) }
            Text(text(value)).type(22, .bold, .rounded).monospacedDigit().contentTransition(.numericText())
            button("plus", enabled: value < range.upperBound) { value = min(range.upperBound, value + step) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private func button(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.accentText)
                .frame(width: 44, height: 44)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().strokeBorder(Theme.hairline))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: - The navy summary card

/// At most one on a page. Put `HeroStat`s in an HStack at the bottom.
struct HeroPanel<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { HeroBackground() }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .environment(\.colorScheme, .dark)
    }
}

struct HeroStat: View {
    let value: String
    let label: String

    init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).type(17, .bold, .rounded).monospacedDigit()
            Text(label).type(12).opacity(0.85)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A plain progress bar. Hidden from VoiceOver: the figures beside it say the same.
struct ThinBar: View {
    let fraction: Double
    var fill: Color = Theme.accent
    var track: Color = Color.primary.opacity(0.1)
    var height: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if fraction > 0 { Capsule().fill(fill).frame(width: max(height, geo.size.width * min(fraction, 1))) }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Rows

/// A symbol on a soft square of its own color.
struct SoftIcon: View {
    let symbol: String
    var tint: Color = Theme.accentText
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A row inside a white card: soft icon, title, a line of detail, and something at the far side.
struct CardRow<Trailing: View>: View {
    var symbol: String?
    var tint: Color = Theme.accentText
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let symbol { SoftIcon(symbol: symbol, tint: tint) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(17, .semibold).foregroundStyle(.primary).lineLimit(2)
                if let detail, !detail.isEmpty { Text(detail).type(14).foregroundStyle(.secondary).lineLimit(2) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            trailing
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

extension CardRow where Trailing == RowChevron {
    /// A row that opens something
    init(symbol: String? = nil, tint: Color = Theme.accentText, title: String, detail: String? = nil) {
        self.init(symbol: symbol, tint: tint, title: title, detail: detail) { RowChevron() }
    }
}

struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

/// The hairline between rows in a card
struct RowDivider: View {
    var inset: CGFloat = 0
    var body: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1).padding(.leading, inset) }
}

/// A green tick, or an empty circle
struct TickMark: View {
    let isOn: Bool
    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 25))
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.gain) : AnyShapeStyle(.tertiary))
            .contentTransition(.symbolEffect(.replace))
    }
}

/// A section's serif title on the page itself (a card's own is `CardTitle`).
struct PageSection: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).type(20, .bold, .serif).accessibilityAddTraits(.isHeader).padding(.top, 4) }
}

/// Small print
struct SmallPrint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).type(13.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// A wait in a filled square on a white card: green under 30, gold under 60, then red, like the map.
struct WaitSquare: View {
    let minutes: Int?
    var size: CGFloat = 48

    private var color: Color {
        guard let minutes else { return .gray }
        return minutes < 30 ? Color(rgb: 0x147D54) : minutes < 60 ? Color(rgb: 0xB07818) : Color(rgb: 0xB3352B)   // dark enough for white figures, day and night
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(minutes.map { "\($0)" } ?? "–").font(.system(size: size * 0.42, weight: .bold, design: .rounded)).monospacedDigit()
            Text("min").font(.system(size: size * 0.21, weight: .semibold))
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(color, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(minutes.map { "\($0) minute wait" } ?? "No wait posted")
    }
}

// MARK: - Lists

extension View {
    /// A `List` that looks like the cards, for pages that need swiping: each section is one white
    /// card with hairlines. Use `.onPage()` on rows that sit on the page itself.
    func cardList() -> some View {
        listStyle(.insetGrouped).contentMargins(.top, 0, for: .scrollContent).listSectionSpacing(14).canvasBackground()
    }

    /// A list row with no card behind it (the hero, chips, a heading)
    func onPage() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }
}
