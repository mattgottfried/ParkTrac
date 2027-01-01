import SwiftUI

/// Enter the new pass's price, expiry, and tier when renewing — the old values are snapshotted
/// into a `PassPeriod` by the caller before this ever runs; this sheet just collects the new ones.
/// `isUpgrade`: a mid-year upgrade (e.g. adding Epic Universe) — the price is the upgrade price
/// and the expiry defaults to 12 months from today (`PassUpgrade.newExpiry`), not a year past
/// the old expiry. `epicChoice` non-nil shows an "Includes Epic Universe" toggle (Universal).
struct RenewPassSheet: View {
    let resortLabel: String
    let tierOptions: [String]
    var tierLabel: (String) -> String = { $0 }
    let currentTierRaw: String
    let oldCost: Double
    let oldExpiry: Date?
    var epicChoice: Bool? = nil
    var isUpgrade: Bool = false
    /// Upgrades that restart the pass at 12 months (Universal). Otherwise the old expiry stays.
    var upgradeRestartsYear: Bool = true
    /// Throw when the old pass year couldn't be saved: the sheet stays open and says so.
    let onRenew: (_ newCost: Double, _ newExpiry: Date, _ newTierRaw: String, _ epic: Bool?) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var costText = ""
    @State private var expiry = Date()
    @State private var tierRaw = ""
    @State private var epic = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Pass Tier", selection: $tierRaw) {
                        ForEach(tierOptions, id: \.self) { Text(tierLabel($0)).tag($0) }
                    }
                    if epicChoice != nil {
                        Toggle("Includes Epic Universe", isOn: $epic)
                    }
                    HStack {
                        Text(isUpgrade ? "Upgrade Price" : "New Cost")
                        Spacer()
                        Text("$")
                        TextField("e.g. 999", text: $costText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    DatePicker("New Expiry", selection: $expiry, displayedComponents: .date)
                } footer: {
                    if isUpgrade {
                        Text("\(upgradeRestartsYear ? "Enter what you paid to upgrade — Universal credits your current pass's unused value. The new expiry defaults to 12 months from today; change it if yours differs." : "Enter what you paid to upgrade. Check the expiry on your new pass and change it if it moved.") Your current \(resortLabel) pass year (\(oldCost, format: .currency(code: "USD"))) ends today and moves into Lifetime Savings history; a new pass year starts now at the upgrade price.")
                            .font(.caption)
                    } else {
                        Text("Your old \(resortLabel) pass (\(oldCost, format: .currency(code: "USD"))) moves into Lifetime Savings history — it keeps counting toward your all-time total, separate from this pass year.")
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("\(isUpgrade ? "Upgrade" : "Renew") \(resortLabel) Pass")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                    .fontWeight(.semibold)
                    .disabled(Double(costText) == nil || tierRaw.isEmpty)
                }
            }
            .onAppear {
                tierRaw = currentTierRaw
                epic = epicChoice ?? false
                expiry = isUpgrade
                    ? (upgradeRestartsYear ? PassUpgrade.newExpiry(upgradeDate: .now) : oldExpiry ?? PassUpgrade.newExpiry(upgradeDate: .now))
                    : Calendar.current.date(byAdding: .year, value: 1, to: oldExpiry ?? .now) ?? .now
            }
        }
        .presentationDetents([.medium])
        .alert("Your pass wasn't saved", isPresented: $saveFailed) {
            Button("Try Again") { save() }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("What you entered is still here.")
        }
    }

    private func save() {
        do {
            try onRenew(Double(costText) ?? 0, expiry, tierRaw, epicChoice == nil ? nil : epic)
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}
