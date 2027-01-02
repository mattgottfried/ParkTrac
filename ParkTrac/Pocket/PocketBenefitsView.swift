import SwiftUI

/// What each pass gets, who it's for, what's left out and how sure the app is, with the next
/// blocked-out days.
struct PocketBenefitsView: View {
    /// Opened from a pass or a search result: starts there. Otherwise it's as you left it.
    var start: ParkGroup? = nil
    var startKind: PocketBenefit.Kind? = nil
    @AppStorage("pocketBenefitsResort") private var resortRaw = ""
    @AppStorage("pocketBenefitsKind") private var kindRaw = ""
    @AppStorage("pocketBenefitsMine") private var mineOnly = false
    @State private var search = ""
    @State private var draft: PocketDraft?
    @Environment(AppState.self) private var appState

    private var resort: ParkGroup { ParkGroup(rawValue: resortRaw) ?? appState.selectedResort }
    private var kind: PocketBenefit.Kind? { PocketBenefit.Kind(rawValue: kindRaw) }

    private func matches(_ benefit: PocketBenefit) -> Bool {
        let query = PocketSearch.key(search)
        guard !query.isEmpty else { return true }
        let text = " " + PocketSearch.key([benefit.title, benefit.detail, benefit.exclusions ?? "", benefit.kind.title].joined(separator: " "))
        return query.split(separator: " ").allSatisfy { text.contains(" \($0)") }
    }

    var body: some View {
        PocketReader { book in
            let cards = book.passes.filter { $0.resort == resort }
            let shown = PocketBenefits.current().filter { benefit in
                benefit.resort == resort && (kind == nil || benefit.kind == kind) && matches(benefit)
                    && (!mineOnly || cards.contains { benefit.isIncluded(in: $0) })
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    filters(hasPass: !cards.isEmpty)
                    if cards.isEmpty {
                        NavigationLink { AnnualPassView() } label: {
                            Label("Add your \(resort.shortName) pass to see what it includes", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .pocketCard(padding: 12)
                    }
                    if shown.isEmpty {
                        EmptyStateCard(title: "Nothing matches", detail: mineOnly ? "Your pass has nothing on file here. Turn off On My Pass to see the rest." : "Try another word or kind.",
                                       symbol: "tag")
                    }
                    ForEach(PocketBenefit.Kind.allCases.filter { kind in shown.contains { $0.kind == kind } }) { kind in
                        PocketFoldingSection(title: kind.title, key: "benefits-\(kind.rawValue)") {
                            VStack(spacing: 12) {
                                ForEach(shown.filter { $0.kind == kind }) { PocketBenefitRow(benefit: $0, cards: cards, draft: $draft) }
                            }
                        }
                    }
                    if search.isEmpty && kind == nil {
                        ForEach(cards) { PocketBlockoutCard(card: $0, showsName: cards.count > 1) }
                        links
                    }
                }
                .padding(Theme.Space.gutter)
            }
        }
        .searchable(text: $search, prompt: "Search benefits")
        .navigationTitle("Benefits")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
        .pocketDraftSheet(item: $draft)
        .onAppear {
            guard let start else { return }
            resortRaw = start.rawValue
            kindRaw = startKind?.rawValue ?? ""
        }
    }

    private func filters(hasPass: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Resort", selection: Binding(get: { resort }, set: { resortRaw = $0.rawValue })) {
                ForEach(ParkGroup.allCases) { Text($0.shortName).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Picker("Kind", selection: $kindRaw) {
                    Text("Everything").tag("")
                    ForEach(PocketBenefit.Kind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
                }
                Spacer()
                if hasPass { Toggle("On My Pass", isOn: $mineOnly).fixedSize() }
            }
            .frame(minHeight: 44)
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink { APOffersView() } label: { PocketLinkLabel("AP Offers You've Used", symbol: "checkmark.circle") }
            if EventNightService.parkyResort(resort) != nil {
                Divider()
                NavigationLink { EventNightsView(resort: resort) } label: { PocketLinkLabel("Party & Event Nights", symbol: "moon.stars.fill") }
            }
            Divider()
            Link(destination: PocketBenefits.officialPage(resort)) { PocketLinkLabel("\(resort.shortName)'s Pass Page", symbol: "safari", leavesApp: true) }
        }
        .pocketCard(padding: 12)
    }
}

/// Icon, words and a chevron, 44 points tall
struct PocketLinkLabel: View {
    let title: String
    let symbol: String
    let leavesApp: Bool

    init(_ title: String, symbol: String, leavesApp: Bool = false) {
        (self.title, self.symbol, self.leavesApp) = (title, symbol, leavesApp)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 26)
            Text(title).foregroundStyle(.primary).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Image(systemName: leavesApp ? "arrow.up.right" : "chevron.right").font(.footnote.weight(.semibold)).pocketQuiet()
        }
        .font(.subheadline.weight(.medium))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct PocketBenefitRow: View {
    let benefit: PocketBenefit
    /// Household passes at this resort
    let cards: [PocketPassCard]
    @Binding var draft: PocketDraft?

    /// "On Matt's Gold Pass"; nil when nobody here has it
    private var who: String? {
        let have = cards.filter { benefit.isIncluded(in: $0) }
        guard !have.isEmpty else { return nil }
        if have.count == cards.count { return cards.count == 1 ? "On your \(have[0].tier.name)" : cards.count == 2 ? "On both passes" : "On all \(cards.count) passes" }
        return "On \(NameList.format(have.map(\.holderName)))'s pass"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(benefit.title).font(.headline)
                Text(benefit.detail).font(.subheadline)
                if let exclusions = benefit.exclusions {
                    Text("Limits: \(exclusions)").font(.footnote).pocketQuiet()
                }
                if let last = benefit.lastDay, let date = EpicDay.date(last) {
                    Text("Through \(PocketRecords.dayText(date))").font(.footnote.weight(.semibold))
                }
            }
            .accessibilityElement(children: .combine)
            if benefit.check != .nothingOnFile, !cards.isEmpty {
                if let who {
                    Label(who, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.gain)
                } else {
                    Label("Not on your pass", systemImage: "lock.fill").font(.footnote.weight(.semibold)).pocketQuiet()
                }
            }
            Label(benefit.check.label, systemImage: benefit.check.symbol)
                .font(.footnote)
                .pocketQuiet()
            HStack(spacing: 16) {
                if let category = benefit.purchaseCategory {
                    if who != nil {
                        Button("Log Purchase", systemImage: "cart.badge.plus") {
                            draft = .purchase(PocketPurchaseDraft(resort: benefit.resort, category: category, eligible: true,
                                                                  holder: cards.first { benefit.isIncluded(in: $0) }?.holder ?? PassHolders.me,
                                                                  hint: "\(benefit.title). Enter what you paid after the discount, before tax."))
                        }
                    }
                    NavigationLink { PocketCalculatorView(resort: benefit.resort) } label: { Label("Calculator", systemImage: "percent") }
                }
                if let link = benefit.link {
                    Link(destination: link) { Label("Source", systemImage: "arrow.up.right") }
                }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// The next blocked days for one pass, with where they came from
struct PocketBlockoutCard: View {
    let card: PocketPassCard
    var showsName = false

    var body: some View {
        let ranges = PocketBlockouts.upcoming { card.isBlockedOut($0) }
        let blockedNow = ranges.first.map { $0.start == PocketMath.day(.now) } ?? false
        VStack(alignment: .leading, spacing: 10) {
            Text(showsName ? "Blocked Out: \(card.holderName)" : "Blocked-Out Days").font(.headline).accessibilityAddTraits(.isHeader)
            if blockedNow {
                Label("Blocked out today", systemImage: "xmark.octagon.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.loss)
            }
            if ranges.isEmpty {
                Text("None on file for \(card.tier.name) in the next four months.").font(.subheadline)
            } else {
                ForEach(ranges) { Text($0.text).font(.subheadline).monospacedDigit() }
            }
            extras
            Text(PocketBlockouts.source(card.resort)).font(.footnote).pocketQuiet()
            Link(destination: PocketBlockouts.calendarURL(card.resort)) { Label("Check the Park's Calendar", systemImage: "arrow.up.right") }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    /// Parks with their own dates
    @ViewBuilder private var extras: some View {
        switch card.tier {
        case .disney:
            EmptyView()
        case .universal(let tier):
            if card.hasEpic {
                let today = EpicDay.key(.now)
                let epic = EpicBlockouts.upcoming(for: tier, from: today)
                Text("Epic Universe: " + (epic.isEmpty ? "no blocked days on file. Visits start Jan 4, 2027, by reservation."
                                                       : epic.prefix(4).map { EpicBlockouts.text($0, today: today) }.joined(separator: ", ") + ". By reservation."))
                    .font(.subheadline)
                NavigationLink { EpicReservationsView() } label: { Label("Epic Universe Reservations", systemImage: "calendar") }
                    .font(.footnote.weight(.semibold))
            }
        case .seaworld(let tier):
            let aquatica = PocketBlockouts.upcoming(limit: 4) { BlockOutService.isAquaticaBlockedOut($0, seaworld: tier) }
            if !aquatica.isEmpty {
                Text("Aquatica: " + aquatica.map(\.text).joined(separator: ", ")).font(.subheadline)
            }
        }
    }
}
