import SwiftUI

extension SavingsMilestone {
    var title: String {
        switch kind {
        case .firstVisit:           return "First visit logged"
        case .visits(let count):    return "\(count) visits"
        case .saved(let amount):    return "\(Money.headline(Decimal(amount))) in pass value"
        case .breakEven(let pass):  return "\(pass) paid for itself"
        case .anniversary(let n):   return n == 1 ? "One year as a passholder" : "\(n) years as a passholder"
        }
    }
    var symbol: String {
        switch kind {
        case .firstVisit:  return "flag.fill"
        case .visits:      return "ticket.fill"
        case .saved:       return "dollarsign.circle.fill"
        case .breakEven:   return "checkmark.seal.fill"
        case .anniversary: return "birthday.cake.fill"
        }
    }
}

/// Every milestone reached, and the next ones to go.
struct MilestonesView: View {
    @Environment(AppState.self) private var appState
    private let store = SavingsStore.shared

    var body: some View {
        let resort = appState.selectedResort
        let book = store.book.only(resort)
        let reached = book.milestones()
        let lifetime = book.summary(SavingsQuery(scope: .lifetime))
        let nextVisits = SavingsMilestone.visitMarks.first { $0 > lifetime.visits }
        let nextSaved = SavingsMilestone.savedMarks.first { Decimal($0) > lifetime.totalValue }
        List {
            Section("Next") {
                if let nextVisits {
                    progress("\(nextVisits) visits", "ticket.fill", "\(lifetime.visits) so far", Double(lifetime.visits) / Double(nextVisits))
                }
                if let nextSaved {
                    progress("\(Money.headline(Decimal(nextSaved))) in pass value", "dollarsign.circle.fill", "\(Money.headline(lifetime.totalValue)) so far",
                             Money.double(lifetime.totalValue) / Double(nextSaved))
                }
                if nextVisits == nil, nextSaved == nil { Text("You've passed every one.") }
            }
            Section("Reached") {
                if reached.isEmpty { Text("Log a visit to reach your first one.").foregroundStyle(.secondary) }
                ForEach(reached) { milestone in
                    LedgerRow(symbol: milestone.symbol, tint: Theme.accent, title: milestone.title,
                              detail: milestone.date.formatted(date: .long, time: .omitted))
                }
            }
        }
        .canvasBackground()
        .navigationTitle("Milestones")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { PassholderPrefs.shared.markMilestonesSeen(reached.map { $0.seenKey(at: resort) }) }
    }

    private func progress(_ title: String, _ symbol: String, _ detail: String, _ done: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LedgerRow(symbol: symbol, tint: .gray, title: title, detail: detail)
            ProgressView(value: min(max(done, 0), 1)).tint(Theme.accent).accessibilityHidden(true)
        }
    }
}
