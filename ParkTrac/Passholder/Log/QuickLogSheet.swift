import SwiftUI
import SwiftData

/// Everything you can log, over whatever screen you were on. Opens on the visit it thinks you
/// want, so a usual visit is Log → Log Visit.
struct QuickLogSheet: View {
    let request: LogRequest

    @State private var path: [LogRequest] = []
    private let center = LogCenter.shared

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let action = request.action {
                    LogForm(action: action, prefill: request.prefill, onDone: close)
                } else {
                    QuickLogMenu(open: { path.append(LogRequest(action: $0, prefill: $1)) }, onDone: close)
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close).accessibilityIdentifier("cancelLog") } }
            .navigationDestination(for: LogRequest.self) { request in
                LogForm(action: request.action ?? .visit, prefill: request.prefill, onDone: close)
                    // Back goes to the menu; this closes Log altogether
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel", action: close).accessibilityIdentifier("cancelLog") } }
            }
        }
        // Cancel and the form's menus are small gold words
        .tint(Theme.accentText)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(!path.isEmpty || request.action != nil)
    }

    private func close() { center.request = nil }
}

/// The form for one kind of entry.
struct LogForm: View {
    let action: LogAction
    var prefill = LogPrefill()
    let onDone: () -> Void

    var body: some View {
        switch action {
        case .visit:   VisitLogView(prefill: prefill, onDone: onDone)
        case .parking: ParkingLogView(prefill: prefill, onDone: onDone)
        case .ride:    RideLogView(prefill: prefill, onDone: onDone)
        case .saving:  SavingLogView(prefill: prefill, onDone: onDone)
        case .dining, .merchandise, .hotel, .experience, .expense:
            PurchaseLogView(action: action, prefill: prefill, onDone: onDone)
        }
    }
}

// MARK: - Menu

private struct QuickLogMenu: View {
    let open: (LogAction, LogPrefill) -> Void
    let onDone: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared
    @ScaledMetric(relativeTo: .subheadline) private var tileWidth: CGFloat = 104

    var body: some View {
        let resort = appState.selectedResort
        let recents = store.book.recentPurchases(resort: resort.rawValue, limit: 5)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ResortMenu()
                VisitQuickCard(openForm: { open(.visit, $0) }, onDone: onDone)
                    .id(resort)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 10)], spacing: 10) {
                    ForEach(prefs.orderedActions) { action in tile(action) }
                }

                if !recents.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        CardTitle("Again")
                        ChipRow {
                            ForEach(recents) { purchase in
                                let action = LogAction(category: purchase.category)
                                ChoiceChip(title: "\(purchase.title) \(Money.text(purchase.paid))", symbol: action.symbol, isSelected: false) {
                                    guard let id = RecordKeys.shared.identifier(for: purchase.id),
                                          let model = EntryActions.find(PurchaseLog.self, id, in: context) else { return }
                                    let again = EntryActions.repeating(model)
                                    open(again.action, again.prefill)
                                }
                            }
                        }
                    }
                }

                TodayLine(resort: resort)
            }
            .padding(Theme.Space.gutter)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile(_ action: LogAction) -> some View {
        let isPinned = prefs.pinned.contains(action)
        return Button { open(action, LogPrefill()) } label: {
            VStack(spacing: 8) {
                IconBadge(symbol: action.symbol, tint: action.tint, size: 40)
                Text(action.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 92)
            .padding(6)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).strokeBorder(Theme.hairline))
            .overlay(alignment: .topTrailing) {
                if isPinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).padding(8).accessibilityHidden(true) }
            }
        }
        .buttonStyle(.jelly(ripple: action.tint, radius: Theme.Radius.medium))
        .accessibilityIdentifier("log-\(action.rawValue)")
        .contextMenu {
            Button { withAnimation { prefs.togglePin(action) } } label: {
                Label(isPinned ? "Unpin" : "Pin to Front", systemImage: isPinned ? "pin.slash" : "pin")
            }
        }
    }
}

/// What today has added up to, so you can see the last thing you logged is there.
private struct TodayLine: View {
    let resort: ParkGroup
    private let store = SavingsStore.shared

    var body: some View {
        let today = store.book.day(.now, resorts: [resort.rawValue])
        if today.totalValue != 0 || today.spent != 0 {
            VStack(spacing: 10) {
                FigureRow(title: "Saved today", value: Money.text(today.totalValue), valueColor: Theme.gain)
                FigureRow(title: "Spent today", value: Money.text(today.spent))
            }
            .cardStyle()
        }
    }
}

// MARK: - One-tap visit

/// The visit you probably want to log, ready to confirm. Used by Quick Log and Home.
struct VisitQuickCard: View {
    let openForm: (LogPrefill) -> Void
    var onDone: () -> Void = {}

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(WaitTimesViewModel.self) private var viewModel
    private let store = SavingsStore.shared
    private let prefs = PassholderPrefs.shared
    @State private var draft: VisitDraft?
    @State private var errorText: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Not a Group: an empty one is no view at all, so `onAppear` would never run to fill it
        VStack(spacing: 0) {
            if let draft {
                let check = draft.check(in: store.book)
                VStack(alignment: .leading, spacing: 14) {
                    header(draft, check)
                    if case .duplicate = check {
                        Button { openForm(LogPrefill(resort: draft.resort.rawValue, park: otherPark(draft))) } label: {
                            Label("Log Another Park", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        actions(draft, check)
                    }
                    if let errorText { InlineNotice(text: errorText, kind: .error) }
                }
                .cardStyle()
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: store.book.visits) { _, _ in refresh() }
        .onChange(of: store.people) { _, _ in refresh() }
        .task(id: draft?.park) { await loadLivePrice() }
    }

    private func header(_ draft: VisitDraft, _ check: VisitRules.Check) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: LogAction.visit.symbol, tint: LogAction.visit.tint, size: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.park).displayFont(20)
                Text(subtitle(draft, check)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if case .duplicate = check {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Theme.gain).accessibilityHidden(true)
            } else {
                // A wrong guess is one tap to fix without leaving the card
                Menu {
                    Picker("Park", selection: Binding(get: { draft.park }, set: changePark)) {
                        ForEach(PassPark.parks(at: draft.resort)) { Text($0.name).tag($0.name) }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Change Park")
            }
        }
    }

    private func actions(_ draft: VisitDraft, _ check: VisitRules.Check) -> some View {
        let total = draft.total(check: check)
        // Side by side, the largest text leaves the button no room around its words
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                Button { log() } label: {
                    Text(total > 0 ? "Log Visit \(Money.signedUnbroken(total))" : "Log Visit")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(Theme.accentInk)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(LinearGradient(colors: [Theme.sand, Theme.gold], startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentTransition(.numericText())
                }
                .buttonStyle(.jelly(ripple: .white, radius: 14))
                .accessibilityIdentifier("quickLogVisit")
                Button("Edit") { openForm(LogPrefill(resort: draft.resort.rawValue, park: draft.park)) }
                    .font(.headline)
                    .buttonStyle(TextButtonStyle())
                    .padding(.horizontal, 6)
                    .accessibilityLabel("Edit Visit Before Logging")
            }
            HStack(spacing: 4) {
                Text(breakdown(draft, check)).foregroundStyle(.secondary)
                if draft.quote?.creditsParky == true, draft.method == .published {
                    Link(ParkyCredit.text, destination: ParkyCredit.url)
                }
            }
            .font(.caption)
        }
    }

    private func subtitle(_ draft: VisitDraft, _ check: VisitRules.Check) -> String {
        if case .duplicate = check { return "Visit logged today" }
        return "Today · " + NameList.format(VisitRules.adding(draft.holders, check: check).map(store.name))
    }

    private func breakdown(_ draft: VisitDraft, _ check: VisitRules.Check) -> String {
        let plan = draft.plan(check: check)
        let admission = plan.sum { $0.admission * Decimal($0.holders.count) }
        let parking = plan.sum { $0.parking * Decimal($0.parkingHolders.count) }
        var parts: [String] = []
        if admission > 0 { parts.append("\(Money.text(admission)) admission") }
        if parking > 0 { parts.append("\(Money.text(parking)) parking") }
        if case .parkHop = check { parts.append("park hop") }
        return parts.isEmpty ? "No admission value counted" : "Estimated: " + parts.joined(separator: " + ")
    }

    /// For a second park, one that isn't logged yet
    private func otherPark(_ draft: VisitDraft) -> String? {
        let logged = store.book.visits.filter { $0.resort == draft.resort.rawValue && Calendar.current.isDateInToday($0.date) }.map(\.park)
        return PassPark.parks(at: draft.resort).map(\.name).first { !logged.contains($0) }
    }

    private func refresh() {
        draft = .suggested(resort: appState.selectedResort, store: store, prefs: prefs, viewModel: viewModel)
    }

    private func changePark(_ park: String) {
        draft = .suggested(resort: appState.selectedResort, park: park, store: store, prefs: prefs, viewModel: viewModel)
    }

    private func loadLivePrice() async {
        guard let current = draft, let park = PassPark.named(current.park, resort: current.resort),
              let live = await AdmissionPricing.live(park: park, date: .now), !Task.isCancelled, draft?.park == current.park else { return }
        withAnimation { draft?.quote = live }
    }

    private func log() {
        guard let draft else { return }
        errorText = nil
        do {
            try draft.save(store: store, prefs: prefs, in: context)
            onDone()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
