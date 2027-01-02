import SwiftUI
import Combine
import SwiftData

struct ReturnTimeBanner: View {
    @Query(sort: \PlanItem.sortOrder) private var allItems: [PlanItem]
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @State private var now = Date()
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var urgentPasses: [PlanItem] {
        let resort = appState.selectedResort.rawValue
        let today = Calendar.current.startOfDay(for: now)
        return allItems.filter { item in
            guard (item.kind == "ll" || item.kind == "aap") && !item.isDone else { return false }
            guard item.resort == resort else { return false }
            guard Calendar.current.isDate(item.date, inSameDayAs: today) else { return false }
            guard let end = item.llReturnEnd, end != .distantFuture else { return false }
            let minsLeft = end.timeIntervalSince(now) / 60
            return minsLeft > 0 && minsLeft <= 15   // within 15 min of closing
        }
    }

    var body: some View {
        let passes = urgentPasses
        // In a stack of its own, so the clock keeps ticking while there's nothing to show
        VStack(spacing: 0) {
            ForEach(passes) { pass in
                if let end = pass.llReturnEnd { notice(pass, end: end) }
            }
        }
        .onReceive(ticker) { now = $0 }
        .animation(.spring(response: 0.35), value: passes.map(\.id))
    }

    /// Red in the last five minutes
    private func notice(_ pass: PlanItem, end: Date) -> some View {
        let minsLeft = Int(end.timeIntervalSince(now) / 60)
        let isUrgent = minsLeft <= 5
        return NoticeRow(symbol: "bolt.fill", tint: isUrgent ? Theme.loss : Theme.accentText, title: pass.title,
                         detail: "Return window closes in \(minsLeft) min", isUrgent: isUrgent,
                         hint: "Opens My Day", open: { DeepLinkRouter.shared.open(.plan) }) {
            Button("Done") {
                withAnimation { pass.isDone = true }
                context.saveOrReport("Your return time")
            }
            .buttonStyle(.smallGold)
        }
        .accessibilityElement(children: .contain)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
