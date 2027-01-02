import SwiftUI
import SwiftData

/// One pass: what it's been worth this year, its price and dates, and whether the next one up
/// would pay.
struct PassDetailView: View {
    let resort: ParkGroup
    let holder: String

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \Guest.name) private var guests: [Guest]
    private let store = SavingsStore.shared

    private enum Change: String, Identifiable { case renew, upgrade; var id: String { rawValue } }
    @State private var change: Change?
    @State private var years: [PassYearResult] = []
    @State private var lifetime = SavingsSummary()
    @State private var reminderSet = false
    @State private var confirmsRemoval = false

    private var editor: PassEditor { PassEditor(resort: resort, holder: holder, appState: appState, guests: guests) }
    private var name: String { store.name(for: holder) }

    var body: some View {
        let details = editor.details
        let current = years.last(where: \.pass.isCurrent)
        Form {
            if let current {
                Section {
                    NavigationLink(value: AppRoute.valueLines(query(.passYear), .total)) {
                        SavingsHero(eyebrow: "\(name) · This Pass Year", summary: current.summary)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            passSection(details)
            if details.hasPass {
                renewSection(details)
                if let current { breakdownSection(current.summary) }
                upgradeSection(details)
                if years.count >= 2 { historySections }
                moreSection(details)
            }
        }
        .canvasBackground()
        .navigationTitle("\(resort.shortName) Pass")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.book, initial: true) { _, book in
            years = book.passYears(query(.passYear))
            lifetime = book.summary(query(.lifetime))
            // The badge means "has ever broken even", so it's only ever turned on
            if years.contains(where: \.summary.hasPaidOff) { PennyPincher.markBrokeEven() }
        }
        .onDisappear {
            guard !editor.isMine, context.hasChanges else { return }
            context.saveOrReport("Your pass")
        }
        .sheet(item: $change) { change in
            RenewPassSheet(resortLabel: resort.shortName, tierOptions: PassEditor.tiers(resort, current: details.tierRaw).filter { $0 != "None" },
                           tierLabel: { PassDetails.tierName($0, resort: resort) }, currentTierRaw: details.tierRaw, oldCost: details.cost,
                           oldExpiry: details.expiry, epicChoice: resort == .universal ? details.epic : nil, isUpgrade: change == .upgrade,
                           upgradeRestartsYear: resort == .universal, holderName: name) { cost, expiry, tier, epic in
                try editor.renew(cost: cost, expiry: expiry, tierRaw: tier, epic: epic, book: store.book, name: name, in: context)
            }
        }
        .alert("Reminder Set", isPresented: $reminderSet) { Button("OK") {} } message: {
            Text("You'll be notified 30 days before this pass expires.")
        }
        .confirmationDialog("Remove this pass?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove Pass", role: .destructive) { editor.changeTier("None", book: store.book, in: context) }
        } message: {
            Text("Visits and purchases you've logged stay. You can pick a tier again at any time.")
        }
    }

    private func query(_ scope: SavingsScope) -> SavingsQuery { SavingsQuery(resorts: [resort.rawValue], holders: [holder], scope: scope) }

    // MARK: The pass

    private func passSection(_ details: PassDetails) -> some View {
        Section {
            Picker("Pass", selection: Binding(get: { details.hasPass ? details.tierRaw : "None" }, set: { editor.changeTier($0, book: store.book, in: context) })) {
                ForEach(PassEditor.tiers(resort, current: details.tierRaw), id: \.self) { Text(PassDetails.tierName($0, resort: resort)).tag($0) }
            }
            .accessibilityIdentifier("passTier")
            if details.hasPass {
                AmountField(title: "What You Paid", amount: Binding(get: { Money.from(details.cost) }, set: { editor.setCost(Money.double($0)) }))
                    .accessibilityIdentifier("passCost")
                if details.cost <= 0, let price = PassEditor.referencePrice(resort, tierRaw: details.tierRaw, epic: details.epic, volcanoBay: details.volcanoBay) {
                    Button("Use Typical Price, \(Money.text(Money.from(price)))") { editor.setCost(price) }
                }
                if resort == .universal {
                    Toggle("Includes Epic Universe", isOn: Binding(get: { details.epic }, set: { editor.setEpic($0) }))
                    Toggle("Includes Volcano Bay", isOn: Binding(get: { details.volcanoBay }, set: { editor.setVolcanoBay($0) }))
                }
                Toggle("Expiry Date", isOn: Binding(get: { details.expiry != nil }, set: { on in
                    editor.setExpiry(on ? Calendar.current.date(byAdding: .year, value: 1, to: .now) : nil)
                }))
                if let expiry = details.expiry {
                    DatePicker("Expires", selection: Binding(get: { expiry }, set: { editor.setExpiry($0) }), displayedComponents: .date)
                }
            }
        } header: {
            Text(editor.isMine ? "Your Pass" : "\(name)'s Pass")
        } footer: {
            if !details.hasPass {
                Text("Pick the pass to start tracking what it's worth.")
            } else if let start = years.last(where: \.pass.isCurrent)?.pass.start {
                Text("This pass year started \(start.formatted(date: .abbreviated, time: .omitted)).")
            } else if resort == .seaworld {
                Text("SeaWorld runs sales often, so enter what you actually paid.")
            }
        }
    }

    private func renewSection(_ details: PassDetails) -> some View {
        Section {
            if let expiry = details.expiry, let date = PassEditor.reminderDate(expiry), date > .now {
                Button("Remind Me 30 Days Before", systemImage: "bell") {
                    editor.scheduleReminder(expiry: expiry, tierRaw: details.tierRaw, name: name)
                    reminderSet = true
                }
            }
            Button("I Renewed", systemImage: "arrow.clockwise") { change = .renew }.accessibilityIdentifier("renewPass")
            if resort != .disney { Button("I Upgraded", systemImage: "arrow.up.circle") { change = .upgrade } }
        } header: {
            Text(PassRenewal.text(expiry: details.expiry))
        } footer: {
            Text("Renewing closes this pass year and keeps its numbers. The new one starts from today.")
        }
    }

    private func breakdownSection(_ summary: SavingsSummary) -> some View {
        Section("This Pass Year") {
            row(.confirmed, summary.confirmedDiscounts)
            row(.admission, summary.estimatedAdmission)
            row(.parking, summary.estimatedParking)
            if summary.estimatedDiscounts != 0 { row(.estimatedDiscounts, summary.estimatedDiscounts) }
            if let value = summary.costPerVisit { FigureRow(title: "Cost per Visit", value: Money.text(value)) }
            if let projected = summary.projectedAnnual { FigureRow(title: "On Pace For", value: Money.headline(projected), detail: "Over a full year") }
        }
    }

    private func row(_ part: ValuePart, _ amount: Decimal) -> some View {
        NavigationLink(value: AppRoute.valueLines(query(.passYear), part)) { FigureRow(title: part.title, value: Money.text(amount)) }
    }

    // MARK: Worth changing?

    @ViewBuilder
    private func upgradeSection(_ details: PassDetails) -> some View {
        if let next = PassEditor.nextTier(resort, after: details.tierRaw),
           let price = PassEditor.referencePrice(resort, tierRaw: next, epic: details.epic, volcanoBay: details.volcanoBay) {
            let nextName = PassDetails.tierName(next, resort: resort)
            let extra = store.book.extraDiscount(
                resort: resort.rawValue, holder: holder,
                foodRate: DiscountRules.rate(resort: resort, tierRaw: next, category: SpendCategory.food),
                merchRate: DiscountRules.rate(resort: resort, tierRaw: next, category: SpendCategory.merchandise))
            Section {
                FigureRow(title: nextName, value: Money.text(Money.from(price)), detail: "Typical price")
                if details.cost > 0 {
                    let more = Money.from(price) - Money.from(details.cost)
                    FigureRow(title: "More Than You Paid", value: Money.signed(more))
                    FigureRow(title: "Extra Discounts This Year", value: Money.text(extra), detail: "On what you've bought so far")
                    Text(extra >= more ? "Already worth it on discounts alone this pass year."
                         : "\(Money.text(more - extra)) short of paying for itself on discounts so far.")
                        .font(.subheadline)
                }
            } header: {
                Text("Should I Upgrade?")
            } footer: {
                Text("Only counts discounts. Fewer blockout dates and free parking may matter more to you.")
            }
        }
    }

    // MARK: Years

    @ViewBuilder
    private var historySections: some View {
        Section {
            ForEach(years.reversed()) { year in
                NavigationLink(value: year.pass.isCurrent ? AppRoute.valueLines(query(.passYear), .total) : .closedPass(id: year.pass.id)) {
                    FigureRow(title: year.pass.isCurrent ? "This Year" : "Ended \((year.pass.end ?? .now).formatted(.dateTime.month(.abbreviated).year()))",
                              value: Money.headline(year.summary.totalValue),
                              detail: [year.pass.tierName, year.pass.hasPrice ? "cost \(Money.text(year.pass.cost))" : nil,
                                       year.summary.costPerVisit.map { "\(Money.text($0)) a visit" }].compactMap { $0 }.joined(separator: " · "))
                }
            }
            if let best { FigureRow(title: "Best Year", value: Money.signedHeadline(best.net), detail: best.label) }
            if let trend { FigureRow(title: "What You've Paid", value: trend.value, detail: trend.detail) }
        } header: {
            Text("Year by Year")
        }
        Section {
            FigureRow(title: "Total Value", value: Money.headline(lifetime.totalValue))
            if let cost = lifetime.passCost { FigureRow(title: "All Passes", value: Money.headline(cost), detail: "\(lifetime.passes.count) pass years") }
            if let net = lifetime.netValue { FigureRow(title: "Net", value: Money.signedHeadline(net), valueColor: net >= 0 ? Theme.gain : .primary, isStrong: true) }
        } header: {
            Text("Lifetime")
        }
    }

    private var best: (net: Decimal, label: String)? {
        let priced = years.compactMap { year in year.summary.netValue.map { (net: $0, year: year) } }
        guard priced.count >= 2, let top = priced.max(by: { $0.net < $1.net }) else { return nil }
        return (top.net, top.year.pass.isCurrent ? "This one" : "Ended \((top.year.pass.end ?? .now).formatted(.dateTime.month(.abbreviated).year()))")
    }

    private var trend: (value: String, detail: String)? {
        let priced = years.filter(\.pass.hasPrice)
        guard let first = priced.first?.pass.cost, let last = priced.last?.pass.cost, priced.count >= 2 else { return nil }
        let change = Money.double(last - first) / Money.double(first)
        // An upgrade's price counts too, and can be much less than a whole pass
        return ("\(Money.headline(first)) → \(Money.headline(last))",
                "\(change >= 0 ? "Up" : "Down") \(Money.percent(abs(change))) over \(priced.count) payments, upgrades included")
    }

    // MARK: More

    private func moreSection(_ details: PassDetails) -> some View {
        Section {
            NavigationLink(value: AppRoute.activity(ActivityFilter(resorts: [resort.rawValue], holders: [holder]))) {
                Label("Activity With This Pass", systemImage: "clock.arrow.circlepath")
            }
            NavigationLink(value: AppRoute.passYearRecap(passId: PassBook.currentId(resort, holder: holder))) {
                Label("Pass Year Recap", systemImage: "sparkles")
            }
            NavigationLink(value: AppRoute.admissionValue(resort)) { Label("How Tickets Are Valued", systemImage: "ticket") }
            if resort == .universal, details.epic {
                NavigationLink(value: AppRoute.epicReservations) { Label("Epic Universe Reservations", systemImage: "calendar.badge.clock") }
            }
            if resort == .seaworld {
                Link(destination: BlockOutService.seaworldCalendarURL) { Label("SeaWorld Blockout Dates", systemImage: "calendar.badge.exclamationmark") }
            }
            Button("Remove Pass", role: .destructive) { confirmsRemoval = true }
        }
    }
}

/// A pass year that's over: its numbers as they stood, and how its price was entered.
struct ClosedPassView: View {
    let passId: String
    private let store = SavingsStore.shared

    var body: some View {
        if let pass = store.book.passes.first(where: { $0.id == passId }), let resort = ParkGroup(rawValue: pass.resort) {
            let query = SavingsQuery(resorts: [pass.resort], holders: [pass.holder], scope: .pastYears(passId: passId))
            let summary = store.book.summary(query)
            List {
                Section {
                    NavigationLink(value: AppRoute.valueLines(query, .total)) {
                        SavingsHero(eyebrow: "\(store.name(for: pass.holder)) · \(resort.shortName) \(pass.tierName)", summary: summary)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach([ValuePart.confirmed, .admission, .parking, .estimatedDiscounts], id: \.self) { part in
                        NavigationLink(value: AppRoute.valueLines(query, part)) { FigureRow(title: part.title, value: Money.text(amount(part, summary))) }
                    }
                    FigureRow(title: "Pass Cost", value: pass.hasPrice ? Money.text(pass.cost) : "Not entered")
                    FigureRow(title: "Visits", value: "\(summary.visits)")
                }
                Section {
                    NavigationLink(value: AppRoute.passYearRecap(passId: passId)) { Label("Pass Year Recap", systemImage: "sparkles") }
                }
            }
            .canvasBackground()
            .navigationTitle(pass.end.map { "Ended \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "Pass Year")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Pass Year Not Found", systemImage: "wallet.pass")
        }
    }

    private func amount(_ part: ValuePart, _ summary: SavingsSummary) -> Decimal {
        switch part {
        case .confirmed: return summary.confirmedDiscounts
        case .admission: return summary.estimatedAdmission
        case .parking:   return summary.estimatedParking
        default:         return summary.estimatedDiscounts
        }
    }
}
