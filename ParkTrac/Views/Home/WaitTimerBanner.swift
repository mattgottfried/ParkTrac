import SwiftUI
import Combine
import SwiftData

struct WaitTimerBanner: View {
    let appState: AppState
    @Environment(\.modelContext) private var modelContext
    @State private var now = Date()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var elapsed: TimeInterval {
        guard let start = appState.timerStartDate else { return 0 }
        return max(0, now.timeIntervalSince(start))
    }

    private var elapsedDisplay: String {
        let total = Int(elapsed)
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    private var line: String {
        let posted = appState.timerPostedMinutes
        return "In line \(elapsedDisplay)" + (posted > 0 ? ", posted \(posted) min" : "")
    }

    var body: some View {
        NoticeRow(symbol: "stopwatch.fill", title: appState.timerRideName, detail: line,
                  hint: "Opens ride details", open: { DeepLinkRouter.shared.open(.activeTimer) }) {
            HStack(spacing: 4) {
                Button("Done") { finish() }.buttonStyle(.smallQuiet).fixedSize()
                Button { appState.clearTimer() } label: { NoticeCross() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel timer")
            }
        }
        .accessibilityElement(children: .contain)
        .onReceive(ticker) { now = $0 }
    }

    private func finish() {
        guard let start = appState.timerStartDate else { appState.clearTimer(); return }
        save(actualMinutes: max(1, Int(Date().timeIntervalSince(start) / 60)), start: start)
    }

    /// The timer keeps running until its log is saved. Trying again keeps the time you stopped it at.
    private func save(actualMinutes: Int, start: Date) {
        let log = WaitTimerLog(
            rideId: appState.timerRideId ?? "",
            rideName: appState.timerRideName,
            resort: appState.timerResort,
            postedMinutes: appState.timerPostedMinutes,
            actualMinutes: actualMinutes,
            startedAt: start
        )
        do {
            try modelContext.insertAndSave(log)
            appState.clearTimer()
        } catch {
            SaveFailureCenter.shared.report(SaveFailure("Your wait", error, hint: "The timer is still running.") {
                guard appState.timerStartDate == start else { return }   // cancelled meanwhile
                save(actualMinutes: actualMinutes, start: start)
            })
        }
    }
}
