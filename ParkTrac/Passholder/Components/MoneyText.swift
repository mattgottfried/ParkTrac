import SwiftUI

extension Money {
    /// Every resort is in the US, so there's one currency and nothing to convert. Adding a resort
    /// with another currency means keeping its totals apart, not adding them here.
    static let currencyCode = "USD"

    /// "$1,204" or "$12.50": cents only when there are some.
    static func text(_ value: Decimal) -> String {
        let value = round(value)
        var whole = Decimal()
        var source = value
        NSDecimalRound(&whole, &source, 0, .plain)
        return value.formatted(.currency(code: currencyCode).precision(.fractionLength(whole == value ? 0 : 2)))
    }

    /// "$1,204" — for big headline figures, where cents are noise.
    static func headline(_ value: Decimal) -> String {
        abs(value) >= 100 ? value.formatted(.currency(code: currencyCode).precision(.fractionLength(0))) : text(value)
    }

    /// "+$12.50" / "−$5"
    static func signed(_ value: Decimal) -> String {
        value > 0 ? "+\(text(value))" : text(value)
    }

    static func percent(_ value: Decimal) -> String {
        value.formatted(.percent.precision(.fractionLength(0...1)))
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// An amount that can be typed. The value is the number; the text stays as you typed it.
struct AmountField: View {
    let title: String
    @Binding var amount: Decimal
    /// The one big number at the top of a form
    var isHeadline = false
    /// Opens the keypad as soon as the form appears
    var autofocus = false

    @State private var text = ""
    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 54

    var body: some View {
        Group {
            if isHeadline {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("$").font(Theme.figure(headlineSize * 0.6)).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("0", text: $text)
                        .font(Theme.figure(headlineSize))
                        .fixedSize(horizontal: true, vertical: false)
                        .monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { isFocused = true }
            } else {
                LabeledContent(title) {
                    TextField("$0", text: $text)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
            }
        }
        .keyboardType(.decimalPad)
        .focused($isFocused)
        .accessibilityLabel(title)
        .onChange(of: text) { _, new in
            let typed = Money.parse(new) ?? 0
            if typed != amount { amount = max(typed, 0) }
        }
        .onChange(of: amount, initial: true) { _, new in
            if (Money.parse(text) ?? 0) != new { text = Money.fieldText(new) }
        }
        .task { if autofocus { isFocused = true } }
    }
}

/// Whether a figure came from a receipt or is worked out. Always a word and a symbol, never just a color.
struct CertaintyLabel: View {
    let isConfirmed: Bool

    var body: some View {
        Label(isConfirmed ? "Confirmed" : "Estimated", systemImage: isConfirmed ? "checkmark.seal.fill" : "questionmark.circle")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isConfirmed ? Theme.gain : .secondary)
    }
}
