import SwiftUI
import SwiftData

/// Every pass in the household, and the years before this one.
struct PassWalletView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \Guest.name) private var guests: [Guest]
    private let store = SavingsStore.shared

    @State private var years: [PassYearResult] = []
    @State private var showsAddPerson = false
    @State private var personName = ""
    @State private var saveFailed = false

    var body: some View {
        let current = years.filter(\.pass.isCurrent)
        let closed = Array(years.filter { !$0.pass.isCurrent }.reversed())
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if current.isEmpty {
                    EmptyStateCard(title: "No passes yet", detail: "Add yours and what it cost. Everyone in your party can have their own.",
                                   symbol: "wallet.pass.fill", action: nil)
                }
                ForEach(current) { year in
                    if let resort = ParkGroup(rawValue: year.pass.resort) {
                        NavigationLink(value: AppRoute.pass(resort, holder: year.pass.holder)) {
                            PassCard(pass: year.pass, summary: year.summary, holderName: store.name(for: year.pass.holder))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pass-\(resort.rawValue)-\(year.pass.holder)")
                    }
                }
                addMenu
                if !closed.isEmpty {
                    CardTitle("Past Pass Years").padding(.top, 8)
                    VStack(spacing: 0) {
                        ForEach(closed) { year in
                            NavigationLink(value: AppRoute.closedPass(id: year.pass.id)) { closedRow(year) }.buttonStyle(.plain)
                            if year.id != closed.last?.id { Divider().padding(.leading, 52) }
                        }
                    }
                    .cardStyle(padding: 8)
                }
                VStack(spacing: 0) {
                    NavigationLink(value: AppRoute.offers) { LinkRow(title: "Pass Offers", detail: "Discounts and perks for your tier", symbol: "tag.fill") }
                    Divider().padding(.leading, 52)
                    NavigationLink(value: AppRoute.epicReservations) {
                        LinkRow(title: "Epic Universe Reservations", detail: "Days you've booked and days you're watching", symbol: "ticket")
                    }
                    Divider().padding(.leading, 52)
                    NavigationLink(value: AppRoute.howItWorks) { LinkRow(title: "How It Works", detail: "What counts, and how tickets are valued", symbol: "questionmark.circle") }
                }
                .buttonStyle(.plain)
                .cardStyle(padding: 6)
            }
            .padding(Theme.Space.gutter)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Passes")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.book, initial: true) { _, book in years = book.passYears(SavingsQuery()) }
        .alert("Add Someone", isPresented: $showsAddPerson) {
            TextField("Name", text: $personName)
            Button("Add") { addPerson() }
            Button("Cancel", role: .cancel) { personName = "" }
        } message: {
            Text("They join your party, with their own pass, price and savings.")
        }
        .alert("Couldn't Add \(personName)", isPresented: $saveFailed) {
            Button("Try Again") { addPerson() }
            Button("Cancel", role: .cancel) { personName = "" }
        } message: {
            Text("Something went wrong while saving.")
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(store.people) { person in
                Section(person.name) {
                    ForEach(ParkGroup.allCases.filter { !person.hasPass(at: $0) }) { resort in
                        Button("\(resort.shortName) Pass", systemImage: resort.systemImage) { open(resort, person.key) }
                    }
                }
            }
            // In the party, with no pass yet
            let without = guests.filter { !$0.hasAnyPass && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            ForEach(without) { guest in
                Button("\(guest.name)'s Pass…", systemImage: "person") { start(guest) }
            }
            Divider()
            Button("Someone Else…", systemImage: "person.badge.plus") { showsAddPerson = true }
        } label: {
            Label("Add a Pass", systemImage: "plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .contentShape(Rectangle())
        }
        .foregroundStyle(Theme.accent)
        .accessibilityIdentifier("addPass")
    }

    private func closedRow(_ year: PassYearResult) -> some View {
        let resort = ParkGroup(rawValue: year.pass.resort) ?? .disney
        let end = year.pass.end ?? .now
        return LedgerRow(symbol: resort.systemImage, tint: Theme.accent, title: "\(resort.shortName) \(year.pass.tierName)",
                         detail: "\(store.name(for: year.pass.holder)) · \((year.pass.start ?? end).formatted(.dateTime.month(.abbreviated).year())) – \(end.formatted(.dateTime.month(.abbreviated).year()))",
                         amount: Money.headline(year.summary.totalValue),
                         amountDetail: year.summary.netValue.map { "\(Money.signedHeadline($0)) net" },
                         amountDetailColor: (year.summary.netValue ?? 0) >= 0 ? Theme.gain : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
    }

    private func open(_ resort: ParkGroup, _ holder: String) {
        DeepLinkRouter.shared.push(.pass(resort, holder: holder))
    }

    /// A pass at the resort you're looking at, ready for its tier
    private func start(_ guest: Guest) {
        let resort = appState.selectedResort
        switch resort {
        case .disney:    guest.hasDisneyPass = true
        case .universal: guest.hasUniversalPass = true
        case .seaworld:  guest.hasSeaWorldPass = true
        }
        do {
            try context.save()
            open(resort, PassHolders.guestKey(guest.name))
        } catch {
            personName = guest.name
            saveFailed = true
        }
    }

    private func addPerson() {
        let name = personName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let existing = guests.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            personName = ""
            return start(existing)
        }
        let guest = Guest(name: name, hasDisneyPass: appState.selectedResort == .disney,
                          hasUniversalPass: appState.selectedResort == .universal, hasSeaWorldPass: appState.selectedResort == .seaworld)
        do {
            try ActivityLogger.insert([guest], in: context)
            personName = ""
            open(appState.selectedResort, PassHolders.guestKey(name))
        } catch {
            saveFailed = true
        }
    }
}
