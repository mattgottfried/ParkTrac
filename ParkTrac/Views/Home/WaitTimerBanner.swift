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

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
                .foregroundStyle(.orange)
                .font(.body.weight(.semibold))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(appState.timerRideName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("Posted: \(appState.timerPostedMinutes)m")
                    Text("·")
                    Text(elapsedDisplay)
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Timing \(appState.timerRideName)")
            .accessibilityValue("Posted \(appState.timerPostedMinutes) minutes, waited \(Int(elapsed) / 60) minutes \(Int(elapsed) % 60) seconds")
            .accessibilityHint("Opens ride details")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { DeepLinkRouter.shared.open(.activeTimer) }

            Spacer()

            Button("Done") { finish() }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.green, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

            Button { appState.clearTimer() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel timer")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
        .contentShape(Rectangle())
        .onTapGesture { DeepLinkRouter.shared.open(.activeTimer) }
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
