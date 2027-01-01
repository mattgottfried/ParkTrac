import SwiftUI

/// Every pass in the household as a card to swipe, with what it's earned back underneath.
struct PocketWalletView: View {
    /// The card left showing last time
    @AppStorage("pocketWalletCard") private var cardId = ""

    var body: some View {
        PocketReader { book in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if book.passes.isEmpty {
                        PocketNoPassCard()
                    } else {
                        let current = book.passes.first { $0.id == cardId } ?? book.passes[0]
                        PocketPassStack(cards: book.passes, recoveries: book.passes.map(book.recovery), current: $cardId)
                        PocketPassDetail(card: current, book: book)
                            .padding(.horizontal, Theme.Space.gutter)
                            .id(current.id)
                    }
                }
                .padding(.vertical, Theme.Space.gutter)
            }
        }
        .navigationTitle("Pass Wallet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink { AnnualPassView() } label: { Label("Edit Passes", systemImage: "pencil") }
        }
        .pocketScreen()
    }
}

struct PocketNoPassCard: View {
    var body: some View {
        NavigationLink { AnnualPassView() } label: {
            HStack(spacing: 14) {
                IconBadge(symbol: "creditcard.fill", tint: Theme.accent, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Your Pass").font(.headline)
                    Text("Set the tier, price and expiry date to track what it earns back.").font(.subheadline).pocketQuiet()
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").pocketQuiet()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pocketCard()
        .padding(.horizontal, Theme.Space.gutter)
    }
}

// MARK: - Cards

/// Side-to-side cards; a plain stack at accessibility text sizes, where a card needs the full width
struct PocketPassStack: View {
    let cards: [PocketPassCard]
    let recoveries: [PocketRecovery]
    @Binding var current: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    Button { current = card.id } label: { PocketPassFace(card: card, recovery: recoveries[index]) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(card.id == selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
        } else {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            Button { show(card.id) } label: { PocketPassFace(card: card, recovery: recoveries[index]) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(card.id == selected ? .isSelected : [])
                                // One card a page on a phone, as many as fit on iPad
                                .containerRelativeFrame(.horizontal) { width, _ in min(width, 400) }
                                .scrollTransition { [reduceMotion] view, phase in
                                    view.scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.95)
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, Theme.Space.gutter, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: Binding(get: { selected }, set: { if let id = $0 { current = id } }), anchor: .center)
                if cards.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(cards) { card in
                            Capsule()
                                .fill(card.id == selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary.opacity(0.35)))
                                .frame(width: card.id == selected ? 18 : 7, height: 7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private var selected: String? { cards.contains { $0.id == current } ? current : cards.first?.id }

    private func show(_ id: String) {
        withAnimation(reduceMotion ? nil : .snappy) { current = id }
    }
}

struct PocketPassFace: View {
    let card: PocketPassCard
    let recovery: PocketRecovery
    @Environment(\.pocketContrast) private var strong

    private var color: PocketPassColor {
        PocketPreferences.shared.passColors[card.id].flatMap(PocketPassColor.init(rawValue:)) ?? .standard(card.resort)
    }

    var body: some View {
        let soft = Color.white.opacity(strong ? 1 : 0.78)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.resort.shortName.uppercased()).font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.gold)
                    Text(card.tier.name).font(Theme.display(24)).foregroundStyle(.white)
                    Text(([card.holderName] + card.addOns).joined(separator: " · ")).font(.subheadline).foregroundStyle(soft)
                }
                Spacer(minLength: 8)
                Image(systemName: card.resort.systemImage).font(.title2).foregroundStyle(.white.opacity(0.85)).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            if let fraction = recovery.fraction {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        PocketAmount(value: recovery.value, whole: true).font(.system(.title2, design: .rounded).weight(.bold)).fixedSize()
                        PocketText("of \(pocketMoney(recovery.cost, whole: true)) back, est.").font(.caption).foregroundStyle(soft)
                        Spacer(minLength: 4)
                        Text(recovery.isPaidOff ? "Paid Off" : fraction.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.gold)
                    }
                    PocketBar(fraction: fraction, fill: Theme.gold, track: .white.opacity(0.2))
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    PocketAmount(value: recovery.value, whole: true).font(.system(.title2, design: .rounded).weight(.bold)).fixedSize()
                    Text("earned, est. Add the price to see progress.").font(.caption).foregroundStyle(soft)
                }
            }
            HStack {
                Label(PocketRecovery.countdown(expiry: card.expiry), systemImage: "hourglass")
                Spacer()
                if let expiry = card.expiry { Text(PocketRecords.dayText(expiry)) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(soft)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 210, alignment: .leading)
        .background(LinearGradient(colors: color.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(.white.opacity(strong ? 0.7 : 0.14)))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A thin progress bar. Decorative: the number beside it says the same thing.
struct PocketBar: View {
    let fraction: Double
    var fill: Color = Theme.accent
    var track: Color = Theme.hairline

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: max(fraction > 0 ? 8 : 0, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 8)
        .animation(.snappy, value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: - Detail

private struct PocketPassDetail: View {
    let card: PocketPassCard
    let book: PocketBook

    var body: some View {
        let recovery = book.recovery(card)
        let ledger = book.yearLedger(card)
        VStack(alignment: .leading, spacing: 16) {
            recoveryCard(recovery, ledger: ledger)
            year(recovery)
            PocketBlockoutCard(card: card)
            VStack(spacing: 0) {
                NavigationLink { PocketBenefitsView(start: card.resort) } label: { PocketLinkLabel("Benefits & Limits", symbol: "tag.fill") }
                Divider()
                PocketManageLink(card: card) { PocketLinkLabel("Renew, Upgrade or Compare", symbol: "arrow.triangle.2.circlepath") }
                Divider()
                NavigationLink { AnnualPassView() } label: { PocketLinkLabel("Edit Tier, Price & Expiry", symbol: "pencil") }
                Divider()
                colors
            }
            .pocketCard(padding: 12)
        }
    }

    private func recoveryCard(_ recovery: PocketRecovery, ledger: PocketLedger) -> some View {
        let totals = recovery.totals
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Earned Back").font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                Spacer()
                PocketBasis(confirmed: false)
            }
            line("Tickets", totals.gate, note: "\(totals.visits) \(totals.visits == 1 ? "visit" : "visits") at the price saved with each")
            line("Parking", totals.parking, note: "At the posted price")
            line("Discounts", totals.discounts - totals.confirmed, note: "From \(card.tier.name)'s standard rates")
            if totals.confirmed > 0 { line("Discounts on receipts", totals.confirmed, note: "As entered", confirmed: true) }
            Divider()
            if recovery.cost > 0 {
                line(recovery.isPaidOff ? "Ahead by" : "Left to earn", abs(recovery.cost - recovery.value), strong: true)
            } else {
                Text("Add what the pass cost to see how much is left.").font(.footnote).pocketQuiet()
            }
            Text(card.yearStart.map { "Since you renewed on \(PocketRecords.dayText($0))." }
                 ?? "Counts everything logged, because no renewal is on record.")
                .font(.footnote).pocketQuiet()
            if !ledger.visits.isEmpty || ledger.purchases.contains(where: { ledger.discount($0) != 0 }) {
                NavigationLink {
                    PocketEntriesView(title: "\(card.tier.name) Entries",
                                      selection: book.selection(PocketEntries(visits: ledger.visits.map(\.ref),
                                                                              purchases: ledger.purchases.filter { ledger.discount($0) != 0 }.map(\.ref))))
                } label: { PocketLinkLabel("See What Counts", symbol: "list.bullet") }
            }
        }
        .pocketCard()
    }

    private func line(_ label: String, _ amount: Double, note: String? = nil, confirmed: Bool = false, strong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(label)
                    if confirmed { PocketBasis(confirmed: true) }
                }
                if let note { Text(note).font(.caption).pocketQuiet() }
            }
            Spacer(minLength: 8)
            PocketAmount(value: amount)
        }
        .font(strong ? .headline : .subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func year(_ recovery: PocketRecovery) -> some View {
        if let elapsed = PocketRecovery.yearElapsed(start: card.yearStart, expiry: card.expiry) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Pass Year").font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                labeledBar("Time gone by", elapsed, Theme.upcoming)
                if let fraction = recovery.fraction { labeledBar("Price earned back", fraction, Theme.accent) }
                Text(PocketRecovery.countdown(expiry: card.expiry) + (card.expiry.map { ", \(PocketRecords.dayText($0))" } ?? ""))
                    .font(.footnote).pocketQuiet()
            }
            .pocketCard()
        }
    }

    private func labeledBar(_ label: String, _ fraction: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(fraction.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            .font(.subheadline)
            PocketBar(fraction: fraction, fill: color)
        }
        .accessibilityElement(children: .combine)
    }

    private var colors: some View {
        Picker(selection: Binding(get: { PocketPreferences.shared.passColors[card.id] ?? "" },
                                  set: { PocketPreferences.shared.passColors[card.id] = $0.isEmpty ? nil : $0 })) {
            Text("\(card.resort.shortName)'s Color").tag("")
            ForEach(PocketPassColor.allCases) { Text($0.title).tag($0.rawValue) }
        } label: {
            Label("Card Color", systemImage: "paintpalette.fill")
        }
        .pickerStyle(.menu)
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}
