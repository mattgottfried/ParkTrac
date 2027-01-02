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

    private var check: HeightCheck {
        HeightCheck(resort: resort, listed: waitTimesVM.rideRoster(), heightCm: heightCm)
    }

    var body: some View {
        let check = check
        let eligibleRides = check.canRide, ineligibleRides = check.cannotRide, unconfirmed = check.notConfirmed
        Form {
            Section {
                Toggle("Use centimetres", isOn: useCmBinding)
                Stepper(HeightFormat.guest(cm: heightCm, metric: useCm),
                        value: $heightCm, in: 60...205, step: useCm ? 1 : 2.54)
            } header: { Text("Child's height") } footer: {
                if resort == .seaworld {
                    Text("SeaWorld and Aquatica. On several rides shorter kids need an adult (14 or older) riding with them, including some listed as \"No req\". Check the sign at the entrance.")
                }
            }

            Section {
                Label("\(eligibleRides.count) of \(eligibleRides.count + ineligibleRides.count + unconfirmed.count) attractions eligible",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            Section("Can ride (\(eligibleRides.count))") {
                ForEach(eligibleRides, id: \.name) { (name, info) in
                    HStack {
                        Label(name, systemImage: info.type.systemImage)
                            .font(.subheadline).lineLimit(1)
                        Spacer()
                        Text(HeightFormat.short(info, metric: useCm) ?? "No req")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if !ineligibleRides.isEmpty {
                Section("Can't ride (\(ineligibleRides.count))") {
                    ForEach(ineligibleRides, id: \.name) { (name, info) in
                        HStack {
                            Label(name, systemImage: info.type.systemImage)
                                .font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
                            Spacer()
                            Text(limit(info))
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }

            if !unconfirmed.isEmpty {
                Section {
                    ForEach(unconfirmed, id: \.name) { (name, info) in
                        Label(name, systemImage: info.type.systemImage)
                            .font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
                    }
                } header: { Text("Height not confirmed (\(unconfirmed.count))") } footer: {
                    Text("The park's own page doesn't settle these. Check the sign at the entrance.")
                }
            }
        }
        .navigationTitle("Height Checker")
    }

    private func limit(_ info: RideInfo) -> String {
        if let most = info.maxInches, info.isTooTall(heightCm: heightCm) {
            return "Up to \(HeightFormat.guest(cm: Double(most) * 2.54, metric: useCm))"
        }
        return "Need \(HeightFormat.short(info, metric: useCm) ?? "")"
    }
}
