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
        Binding(get: { useCm }, set: { newValue in
            metricChoice = newValue ? "cm" : "in"
            // Snap to a whole unit so the stepper shows round numbers
            heightCm = newValue ? heightCm.rounded() : (heightCm / 2.54).rounded() * 2.54
        })
    }

    private var rides: [(name: String, info: RideInfo)] {
        // Disney and Universal share one table, so keep the rides this resort is listing
        let roster = waitTimesVM.rideRoster()
        let listed = Dictionary(roster.compactMap { name in RideMetadata.info(for: name, resort: resort).map { (name, $0) } },
                                uniquingKeysWith: { first, _ in first })
        return (listed.isEmpty ? RideMetadata.catalog(for: resort) : listed)
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    /// The height in whole inches or centimeters, whichever is showing
    private var height: Binding<Int> {
        let metric = useCm
        return Binding(get: { Int((metric ? heightCm : heightCm / 2.54).rounded()) },
                       set: { heightCm = metric ? Double($0) : Double($0) * 2.54 })
    }

    private static func words(_ value: Int, metric: Bool) -> String {
        metric ? "\(value) cm" : "\(value / 12) ft \(value % 12) in"
    }

    private static func minimum(_ info: RideInfo, metric: Bool) -> String? {
        metric ? HeightFormat.short(info, metric: true) : HeightFormat.inches(info).map { "\($0) in" }
    }

    var body: some View {
        let rides = rides
        let canRide = rides.filter { $0.info.allows(heightCm: heightCm) }
        let tooShort = rides.filter { !$0.info.allows(heightCm: heightCm) }
        SettingsScroll(title: "Height Checker", spacing: 14) {
            SettingsResortSwitch()
            heightCard
            if resort == .seaworld {
                SmallPrint("SeaWorld and Aquatica. On several rides shorter kids need an adult (14 or older) riding with them, including some listed as any height. Slides without a confirmed height aren't listed. Check the sign at the entrance.")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(canRide.count)").type(40, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.gain)
                    .contentTransition(.numericText())
                Text("of \(rides.count) rides are OK at this height").type(17)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            if !tooShort.isEmpty { card("Too short", tooShort, isTooShort: true) }
            if !canRide.isEmpty { card("Can ride", canRide, isTooShort: false) }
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

    private func card(_ title: String, _ rides: [(name: String, info: RideInfo)], isTooShort: Bool) -> some View {
        let metric = useCm
        return LazyVStack(alignment: .leading, spacing: 8) {
            CardTitle("\(title), \(rides.count) \(rides.count == 1 ? "ride" : "rides")")
            ForEach(rides, id: \.name) { ride in
                if ride.name != rides.first?.name { RowDivider() }
                let minimum = Self.minimum(ride.info, metric: metric)
                HStack(spacing: 8) {
                    Text(ride.name).type(16, .semibold).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(isTooShort ? "Needs \(minimum ?? "")" : minimum ?? "Any height")
                        .type(15, .semibold)
                        .foregroundStyle(isTooShort ? Theme.loss : Color.secondary)
                        .fixedSize()
                }
                .frame(minHeight: 30)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ride.name)
                .accessibilityValue(spoken(ride.info, isTooShort: isTooShort))
            }
        }
        .cardStyle()
    }

    private func spoken(_ info: RideInfo, isTooShort: Bool) -> String {
        guard let minimum = HeightFormat.spoken(info, metric: useCm) else { return "Any height" }
        return isTooShort ? "Too short, needs \(minimum)" : "Can ride, needs \(minimum)"
    }
}
