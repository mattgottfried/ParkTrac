import SwiftUI

/// How much of a pass's price has come back, as a ring. Closed and green once it's paid off.
struct PassRing: View {
    let summary: SavingsSummary
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 104

    var body: some View {
        let recovered = summary.recovered ?? 0
        ZStack {
            Circle().stroke(Theme.hairline, lineWidth: 11)
            Circle()
                .trim(from: 0, to: min(max(recovered, 0), 1))
                .stroke(summary.hasPaidOff ? Theme.gain : Theme.accent, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label(recovered))
                .figureFont(summary.hasPaidOff ? 18 : 23, relativeTo: .title3)
                .foregroundStyle(summary.hasPaidOff ? Theme.gain : .primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 16)
        }
        .padding(6)
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.5), value: recovered)
    }

    private func label(_ recovered: Double) -> String {
        if summary.passCost == nil { return "–" }
        if summary.hasPaidOff { return "Paid off" }
        // Never "100%" while something's still owed
        return "\(min(99, max(0, Int((recovered * 100).rounded()))))%"
    }
}

/// Every pass side by side. Tapping one shows its receipt.
struct PassRings: View {
    let answers: [PassAnswer]
    let selectedId: String?
    let onSelect: (PassAnswer) -> Void
    private let store = SavingsStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = answers.count == 1 || typeSize.isAccessibilitySize ? 1 : 2
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            ForEach(answers) { answer in
                Button { onSelect(answer) } label: { tile(answer, isSelected: answer.id == selectedId && answers.count > 1) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(answer.id == selectedId ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("passRing-\(answer.holder)")
            }
        }
    }

    private func tile(_ answer: PassAnswer, isSelected: Bool) -> some View {
        VStack(spacing: 8) {
            PassRing(summary: answer.summary)
            VStack(spacing: 2) {
                Text(store.name(for: answer.holder)).font(.headline).lineLimit(1)
                if let ended { Text(ended(answer)).font(.caption).foregroundStyle(.secondary) }
                Text(status(answer.summary)).font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(answer.summary.hasPaidOff ? Theme.gain : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .cardStyle()
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: isSelected ? 2 : 0)
        }
        .contentShape(Rectangle())
    }

    /// Past pass years can show the same person twice, so those say when each one ended
    private var ended: ((PassAnswer) -> String)? {
        guard case .pastYears = answers.first?.query.scope else { return nil }
        return { $0.summary.passes.first?.end.map { "Ended \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "" }
    }

    private func status(_ summary: SavingsSummary) -> String {
        guard let net = summary.netValue else { return "Add what it cost" }
        return net >= 0 ? "\(Money.headline(net)) ahead" : "\(Money.headline(-net)) to go"
    }
}

/// What was paid, less everything that came back, down to what's left. Each line opens the
/// entries behind it.
struct SavingsReceipt: View {
    let title: String
    let query: SavingsQuery
    let summary: SavingsSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).displayFont(20).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
            if let cost = summary.passCost {
                FigureRow(title: summary.passes.count > 1 ? "You paid for \(summary.passes.count) passes" : "You paid", value: Money.text(cost))
                    .frame(minHeight: 36)
                Divider()
            }
            if query.includeAdmission { line("Tickets you didn't buy", summary.estimatedAdmission, .admission) }
            line("Parking", summary.estimatedParking, .parking)
            line("Discounts", summary.confirmedDiscounts + summary.estimatedDiscounts, .discounts)
            Divider()
            NavigationLink(value: AppRoute.valueLines(query, .total)) {
                VStack(alignment: .leading, spacing: 2) {
                    FigureRow(title: totalTitle, value: Money.text(totalAmount), valueColor: summary.hasPaidOff ? Theme.gain : .primary, isStrong: true)
                    if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows every entry")
            .accessibilityIdentifier("savingsTotal")
            .padding(.top, 4)
        }
        .cardStyle()
    }

    private func line(_ title: String, _ amount: Decimal, _ part: ValuePart) -> some View {
        NavigationLink(value: AppRoute.valueLines(query, part)) {
            HStack(spacing: 8) {
                FigureRow(title: title, value: Money.text(summary.passCost == nil ? amount : -amount), valueColor: .secondary)
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var totalTitle: String {
        guard let net = summary.netValue else { return "Gotten back" }
        return net >= 0 ? "Ahead" : "Still to earn back"
    }
    private var totalAmount: Decimal { summary.netValue.map { abs($0) } ?? summary.totalValue }

    private var note: String? {
        if let date = summary.breakEvenDate { return "Broke even \(date.formatted(.dateTime.month(.abbreviated).day().year()))" }
        return summary.visitsToBreakEven.map { "About \($0) more visit\($0 == 1 ? "" : "s")" }
    }
}
