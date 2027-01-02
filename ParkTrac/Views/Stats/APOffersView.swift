import SwiftUI

/// What your pass gets you at the picked resort, each with a tick for today.
struct APOffersView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @State private var used: Set<String> = []
    @State private var today = Self.dayKey.string(from: .now)
    @State private var draft: PocketDraft?

    /// Part of the saved key, so its format can't change
    private static let dayKey: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func key(_ offer: APOffer) -> String { "usedOffer-\(offer.id)-\(today)" }

    /// The pass set as yours, as it's called today; nil = none
    private var passName: String? {
        let name: String
        switch appState.selectedResort {
        case .disney:    name = appState.disneyPassTier.rawValue
        case .universal: name = appState.universalPassTier.displayName
        case .seaworld:  name = appState.seaworldPassTier.rawValue
        }
        return name == "None" ? nil : name
    }

    /// What the pass unlocks that runs this month: dining and shopping first, paid add-ons last
    private var offers: [APOffer] {
        let resort = appState.selectedResort
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = resort.timeZone
        let month = calendar.component(.month, from: .now)
        let open = allAPOffers.filter { offer in
            offer.resort == resort.rawValue && offer.runs(inMonth: month)
                && offer.isUnlocked(disneyTier: appState.disneyPassTier, universalTier: appState.universalPassTier,
                                    seaworldTier: appState.seaworldPassTier)
        }
        return (0...3).flatMap { rank in open.filter { Self.rank($0) == rank } }
    }

    private static func rank(_ offer: APOffer) -> Int {
        switch PocketPurchaseDraft.redeemed(offer)?.category {
        case "Food": return 0
        case .some:  return 1
        case nil:    return offer.id == "disney_photopass" ? 3 : 2
        }
    }

    var body: some View {
        let offers = self.offers
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if offers.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        CardTitle("No offers yet")
                        Text("Set your pass in Settings to see what it gets you.")
                            .type(16).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .cardStyle(padding: 18)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("What your \(passName ?? "pass") gets you").type(17, .semibold).accessibilityAddTraits(.isHeader)
                        SmallPrint("Tick an offer when you use it. Ticks start fresh each day.")
                    }
                    VStack(alignment: .leading, spacing: 13) {
                        ForEach(offers) { offer in
                            OfferRow(offer: offer, isUsed: used.contains(offer.id), toggle: { toggle(offer) }, log: { draft = .purchase($0) })
                            if offer.id != offers.last?.id { RowDivider(inset: 38) }
                        }
                    }
                    .cardStyle(padding: 18)
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.bottom, 24)
        }
        .canvasBackground()
        .pageTitle("Pass Offers")
        .pocketDraftSheet(item: $draft)
        .onAppear(perform: load)
        .onChange(of: scenePhase) { _, phase in if phase == .active { load() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in load() }
    }

    private func load() {
        today = Self.dayKey.string(from: .now)
        used = Set(allAPOffers.filter { UserDefaults.standard.bool(forKey: key($0)) }.map(\.id))
    }

    private func toggle(_ offer: APOffer) {
        let isUsed = !used.contains(offer.id)
        UserDefaults.standard.set(isUsed, forKey: key(offer))
        if isUsed { used.insert(offer.id) } else { used.remove(offer.id) }
    }
}

private struct OfferRow: View {
    let offer: APOffer
    let isUsed: Bool
    let toggle: () -> Void
    let log: (PocketPurchaseDraft) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack(alignment: .top, spacing: 12) {
                    TickMark(isOn: isUsed).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(offer.title).type(17, .semibold).foregroundStyle(.primary)
                        Text(offer.detail).type(14.5).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(isUsed ? "Takes off the tick" : "Marks it used today")
            .accessibilityAddTraits(isUsed ? .isSelected : [])
            if isUsed {
                HStack {
                    Text("Used today").type(14.5, .semibold).foregroundStyle(Theme.gain)
                    Spacer(minLength: 8)
                    if let draft = PocketPurchaseDraft.redeemed(offer) {
                        Button("Log the Purchase") { log(draft) }
                            .type(16, .semibold)
                            .buttonStyle(TextButtonStyle(grow: 12))
                            .padding(-12)
                    }
                }
                .padding(.leading, 38)
            }
        }
    }
}
