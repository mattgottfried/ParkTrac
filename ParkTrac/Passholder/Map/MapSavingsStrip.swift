import SwiftUI

/// What this resort's pass has given back, above the ride list, with Log Visit beside it.
struct MapSavingsStrip: View {
    @Environment(AppState.self) private var appState
    private let store = SavingsStore.shared

    var body: some View {
        let resort = appState.selectedResort
        let query = SavingsQuery(resorts: [resort.rawValue])
        let hasPass = !store.book.currentPasses(query).isEmpty
        let isLogged = store.book.visits.contains { $0.resort == resort.rawValue && Calendar.current.isDateInToday($0.date) }
        HStack(spacing: 10) {
            Button {
                if hasPass { DeepLinkRouter.shared.tab = .savings } else { DeepLinkRouter.shared.show(.passes, in: .savings) }
            } label: {
                Group {
                    if hasPass { figures(store.book.summary(query)) } else { noPass(resort) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mapSavings")
            Button { LogCenter.shared.open(.visit) } label: {
                Label(isLogged ? "Logged" : "Log Visit", systemImage: isLogged ? "checkmark" : "ticket.fill")
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .foregroundStyle(isLogged ? Color.white : Theme.deepNavy)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(isLogged ? AnyShapeStyle(.white.opacity(0.16)) : AnyShapeStyle(Theme.gold), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isLogged ? "Logs another park today" : "Opens today's visit, ready to save")
            .accessibilityIdentifier("mapLogVisit")
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 11)
        .background(HeroBackground())
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .redacted(reason: store.isLoaded ? [] : .placeholder)
    }

    private func figures(_ summary: SavingsSummary) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("PASS SAVINGS").font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.gold)
            Text("\(Money.headline(summary.totalValue)) back")
                .font(Theme.figure(23)).monospacedDigit().contentTransition(.numericText())
            status(summary).font(.caption.weight(.medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func status(_ summary: SavingsSummary) -> some View {
        if let net = summary.netValue {
            if net >= 0 {
                Label("Paid off, \(Money.headline(net)) ahead", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color(red: 0.55, green: 0.90, blue: 0.66))
            } else {
                Text("\(Money.headline(-net)) to go").opacity(0.8)
            }
        } else {
            Text("Add what your pass cost").opacity(0.8)
        }
    }

    private func noPass(_ resort: ParkGroup) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("PASS SAVINGS").font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.gold)
            Text("Add your \(resort.tabName) pass").font(.headline)
            Text("See what it gives back").font(.caption).opacity(0.8)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}
