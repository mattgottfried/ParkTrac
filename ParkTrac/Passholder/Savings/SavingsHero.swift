import SwiftUI

/// The answer to "have I gotten enough back for what I paid?": paid off or how much is left, over
/// what was paid and what came back. Used on each pass's own page; the
/// Savings tab draws the same summary as a ring and a receipt (`PassRings.swift`).
struct SavingsHero: View {
    let eyebrow: String
    let summary: SavingsSummary
    /// Shown under the figure when no pass price applies (a day, a trip)
    var plainCaption = "gotten back"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(eyebrow).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.gold)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 2) {
                Text(answer)
                    .figureFont(42, relativeTo: .largeTitle)
                    .foregroundStyle(summary.hasPaidOff ? Theme.gain : .white)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                Text(caption).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let cost = summary.passCost, let recovered = summary.recovered {
                RecoveryBar(recovered: recovered, track: .white.opacity(0.16), fill: Theme.gold, height: 10)
                SideBySide(alignment: .top) {
                    figure(Money.headline(summary.passValue), "Gotten back", .leading)
                } trailing: {
                    figure(Money.headline(cost), "You paid", .trailing)
                }
            }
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

    private var answer: String {
        guard let net = summary.netValue else { return Money.headline(summary.totalValue) }
        return net >= 0 ? "Paid off" : "\(Money.headline(-net)) to go"
    }

    private var caption: String {
        guard let net = summary.netValue else { return plainCaption }
        if net >= 0 {
            let when = summary.breakEvenDate.map { ", broke even \($0.formatted(.dateTime.month(.abbreviated).day().year()))" } ?? ""
            return net == 0 ? "You've gotten back exactly what you paid" : "\(Money.headline(net)) ahead\(when)"
        }
        guard let visits = summary.visitsToBreakEven else { return "Until it pays for itself" }
        return "About \(visits) more visit\(visits == 1 ? "" : "s") to break even"
    }

    private func figure(_ value: String, _ label: String, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(value).figureFont(20).foregroundStyle(.white).monospacedDigit().oneLineFigure().contentTransition(.numericText())
            Text(label).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.75))
        }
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
