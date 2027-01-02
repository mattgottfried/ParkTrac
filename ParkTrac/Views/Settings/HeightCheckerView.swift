import SwiftUI

struct HeightCheckerView: View {
    @Environment(AppState.self) private var appState

    /// Child's height, stored in cm so switching units never drifts.
    @AppStorage("heightCheckerCm") private var heightCm: Double = 48 * 2.54
    /// Inches until the user turns on centimetres.
    @AppStorage("heightCheckerMetric") private var metricChoice: String = ""
    @Environment(WaitTimesViewModel.self) private var waitTimesVM
    private var resort: ParkGroup { appState.selectedResort }

    private var useCm: Bool {
        metricChoice == "cm"
    }

    private var useCmBinding: Binding<Bool> {
        // The height itself stays as it was entered
        Binding(get: { useCm }, set: { metricChoice = $0 ? "cm" : "in" })
    }

    /// The height in whole inches or centimeters, whichever is showing
    private var height: Binding<Int> {
        let metric = useCm
        return Binding(get: { HeightFormat.shown(cm: heightCm, metric: metric) },
                       set: { heightCm = metric ? Double($0) : Double($0) * 2.54 })
    }

    private static func words(_ value: Int, metric: Bool) -> String {
        metric ? "\(value) cm" : "\(value / 12) ft \(value % 12) in"
    }

    private static func minimum(_ info: RideInfo, metric: Bool) -> String? {
        metric ? HeightFormat.short(info, metric: true) : HeightFormat.inches(info).map { "\($0) in" }
    }

    var body: some View {
        let check = HeightCheck(resort: resort, listed: waitTimesVM.rideRoster(), heightCm: heightCm)
        SettingsScroll(title: "Height Checker", spacing: 14) {
            SettingsResortSwitch()
            heightCard
            SmallPrint((resort == .seaworld ? "SeaWorld and Aquatica. Shorter kids may need someone 14 or older with them. " : "Shorter kids may need someone with them. ")
                + "Any height doesn't always mean babies held in your arms. Check the sign at the entrance.")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(check.canRide.count)").type(40, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.gain)
                    .contentTransition(.numericText())
                Text("of \(check.canRide.count + check.cannotRide.count + check.notConfirmed.count) rides are OK at this height").type(17)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            if !check.cannotRide.isEmpty { card("Can't ride", check.cannotRide, .no) }
            if !check.canRide.isEmpty { card("Can ride", check.canRide, .yes) }
            if !check.notConfirmed.isEmpty { card("Height not confirmed", check.notConfirmed, .unknown) }
        }
    }

    private var heightCard: some View {
        let metric = useCm
        return VStack(spacing: 12) {
            SideBySide {
                Text("Child's height").type(17, .semibold)
            } trailing: {
                RoundStepper(label: "Child's height", value: height, range: metric ? 60...205 : 24...80,
                             text: { Self.words($0, metric: metric) })
            }
            SideBySide {
                Text("Shown in").type(16).foregroundStyle(.secondary)
            } trailing: {
                CapsulePicker(choices: [(false, "Inches"), (true, "Centimeters")], selection: useCmBinding).frame(width: 232)
            }
        }
        .cardStyle()
    }

    private enum Answer { case yes, no, unknown }

    /// "40 in", or what stands in the way
    private func limit(_ info: RideInfo, _ answer: Answer, metric: Bool) -> String {
        if answer == .unknown { return "Ask at the ride" }
        if let most = info.maxInches, info.isTooTall(heightCm: heightCm) { return metric ? "Up to \(HeightFormat.centimetres(atMost: most)) cm" : "Up to \(most) in" }
        let minimum = Self.minimum(info, metric: metric)
        return answer == .no ? "Needs \(minimum ?? "")" : minimum ?? "Any height"
    }

    private static func atLeast(_ inches: Int, metric: Bool) -> String {
        metric ? "\(HeightFormat.centimetres(atLeast: inches)) cm" : "\(inches) in"
    }

    /// Tall enough to ride, but not alone; and a ride with two versions
    private func detail(_ info: RideInfo, _ answer: Answer, metric: Bool) -> String? {
        guard answer == .yes else { return nil }
        let alone = info.aloneInches.flatMap { least in
            heightCm + 0.01 < Double(least) * 2.54 ? "Only with a companion until \(Self.atLeast(least, metric: metric))" : nil
        }
        let parts = [alone, info.heightNote].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    private func card(_ title: String, _ rides: [HeightCheck.Ride], _ answer: Answer) -> some View {
        let metric = useCm
        return LazyVStack(alignment: .leading, spacing: 8) {
            CardTitle("\(title), \(rides.count) \(rides.count == 1 ? "ride" : "rides")")
            ForEach(rides, id: \.name) { ride in
                if ride.name != rides.first?.name { RowDivider() }
                let limit = limit(ride.info, answer, metric: metric), detail = detail(ride.info, answer, metric: metric)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ride.name).type(16, .semibold).lineLimit(2)
                        if let detail { Text(detail).type(13.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 8)
                    Text(limit)
                        .type(15, .semibold)
                        .foregroundStyle(answer == .no ? Theme.loss : Color.secondary)
                        .fixedSize()
                }
                .frame(minHeight: 30)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ride.name)
                .accessibilityValue(spoken(ride.info, answer) + (detail.map { ". \($0)" } ?? ""))
            }
        }
        .cardStyle()
    }

    private func spoken(_ info: RideInfo, _ answer: Answer) -> String {
        if answer == .unknown { return "Height not confirmed, ask at the ride" }
        if info.isTooTall(heightCm: heightCm) { return "Too tall" }
        guard let minimum = HeightFormat.spoken(info, metric: useCm) else { return "Any height" }
        return answer == .no ? "Too short, needs \(minimum)" : "Can ride, needs \(minimum)"
    }
}
