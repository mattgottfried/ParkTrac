import SwiftUI
import SwiftData

struct WaitAccuracyCard: View {
    @Query(filter: #Predicate<RideLog> { $0.actualWaitMinutes != nil && $0.waitMinutes != nil })
    private var allTimedLogs: [RideLog]
    @Environment(AppState.self) private var appState

    private var timedLogs: [RideLog] {
        let resort = appState.selectedResort.rawValue
        return allTimedLogs.filter { $0.resort == resort }
    }

    private func average(_ minutes: [Int]) -> Double {
        Double(minutes.reduce(0, +)) / Double(max(1, minutes.count))
    }

    var body: some View {
        let timedLogs = timedLogs
        // Only show when there's data
        if timedLogs.count >= 1 {
            VStack(alignment: .leading, spacing: 12) {
                Label("Wait Time Accuracy", systemImage: "stopwatch")
                    .font(.headline)
                    .foregroundStyle(.orange)

                if timedLogs.count < 3 {
                    Text("Time \(3 - timedLogs.count) more ride\(3 - timedLogs.count == 1 ? "" : "s") to see accuracy stats")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    let posted = average(timedLogs.compactMap(\.waitMinutes))
                    let actual = average(timedLogs.compactMap(\.actualWaitMinutes))
                    HStack(spacing: 16) {
                        statPill(value: String(format: "%.0f min", posted), label: "Avg Posted", color: .blue)
                        statPill(value: String(format: "%.0f min", actual), label: "Avg Actual", color: .orange)
                        let diff = actual - posted
                        statPill(
                            value: String(format: "%+.0f min", diff),
                            label: diff >= 0 ? "Usually longer" : "Usually shorter",
                            color: diff >= 0 ? .red : .green
                        )
                    }
                }

                Text("\(timedLogs.count) ride\(timedLogs.count == 1 ? "" : "s") timed")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // Recent comparisons
                let recent = timedLogs.sorted { $0.riddenAt > $1.riddenAt }.prefix(3)
                ForEach(Array(recent), id: \.persistentModelID) { log in
                    HStack {
                        Text(log.rideName)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        if let posted = log.waitMinutes, let actual = log.actualWaitMinutes {
                            Text("\(posted)m posted")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("\(actual)m actual")
                                .font(.caption)
                                .foregroundStyle(actual < posted ? .green : actual > posted ? .red : .primary)
                        }
                    }
                }
            }
            .cardStyle()
        }
    }

    private func statPill(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
