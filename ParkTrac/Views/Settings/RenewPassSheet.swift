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
    let onRenew: (_ newCost: Double, _ newExpiry: Date, _ newTierRaw: String, _ epic: Bool?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var costText = ""
    @State private var expiry = Date()
    @State private var tierRaw = ""
    @State private var epic = false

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
                        Text("Enter what you paid to upgrade — Universal credits your current pass's unused value. The new expiry defaults to 12 months from today; change it if yours differs. Your current \(resortLabel) pass year (\(oldCost, format: .currency(code: "USD"))) ends today and moves into Lifetime Savings history; a new pass year starts now at the upgrade price.")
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
                    Button("Save") {
                        onRenew(Double(costText) ?? 0, expiry, tierRaw, epicChoice == nil ? nil : epic)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(Double(costText) == nil || tierRaw.isEmpty)
                }
            }
            .onAppear {
                tierRaw = currentTierRaw
                epic = epicChoice ?? false
                expiry = isUpgrade
                    ? PassUpgrade.newExpiry(upgradeDate: .now)
                    : Calendar.current.date(byAdding: .year, value: 1, to: oldExpiry ?? .now) ?? .now
            }
        }
        .presentationDetents([.medium])
    }
}
