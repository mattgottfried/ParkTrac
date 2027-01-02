import SwiftUI

/// Pure math behind the tip calculator — kept separate from the view so it's testable.
struct TipCalculator: Equatable {
    let bill: Double
    let tipPercent: Double
    let people: Int

    var tipAmount: Double { bill * tipPercent / 100 }
    var total: Double { bill + tipAmount }
    var perPerson: Double { people > 0 ? total / Double(people) : total }
}

/// Settings → Tools: a quick tip/split calculator in the resort's currency, for table service
/// dining (quick service rarely takes tips at these resorts).
struct TipCalculatorView: View {
    @Environment(AppState.self) private var appState

    @AppStorage("tipCalculatorPercent") private var tipPercent: Double = 18
    @State private var billText: String = ""
    @State private var people: Int = 1

    private static let quickPercents: [Double] = [15, 18, 20, 25]

    private var bill: Double { Double(billText.replacingOccurrences(of: ",", with: ".")) ?? 0 }
    private var result: TipCalculator { TipCalculator(bill: bill, tipPercent: tipPercent, people: people) }
    private var currencyCode: String { appState.selectedResort.currencyCode }

    /// The stepper counts in whole percents
    private var wholePercent: Binding<Int> { Binding(get: { Int(tipPercent) }, set: { tipPercent = Double($0) }) }

    private func money(_ value: Double) -> String { value.formatted(.currency(code: currencyCode)) }

    var body: some View {
        SettingsScroll(title: "Tip Calculator") {
            answer
            VStack(alignment: .leading, spacing: 12) {
                CardTitle("Bill")
                HStack(spacing: 6) {
                    Text("$").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("0.00", text: $billText).keyboardType(.decimalPad).accessibilityLabel("Bill")
                }
                .type(30, .bold, .rounded)
                .padding(.horizontal, 16)
                .frame(minHeight: 60)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
            }
            .cardStyle()
            VStack(alignment: .leading, spacing: 12) {
                CardTitle("Tip")
                WrappingRow {
                    ForEach(Self.quickPercents, id: \.self) { percent in
                        ChoiceChip(title: "\(Int(percent))%", isSelected: tipPercent == percent) { tipPercent = percent }
                    }
                }
                SideBySide {
                    Text("Another amount").type(16)
                } trailing: {
                    RoundStepper(label: "Tip percent", value: wholePercent, range: 0...100, text: { "\($0)%" })
                }
            }
            .cardStyle()
            SideBySide {
                Text("Split").type(20, .bold, .serif).accessibilityAddTraits(.isHeader)
            } trailing: {
                RoundStepper(label: "Split", value: $people, range: 1...20, text: { $0 == 1 ? "1 person" : "\($0) people" })
            }
            .cardStyle()
        }
    }

    /// What each person pays, or the whole total when it isn't split
    private var answer: some View {
        let result = result
        let isSplit = people > 1
        return HeroPanel {
            Text(isSplit ? "Each person pays" : "Total with tip").type(15, .semibold).foregroundStyle(Theme.gold)
            Text(money(isSplit ? result.perPerson : result.total))
                .type(46, .bold, .rounded).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            HStack {
                HeroStat(money(result.tipAmount), "Tip")
                if isSplit { HeroStat(money(result.total), "Total with tip") } else { HeroStat(money(result.bill), "Bill") }
                HeroStat("\(people)", people == 1 ? "Person" : "People")
            }
            .padding(.top, 4)
        }
    }
}
