import SwiftUI
import SwiftData

/// How your timed waits compare with the signs. Opens the rides behind it.
struct WaitAccuracyCard: View {
    @Query(filter: #Predicate<RideLog> { $0.actualWaitMinutes != nil && $0.waitMinutes != nil })
    private var allTimedLogs: [RideLog]
    @Environment(AppState.self) private var appState

    private static let enough = 3

    var body: some View {
        let resort = appState.selectedResort.rawValue
        let timed = allTimedLogs.filter { $0.resort == resort && !UndoDeleteCenter.shared.isHidden($0) }
        // Only show when there's data
        if !timed.isEmpty {
            NavigationLink { TimedWaitsPage() } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Waits").type(20, .bold, .serif)
                        Spacer()
                        Text("\(timed.count) timed").type(16, .bold, .rounded).monospacedDigit()
                    }
                    if timed.count < Self.enough {
                        Text("Time \(LookBackWords.count(Self.enough - timed.count, "more ride")) to see how the signs compare").type(16)
                    } else {
                        let posted = average(timed.compactMap(\.waitMinutes))
                        let actual = average(timed.compactMap(\.actualWaitMinutes))
                        Text(WaitWords.compared(actual - posted)).type(16)
                        Text("On average, posted \(Int(posted.rounded())) min and waited \(Int(actual.rounded()))").type(13.5).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .cardStyle(padding: 14)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the rides you timed")
        }
    }

    private func average(_ minutes: [Int]) -> Double {
        Double(minutes.reduce(0, +)) / Double(max(1, minutes.count))
    }
}

enum WaitWords {
    /// Waited minus posted, in a sentence
    static func compared(_ difference: Double) -> String {
        let minutes = Int(abs(difference).rounded())
        if minutes == 0 { return "You wait about as long as the sign says" }
        return "You wait about \(minutes) min \(difference < 0 ? "less" : "more") than the sign says"
    }
}
