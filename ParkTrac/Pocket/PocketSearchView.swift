import SwiftData
import SwiftUI

/// One search for rides, food, shops, purchases, visits, reservations, benefits and settings.
/// Everything is looked up on the phone.
struct PocketSearchView: View {
    @Query(sort: \BucketRestaurant.name) private var restaurants: [BucketRestaurant]
    @Query(sort: \HotelStay.hotelName) private var hotels: [HotelStay]
    @Query(sort: \DiningReservation.date, order: .reverse) private var reservations: [DiningReservation]
    @Environment(WaitTimesViewModel.self) private var viewModel

    var body: some View {
        PocketReader { book in
            PocketSearchScreen(index: PocketSearchIndex(book: book, rides: viewModel.allRides, parks: viewModel.currentParks, resort: viewModel.selectedGroup,
                                                        restaurants: restaurants, hotels: hotels, reservations: reservations))
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .pocketScreen()
    }
}

// MARK: - Index

/// What can be found, and where each result goes
@MainActor
private struct PocketSearchIndex {
    enum Target {
        case tool(PocketTool)
        case ride(id: String)
        case restaurant(BucketRestaurant)
        case hotel(HotelStay)
        case place(PocketPlace, ParkGroup)
        case benefit(PocketBenefit)
        case reservations
        case purchase(PurchaseLog)
        case visit(VisitSaving)
        case setting(PocketSettingLink)
    }

    /// A row before its words are prepared, which happens off the main thread
    struct Entry: Sendable {
        let id: String
        let kind: PocketSearchKind
        let title: String
        let subtitle: String
        let keywords: String
    }

    let book: PocketBook
    let rides: [DisplayRide]
    let parks: [ParkEntity]
    let resort: ParkGroup
    let restaurants: [BucketRestaurant]
    let hotels: [HotelStay]
    let reservations: [DiningReservation]

    /// Changes when the index needs building again
    var signature: String {
        let ledger = book.ledger
        return [resort.rawValue, "\(rides.count)", "\(restaurants.count)", "\(hotels.count)", "\(reservations.count)",
                "\(ledger.visits.hashValue)", "\(ledger.purchases.hashValue)", "\(PocketPreferences.shared.hidesAmounts)"].joined(separator: "|")
    }

    func build() -> (entries: [Entry], targets: [String: Target]) {
        var entries: [Entry] = [], targets: [String: Target] = [:]
        func add(_ kind: PocketSearchKind, _ id: String, _ title: String, _ subtitle: String, _ keywords: String = "", _ target: Target) {
            guard !title.isEmpty, targets["\(kind.rawValue):\(id)"] == nil else { return }
            entries.append(Entry(id: id, kind: kind, title: title, subtitle: subtitle, keywords: keywords))
            targets["\(kind.rawValue):\(id)"] = target
        }

        for tool in PocketTool.allCases where tool != .search { add(.tool, tool.rawValue, tool.title, tool.detail, "passholder ap", .tool(tool)) }
        let parkNames = Dictionary(parks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for ride in rides { add(.ride, ride.id, ride.name, parkNames[ride.parkId] ?? resort.shortName, "ride attraction wait", .ride(id: ride.id)) }
        for restaurant in restaurants where ParkGroup(rawValue: restaurant.resort) != nil {
            add(.restaurant, restaurant.id.uuidString, restaurant.name,
                [restaurant.park, restaurant.category, restaurant.isClosed ? "Closed for good" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                "\(restaurant.resort) food dining restaurant", .restaurant(restaurant))
        }
        for resort in ParkGroup.allCases {
            for shop in PocketCatalog.places(resort) where shop.category == "Merchandise" {
                add(.shop, "\(resort.rawValue)|\(shop.id)", shop.name, shop.park, "\(resort.rawValue) shop store gift merchandise", .place(shop, resort))
            }
        }
        for hotel in hotels where ParkGroup(rawValue: hotel.resort) != nil {
            add(.hotel, hotel.id.uuidString, hotel.hotelName, hotel.tier, "\(hotel.resort) hotel stay", .hotel(hotel))
        }
        for benefit in PocketBenefits.current() {
            add(.benefit, benefit.id, benefit.title, benefit.resort.shortName, "\(benefit.kind.title) \(benefit.detail) pass discount perk", .benefit(benefit))
        }
        for (index, reservation) in reservations.enumerated()
        where ParkGroup(rawValue: reservation.resort) != nil && !UndoDeleteCenter.shared.isHidden(reservation) {
            add(.reservation, "\(index)", reservation.restaurantName,
                PocketRecords.formatted(reservation.date, .dateTime.weekday(.abbreviated).month(.abbreviated).day().year().hour().minute()),
                "reservation dining \(reservation.confirmationNumber)", .reservations)
        }
        for purchase in book.ledger.purchases {
            add(.purchase, "\(purchase.ref)", purchase.place.isEmpty ? purchase.category : purchase.place,
                "\(pocketMoney(purchase.amount)) · \(PocketRecords.dayText(PocketMath.day(purchase.date)))",
                "\(purchase.category) \(purchase.resort) purchase \(PocketRecords.monthText(purchase.date))", .purchase(book.purchases[purchase.ref]))
        }
        for visit in book.ledger.visits {
            add(.visit, "\(visit.ref)", visit.place.isEmpty ? "Visit" : visit.place, PocketRecords.dayText(PocketMath.day(visit.date)),
                "\(visit.resort) visit \(PocketRecords.monthText(visit.date))", .visit(book.visits[visit.ref]))
        }
        for link in PocketSettingLink.allCases { add(.setting, link.rawValue, link.title, link.detail, link.keywords, .setting(link)) }
        return (entries, targets)
    }
}

/// Screens elsewhere in the app that search can open
enum PocketSettingLink: String, CaseIterable, Identifiable {
    case passes, savings, offers, spending, epic, crowds, rideCounter, badges, trip, visits, recaps, heights, tips, characters, resort, appSettings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .passes:      return "Annual Passes"
        case .savings:     return "Pass Savings"
        case .offers:      return "AP Offers"
        case .spending:    return "Spending"
        case .epic:        return "Epic Universe Reservations"
        case .crowds:      return "Crowd Calendar"
        case .rideCounter: return "Ride Counter"
        case .badges:      return "Badges"
        case .trip:        return "Trip Planner"
        case .visits:      return "Visit History"
        case .recaps:      return "Recaps"
        case .heights:     return "Height Checker"
        case .tips:        return "Tip Calculator"
        case .characters:  return "Character Finder"
        case .resort:      return "Switch Resort"
        case .appSettings: return "App Settings"
        }
    }

    var detail: String {
        switch self {
        case .passes:      return "Tier, expiry and add-ons"
        case .savings:     return "Break-even, renew and upgrade"
        case .offers:      return "Mark offers as used"
        case .spending:    return "Purchases and trip budget"
        case .epic:        return "Track reservation days"
        case .crowds:      return "Busy days and blockouts"
        case .rideCounter: return "Every ride, counted"
        case .badges:      return "What you've earned"
        case .trip:        return "Dates and checklist"
        case .visits:      return "Past days in the parks"
        case .recaps:      return "Days and years in review"
        case .heights:     return "Who can ride what"
        case .tips:        return "Split a bill"
        case .characters:  return "Where to meet them"
        case .resort:      return "Disney, Universal or SeaWorld"
        case .appSettings: return "Alerts, map, names, export"
        }
    }

    var keywords: String {
        switch self {
        case .passes:      return "ap pass tier expiration renew price cost member"
        case .savings:     return "ap pass worth value cost recovery renewal upgrade"
        case .offers:      return "ap discount perk redeemed"
        case .spending:    return "money budget receipts purchase expense"
        case .epic:        return "universal booking reserve"
        case .crowds:      return "blockout blocked busy wait"
        case .rideCounter: return "most ridden count"
        case .badges:      return "achievement milestone"
        case .trip:        return "vacation countdown packing"
        case .visits:      return "history days trips"
        case .recaps:      return "year review summary share"
        case .heights:     return "tall kids minimum"
        case .tips:        return "gratuity restaurant split"
        case .characters:  return "meet greet princess"
        case .resort:      return "disney universal seaworld change"
        case .appSettings: return "notifications notification alerts sound satellite csv export icloud sync names reviewer hotel bus shortcuts"
        }
    }

    /// nil for the two that leave the tools
    @MainActor @ViewBuilder func screen(resort: ParkGroup) -> some View {
        switch self {
        case .passes:      AnnualPassView()
        case .savings:     PassSavingsView()
        case .offers:      APOffersView()
        case .spending:    SpendingView()
        case .epic:        EpicReservationsView()
        case .crowds:      CrowdCalendarView(resort: resort)
        case .rideCounter: RideCounterView()
        case .badges:      BadgesView()
        case .trip:        TripPlannerView()
        case .visits:      VisitHistoryView()
        case .recaps:      DayRecapListView()
        case .heights:     HeightCheckerView()
        case .tips:        TipCalculatorView()
        case .characters:  CharacterFinderView()
        case .resort, .appSettings: EmptyView()
        }
    }
}

// MARK: - Screen

private struct PocketSearchScreen: View {
    let index: PocketSearchIndex
    @AppStorage("pocketSearchKind") private var kindRaw = ""
    @AppStorage("pocketSearchRecent") private var recentRaw = ""
    @SceneStorage("pocketSearchText") private var text = ""
    @State private var items: [PocketSearchItem] = []
    @State private var targets: [String: PocketSearchIndex.Target] = [:]
    @State private var groups: [PocketSearchGroup] = []
    /// What `groups` answers, so "No results" never flashes while a search is still running
    @State private var answered = ""
    @State private var draft: PocketDraft?
    @State private var restaurant: BucketRestaurant?
    @State private var hotel: HotelStay?
    @FocusState private var isTyping: Bool
    @Environment(AppState.self) private var appState

    private var kind: PocketSearchKind? { PocketSearchKind(rawValue: kindRaw) }
    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                field
                kinds
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    start
                } else if groups.isEmpty && answered == text {
                    EmptyStateCard(title: "No results", detail: kind == nil ? "Rides are searched at \(index.resort.shortName) only. Switch resorts to find the others."
                                                                            : "Try searching everything instead of \(kind?.title ?? "")",
                                   symbol: "magnifyingglass")
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(group.kind.title).font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            if kind == nil && group.items.count == 6 {
                                Button("Show All") { kindRaw = group.kind.rawValue }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                            }
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(group.items.enumerated()), id: \.element.id) { offset, item in
                                if offset > 0 { Divider().padding(.leading, 44) }
                                row(item)
                            }
                        }
                        .pocketCard(padding: 12)
                    }
                }
            }
            .padding(Theme.Space.gutter)
        }
        .scrollDismissesKeyboard(.immediately)
        .pocketDraftSheet(item: $draft)
        .sheet(item: $restaurant) { BucketRestaurantDetailView(restaurant: $0) }
        .sheet(item: $hotel) { HotelDetailView(hotel: $0) }
        .task(id: index.signature) {
            let built = index.build()
            let prepared = await Task.detached(priority: .userInitiated) {
                built.entries.map { PocketSearchItem(id: $0.id, kind: $0.kind, title: $0.title, subtitle: $0.subtitle, keywords: $0.keywords) }
            }.value
            guard !Task.isCancelled else { return }
            targets = built.targets
            items = prepared
        }
        .task(id: "\(text)|\(kindRaw)|\(items.count)") {
            let query = text, kinds = kind.map { Set([$0]) }, items = items
            // A short pause, so a fast typist runs one search instead of five
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) {
                PocketSearch.run(query, in: items, kinds: kinds, limit: kinds == nil ? 6 : 60)
            }.value
            guard !Task.isCancelled else { return }
            groups = found
            answered = items.isEmpty ? "" : query
        }
        .onAppear { if text.isEmpty { isTyping = true } }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").pocketQuiet().accessibilityHidden(true)
            TextField("Rides, food, shops, purchases…", text: $text)
                .focused($isTyping)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(remember)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = ""; isTyping = true }
                    .labelStyle(.iconOnly).pocketQuiet().frame(width: 44, height: 44)
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 50)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous).strokeBorder(Theme.hairline))
    }

    private var kinds: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                kindButton("Everything", raw: "")
                ForEach(PocketSearchKind.allCases) { kindButton($0.title, raw: $0.rawValue) }
            }
        }
        .scrollClipDisabled()
    }

    private func kindButton(_ title: String, raw: String) -> some View {
        let isOn = kindRaw == raw
        return Button(title) { kindRaw = raw }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isOn ? AnyShapeStyle(Theme.navy) : AnyShapeStyle(Theme.card), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder private var start: some View {
        if !recent.isEmpty {
            HStack {
                Text("Recent").font(Theme.display(20)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Clear") { recentRaw = "" }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            ForEach(recent, id: \.self) { word in
                Button { text = word } label: { PocketLinkLabel(word, symbol: "clock.arrow.circlepath") }.buttonStyle(.plain)
            }
        } else {
            Text("Find a ride, a restaurant, a shop, something you bought or a setting. Long-press a result to log it.")
                .font(.subheadline).pocketQuiet()
        }
    }

    private func remember() {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard word.count > 1 else { return }
        recentRaw = ([word] + recent.filter { $0.caseInsensitiveCompare(word) != .orderedSame }).prefix(6).joined(separator: "\n")
    }

    // MARK: Results

    @ViewBuilder private func row(_ item: PocketSearchItem) -> some View {
        if let target = targets[item.id] {
            HStack(spacing: 4) {
                Group {
                    switch target {
                    case .tool(let tool):                 NavigationLink { tool.screen } label: { label(item) }
                    case .place(let place, let resort):   NavigationLink { PocketPlaceView(place: place, resort: resort) } label: { label(item) }
                    case .benefit(let benefit):
                        NavigationLink { PocketBenefitsView(start: benefit.resort, startKind: benefit.kind) } label: { label(item) }
                    case .reservations:                   NavigationLink { MyDiningView() } label: { label(item) }
                    case .purchase(let log):
                        NavigationLink { PocketEntriesView(title: "Purchase", selection: .init(purchases: [log.persistentModelID])) } label: { label(item) }
                    case .visit(let saving):
                        NavigationLink { PocketEntriesView(title: "Visit", selection: .init(visits: [saving.persistentModelID])) } label: { label(item) }
                    case .setting(let link) where link != .resort && link != .appSettings:
                        NavigationLink { link.screen(resort: index.resort) } label: { label(item) }
                    case .setting, .ride, .restaurant, .hotel:
                        Button { open(target) } label: { label(item) }
                    }
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded { remember() })
                .contextMenu { actions(target) }
                if hasActions(target) {
                    Menu { actions(target) } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Log \(item.title)")
                }
            }
        }
    }

    private func label(_ item: PocketSearchItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.symbol).foregroundStyle(Theme.accent).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.semibold))
                if !item.subtitle.isEmpty { PocketText(item.subtitle).font(.caption).pocketQuiet() }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func open(_ target: PocketSearchIndex.Target) {
        switch target {
        case .ride(let id):              PocketRouter.shared.leave(for: .ride(id: id))
        case .restaurant(let found):     restaurant = found
        case .hotel(let found):          hotel = found
        case .setting(.resort):          PocketRouter.shared.leave { appState.showResortPicker = true }
        case .setting(.appSettings):     PocketRouter.shared.leave(for: .settings)
        case .setting, .tool, .place, .benefit, .reservations, .purchase, .visit: break
        }
    }

    private func hasActions(_ target: PocketSearchIndex.Target) -> Bool {
        switch target {
        case .restaurant(let restaurant): return !restaurant.isClosed
        case .place, .purchase, .visit, .hotel: return true
        case .tool, .ride, .benefit, .reservations, .setting: return false
        }
    }

    @ViewBuilder private func actions(_ target: PocketSearchIndex.Target) -> some View {
        switch target {
        case .restaurant(let restaurant):
            if !restaurant.isClosed, let resort = ParkGroup(rawValue: restaurant.resort) {
                Button("Log a Purchase Here", systemImage: "cart.badge.plus") { draft = .purchase(.at(restaurant, resort: resort)) }
            }
        case .place(let place, let resort):
            Button("Log a Purchase Here", systemImage: "cart.badge.plus") { draft = .purchase(.at(place, resort: resort)) }
        case .hotel(let hotel):
            if let resort = ParkGroup(rawValue: hotel.resort) {
                Button("Log Hotel Spending", systemImage: "cart.badge.plus") { draft = .purchase(.at(hotel, resort: resort)) }
            }
        case .purchase(let log):
            Button("Edit", systemImage: "pencil") { draft = .editPurchase(log) }
            if let again = PocketPurchaseDraft.repeating(PocketPurchase(log, ref: 0)) {
                Button("Log Again", systemImage: "arrow.clockwise") { draft = .purchase(again) }
            }
        case .visit(let saving):
            Button("Edit", systemImage: "pencil") { draft = .editVisit(saving) }
        case .tool, .ride, .benefit, .reservations, .setting:
            EmptyView()
        }
    }
}
