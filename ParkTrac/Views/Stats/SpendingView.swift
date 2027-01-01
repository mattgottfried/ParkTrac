import SwiftUI
import SwiftData

struct SpendingView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Query(sort: \PurchaseLog.date, order: .reverse) private var allPurchases: [PurchaseLog]

    @State private var showBudgetSheet = false
    @State private var tripService = TripService.shared

    private var resort: String { appState.selectedResort.rawValue }
    private var resortPurchases: [PurchaseLog] { allPurchases.filter { $0.resort == resort && !$0.isSavingOnly && !UndoDeleteCenter.shared.isHidden($0) } }
    private var budget: Double { appState.tripBudget(for: appState.selectedResort) }

    private var todayTotal: Double {
        resortPurchases.filter { Calendar.current.isDateInToday($0.date) }.map(\.amount).reduce(0, +)
    }
    /// The trip under way: the planned one, or the run of days logged lately
    private var tripTotal: Double {
        guard let trip = SavingsStore.shared.currentTrip(resort: appState.selectedResort) else { return 0 }
        return resortPurchases.filter { $0.date >= trip.start && $0.date < trip.end }.map(\.amount).reduce(0, +)
    }
    /// Same currency as `resortPurchases`, so no cross-currency summing — a separate year-over-year
    /// view for an annual pass holder who's logged more than one year at this resort.
    private var yearTotal: Double {
        YearToDateSpend.total(purchases: resortPurchases.map { (amount: $0.amount, date: $0.date) },
                              year: Calendar.current.component(.year, from: .now))
    }

    /// Every category there's spending in, biggest first
    private var byCategory: [(name: String, total: Double)] {
        Dictionary(resortPurchases.map { ($0.category, $0.amount) }, uniquingKeysWith: +)
            .map { (name: $0.key, total: $0.value) }
            .filter { $0.total != 0 }
            .sorted { ($1.total, $0.name) < ($0.total, $1.name) }
    }
    static let snackPresets = ["Popcorn", "Churro", "Soda", "Ice Cream", "Pretzel", "Turkey Leg"]

    var body: some View {
        // Pushed from the Stats tab's NavigationStack — don't nest another.
        Group {
            List {
                Section {
                    HStack(spacing: 0) {
                        spendStat(label: "Today", value: todayTotal, color: .blue)
                        Divider()
                        spendStat(label: "This Trip", value: tripTotal, color: .green)
                        Divider()
                        spendStat(label: "This Year", value: yearTotal, color: .purple)
                    }
                    .frame(height: 70)
                }

                Section {
                    if budget > 0 {
                        budgetProgress
                    } else {
                        Button {
                            showBudgetSheet = true
                        } label: {
                            Label("Set a Trip Budget", systemImage: "target")
                        }
                    }
                }

                if !resortPurchases.isEmpty {
                    Section("By Category") {
                        ForEach(byCategory, id: \.name) { row in
                            let action = LogAction(category: row.name)
                            HStack {
                                Image(systemName: action.symbol).foregroundStyle(action.tint).frame(width: 24).accessibilityHidden(true)
                                Text(row.name)
                                Spacer()
                                Text(row.total, format: .currency(code: appState.selectedResort.currencyCode)).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.snackPresets, id: \.self) { snack in
                                Button {
                                    LogCenter.shared.open(.dining, prefill: LogPrefill(resort: resort, location: snack))
                                } label: {
                                    Text(snack)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(Color.orange.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                } header: {
                    Text("Quick Snack")
                } footer: {
                    Text("Fills in the item — you still type the price.")
                }

                Section("All Purchases") {
                    if resortPurchases.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No purchases logged yet.").foregroundStyle(.secondary).font(.subheadline)
                            Button {
                                LogCenter.shared.open(.dining, prefill: LogPrefill(resort: resort))
                            } label: {
                                Label("Add Purchase", systemImage: "plus.circle.fill")
                            }
                        }
                    } else {
                        ForEach(resortPurchases) { p in
                            NavigationLink(value: AppRoute.entry(RecordKeys.shared.key(p))) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.note.isEmpty ? p.category : p.note)
                                            .font(.subheadline)
                                        Text("\(p.category) · \(p.date, style: .date)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(p.amount, format: .currency(code: appState.selectedResort.currencyCode))
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                        }
                        .onDelete { indexSet in
                            let doomed = indexSet.map { resortPurchases[$0] }
                            UndoDeleteCenter.shared.delete(doomed, message: doomed.count == 1 ? "Purchase deleted" : "\(doomed.count) purchases deleted", in: context)
                        }
                    }
                }
            }
            .navigationTitle("Spending")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        LogCenter.shared.open(.dining, prefill: LogPrefill(resort: resort))
                    } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add purchase")
                }
            }
            .sheet(isPresented: $showBudgetSheet) { TripBudgetSheet(resort: appState.selectedResort) }
        }
    }

    private func spendStat(label: String, value: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value, format: .currency(code: appState.selectedResort.currencyCode))
                .font(.title3.weight(.bold)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Budget

    private var budgetFraction: Double { budget > 0 ? min(tripTotal / budget, 1.5) : 0 }
    private var budgetColor: Color {
        let f = tripTotal / max(budget, 0.01)
        return f >= 1 ? .red : f >= 0.8 ? .orange : .green
    }

    /// Only when the Trip Planner has dates that cover the selected resort and haven't ended.
    private var pacing: BudgetPacing? {
        guard let trip = tripService.trip, trip.resorts.contains(appState.selectedResort) else { return nil }
        return BudgetPacer.pace(budget: budget, spent: tripTotal, today: .now, tripEnd: trip.endDate)
    }

    private var budgetProgress: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Trip Budget")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Edit") { showBudgetSheet = true }
                    .font(.caption)
            }
            ProgressView(value: min(budgetFraction, 1))
                .tint(budgetColor)
            HStack {
                Text(tripTotal, format: .currency(code: appState.selectedResort.currencyCode))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(budgetColor)
                Text("of")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(budget, format: .currency(code: appState.selectedResort.currencyCode))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if tripTotal > budget {
                    Text("\(tripTotal - budget, format: .currency(code: appState.selectedResort.currencyCode)) over")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                } else {
                    Text("\(budget - tripTotal, format: .currency(code: appState.selectedResort.currencyCode)) left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let pacing {
                Text("\(pacing.perDay, format: .currency(code: appState.selectedResort.currencyCode))/day for \(pacing.remainingDays) more day\(pacing.remainingDays == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(pacing.perDay < 0 ? .red : .secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct TripBudgetSheet: View {
    let resort: ParkGroup
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var amount = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(resort.currencyCode)
                            .foregroundStyle(.secondary)
                        TextField("e.g. 500", text: $amount)
                            .keyboardType(.decimalPad)
                    }
                } footer: {
                    Text("A rough target for this trip's spending. Set it to 0 to hide the tracker.")
                }
            }
            .navigationTitle("Trip Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        appState.setTripBudget(Double(amount) ?? 0, for: resort)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                let existing = appState.tripBudget(for: resort)
                amount = existing > 0 ? String(format: "%.0f", existing) : ""
            }
        }
    }
}

/// The purchase form on its own, for screens that present it directly. New code: `LogCenter.open(_:prefill:)`.
struct AddPurchaseView: View {
    let resort: String
    /// Prefills category + note (e.g. a snack quick-add) — the amount is always left blank
    /// so the real price is typed in, never guessed.
    var prefillNote: String? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PurchaseLogView(action: .dining, prefill: LogPrefill(resort: resort, location: prefillNote), onDone: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
