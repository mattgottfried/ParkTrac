import SwiftUI

/// Enter the new pass's tier, price and end date when renewing. The caller closes the old pass
/// year into a `PassPeriod`; this sheet just collects the new values.
/// `isUpgrade`: a mid-year upgrade (e.g. adding Epic Universe). The price is the upgrade price
/// and the end date defaults to 12 months from today (`PassUpgrade.newExpiry`), not a year past
/// the old one. `epicChoice` non-nil shows an "Includes Epic Universe" switch (Universal).
struct RenewPassSheet: View {
    let resortLabel: String
    let tierOptions: [String]
    var tierLabel: (String) -> String = { $0 }
    let currentTierRaw: String
    let oldCost: Double
    let oldExpiry: Date?
    var epicChoice: Bool? = nil
    var isUpgrade: Bool = false
    /// Upgrades that restart the pass at 12 months (Universal). Otherwise the old end date stays.
    var upgradeRestartsYear: Bool = true
    /// Whose pass, for the line under the title; nil = not said
    var holderName: String? = nil
    /// Throw when the old pass year couldn't be saved: the sheet stays open and says so.
    let onRenew: (_ newCost: Double, _ newExpiry: Date, _ newTierRaw: String, _ epic: Bool?) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var costText = ""
    @State private var expiry = Date()
    @State private var tierRaw = ""
    @State private var epic = false
    @State private var saveFailure: SaveFailure?
    @FocusState private var isTyping: Bool

    private var cost: Double? { Money.parse(costText).map(Money.double).flatMap { $0 >= 0 ? $0 : nil } }

    /// "Disney World" and "Universal Orlando" read long in a title
    private var shortResort: String {
        resortLabel.replacingOccurrences(of: " World", with: "").replacingOccurrences(of: " Orlando", with: "")
    }

    private var subtitle: String {
        let pass = tierLabel(currentTierRaw)
        if isUpgrade {
            let extra = epicChoice.map { $0 ? " with Epic Universe" : " without Epic Universe" } ?? ""
            return holderName.map { "\($0) has a \(pass)\(extra)" } ?? "Now a \(pass)\(extra)"
        }
        let named = holderName.map { "\($0)'s \(pass)" } ?? pass
        guard let oldExpiry else { return named }
        let verb = oldExpiry < Calendar.current.startOfDay(for: .now) ? "ended" : "ends"
        return "\(named) \(verb) \(oldExpiry.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    /// What the chip says: "Gold", not "Gold Pass"
    private func chip(_ raw: String) -> String {
        let label = tierLabel(raw)
        return label.hasSuffix(" Pass") ? String(label.dropLast(5)) : label
    }

    var body: some View {
        SheetPage(title: "\(isUpgrade ? "Upgrade" : "Renew") \(shortResort) Pass", subtitle: subtitle) {
            PageSection(isUpgrade ? "Which pass now?" : "Which pass?")
            WrappingRow(spacing: 8) {
                ForEach(tierOptions, id: \.self) { raw in
                    ChoiceChip(title: chip(raw), isSelected: raw == tierRaw) { tierRaw = raw }
                }
            }
            VStack(spacing: 8) {
                if epicChoice != nil {
                    Toggle("Includes Epic Universe", isOn: $epic).type(17).tint(Theme.gain).frame(minHeight: 44)
                    RowDivider()
                }
                HStack(spacing: 2) {
                    Text(isUpgrade ? "What you paid to upgrade" : "What you paid").type(17).layoutPriority(1)
                    Spacer(minLength: 8)
                    Text("$").type(20, .bold, .rounded).foregroundStyle(costText.isEmpty ? .tertiary : .primary).accessibilityHidden(true)
                    TextField("0.00", text: $costText)
                        .type(20, .bold, .rounded)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                        .focused($isTyping)
                        .accessibilityLabel(isUpgrade ? "What you paid to upgrade" : "What you paid")
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture { isTyping = true }
                RowDivider()
                HStack {
                    Text("New end date").type(17)
                    Spacer(minLength: 8)
                    DatePick(label: "New end date", date: $expiry)
                }
            }
            .cardStyle()
            ForEach(notes, id: \.self) { SmallPrint($0) }
        } footer: {
            Button(isUpgrade ? "Save Upgrade" : "Save Renewal") { save() }
                .buttonStyle(.wideGold)
                .disabled(cost == nil || tierRaw.isEmpty)
        }
        .presentationDetents([.fraction(0.72), .large])
        .saveFailureAlert($saveFailure)
        .onAppear {
            tierRaw = currentTierRaw
            epic = epicChoice ?? false
            expiry = isUpgrade
                ? (upgradeRestartsYear ? PassUpgrade.newExpiry(upgradeDate: .now) : oldExpiry ?? PassUpgrade.newExpiry(upgradeDate: .now))
                : Calendar.current.date(byAdding: .year, value: 1, to: oldExpiry ?? .now) ?? .now
        }
    }

    private var notes: [String] {
        let price = oldCost > 0 ? ", which cost \(oldCost.formatted(.currency(code: "USD")))" : ""
        let closing = "Today closes this pass year\(price). Its savings are kept and still count in your lifetime total."
        guard isUpgrade else { return [closing] }
        if upgradeRestartsYear {
            return ["Enter only the upgrade price. \(shortResort) takes off what's left on your current pass.",
                    "The end date is 12 months from today. Change it if yours is different.", closing]
        }
        return ["Enter only the upgrade price. Check the end date on your new pass and change it if it moved.", closing]
    }

    private func save() {
        do {
            try onRenew(cost ?? 0, expiry, tierRaw, epicChoice == nil ? nil : epic)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your pass", error) { save() }
        }
    }
}
