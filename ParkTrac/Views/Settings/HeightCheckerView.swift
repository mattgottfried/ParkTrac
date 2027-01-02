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

    private var eligibleRides: [(name: String, info: RideInfo)] {
        rides.filter { $0.info.allows(heightCm: heightCm) }
    }

    private var ineligibleRides: [(name: String, info: RideInfo)] {
        rides.filter { !$0.info.allows(heightCm: heightCm) }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Use centimetres", isOn: useCmBinding)
                Stepper(HeightFormat.guest(cm: heightCm, metric: useCm),
                        value: $heightCm, in: 60...205, step: useCm ? 1 : 2.54)
            } header: { Text("Child's height") } footer: {
                if resort == .seaworld {
                    Text("SeaWorld and Aquatica. On several rides shorter kids need an adult (14 or older) riding with them, including some listed as \"No req\". Slides without a confirmed height aren't listed. Check the sign at the entrance.")
                }
            }

            Section {
                Label("\(eligibleRides.count) of \(rides.count) attractions eligible",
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
                Section("Too short (\(ineligibleRides.count))") {
                    ForEach(ineligibleRides, id: \.name) { (name, info) in
                        HStack {
                            Label(name, systemImage: info.type.systemImage)
                                .font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
                            Spacer()
                            Text("Need \(HeightFormat.short(info, metric: useCm) ?? "")")
                                .font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
        }
        .navigationTitle("Height Checker")
    }
}
