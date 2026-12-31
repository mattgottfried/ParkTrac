import SwiftUI

struct ParkComparisonView: View {
    let parkName: String
    let parkId: String
    let currentAvgWait: Double
    @State private var comparison: Double?

    var body: some View {
        Group {
            if let pct = comparison {
                let busier = pct > 0
                let absPct = Int(abs(pct).rounded())
                Label(
                    "\(absPct)% \(busier ? "busier" : "lighter") than usual",
                    systemImage: busier ? "arrow.up" : "arrow.down"
                )
                .font(.caption2)
                .foregroundStyle(busier ? .orange : .green)
            }
        }
        .task(id: "\(parkId)|\(currentAvgWait)") {
            let history = await WaitHistoryStore.shared.parkAverage(parkId: parkId)
            guard !Task.isCancelled else { return }
            comparison = WaitTimePredictionService.parkComparison(
                parkName: parkName, currentAvgWait: currentAvgWait, history: history)
        }
    }
}
