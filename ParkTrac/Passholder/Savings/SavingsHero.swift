import SwiftUI

/// The headline: what the pass has been worth, how much of its price has come back, and what's
/// left. Used on Home, Savings and each pass, so the same numbers always look the same.
struct SavingsHero: View {
    let eyebrow: String
    let summary: SavingsSummary
    /// Shown under the figure when no pass price applies (a day, a trip)
    var plainCaption = "in pass value"

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(eyebrow.uppercased()).font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.gold)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 2) {
                Text(Money.headline(summary.totalValue))
                    .figureFont(46, relativeTo: .largeTitle)
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text(caption).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.78))
            }

            if let recovered = summary.recovered {
                VStack(alignment: .leading, spacing: 8) {
                    RecoveryBar(recovered: recovered, track: .white.opacity(0.16), fill: Theme.gold, height: 10)
                    Label(status(recovered), systemImage: summary.hasPaidOff ? "checkmark.seal.fill" : "flag.checkered")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(summary.hasPaidOff ? Theme.gain : .white)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            pills
        }
        // Its own height, always: offered less, the figures shrink and leave a gap under the card
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HeroBackground() }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        guard let cost = summary.passCost else { return plainCaption }
        if summary.valueWithoutPass != 0 { return "in value, \(Money.headline(summary.valueWithoutPass)) of it without a pass" }
        return "in value from \(Money.headline(cost)) in passes"
    }

    private func status(_ recovered: Double) -> String {
        let net = summary.netValue ?? 0
        if net >= 0 {
            let when = summary.breakEvenDate.map { " on \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""
            return "Paid for itself\(when). \(Money.headline(net)) ahead"
        }
        var text = "\(Money.percent(recovered)) back, \(Money.headline(-net)) to go"
        if let visits = summary.visitsToBreakEven { text += ", about \(visits) more visit\(visits == 1 ? "" : "s")" }
        return text
    }

    private var pills: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if let net = summary.netValue { pill(Money.signedHeadline(net), "Net") }
            pill("\(summary.visits)", summary.visits == 1 ? "Visit" : "Visits")
            if let perVisit = summary.costPerVisit { pill(Money.text(perVisit), "Cost per Visit") }
            else if let average = summary.averagePerVisit { pill(Money.text(average), "Value per Visit") }
        }
    }

    private func pill(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).figureFont(17).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

extension Money {
    /// "+$312" / "−$188"
    static func signedHeadline(_ value: Decimal) -> String { value > 0 ? "+\(headline(value))" : headline(value) }
    /// "+$428" that never breaks after the plus when a button's label takes two lines
    static func signedUnbroken(_ value: Decimal) -> String { signed(value).replacingOccurrences(of: "+", with: "+\u{2060}") }
}

/// Asks for a pass price instead of showing a net figure that would be wrong without it.
struct MissingPriceCard: View {
    let passes: [LedgerPass]
    private let store = SavingsStore.shared

    var body: some View {
        if let pass = passes.first, let resort = ParkGroup(rawValue: pass.resort) {
            NavigationLink(value: AppRoute.pass(resort, holder: pass.holder)) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "tag.fill", tint: Theme.accent, size: 36).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add what you paid").font(.headline)
                        Text("\(store.name(for: pass.holder)) · \(resort.shortName) \(pass.tierName). Without it there's no break-even to show.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .cardStyle()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addPassPrice")
        }
    }
}
