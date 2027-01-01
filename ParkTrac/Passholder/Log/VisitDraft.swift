import SwiftUI
import SwiftData
import CoreLocation

/// What a visit form holds. Quick Log's one-tap card, the full form and Siri all start from
/// `suggested(…)` and save through `save(…)`, so they can't disagree about a visit's value.
struct VisitDraft: Equatable {
    /// Made once per form: a retry after a failed save can't add a second record
    var entryId = UUID().uuidString
    var resort: ParkGroup
    var park: String
    var date = Date()
    var holders: [String]
    var quote: AdmissionQuote?
    var method: AdmissionMethod = .published
    /// Per person, for `.custom`
    var customAdmission: Decimal = 0
    /// Per person, from your ticket comparison (`.multiDay`)
    var multiDayAdmission: Decimal = 0
    /// Count full admission again at a second park the same day
    var countsHopAdmission = false
    var parking: ParkingChoice = .none
    /// Per car
    var parkingPrice: Decimal = 0
    /// One holder per car
    var parkingHolders: [String] = []
    var note = ""

    /// Per person, before the park-hop rule
    var admission: Decimal {
        switch method {
        case .published, .unknown: return quote?.amount ?? 0
        case .multiDay:            return multiDayAdmission
        case .custom, .legacy:     return customAdmission
        case .excluded:            return 0
        }
    }

    /// What's stored: a published price that wasn't found is "unknown", not $0 published
    private var savedMethod: AdmissionMethod {
        method == .published && admission == 0 ? .unknown : method
    }

    func plan(check: VisitRules.Check) -> [PlannedVisit] {
        VisitRules.plan(holders: holders, admission: admission, method: savedMethod,
                        parking: parking == .none ? 0 : parkingPrice, parkingHolders: parkingHolders,
                        check: check, countHopAdmission: countsHopAdmission)
    }

    func total(check: VisitRules.Check) -> Decimal { plan(check: check).sum(\.total) }

    func check(in book: SavingsBook, excluding id: String? = nil) -> VisitRules.Check {
        VisitRules.check(date: date, resort: resort.rawValue, park: park, holders: holders, existing: book.visits, excluding: id)
    }

    var problem: String? {
        if holders.isEmpty { return "Choose whose pass was used" }
        if park.isEmpty { return "Choose a park" }
        return nil
    }

    func entry(check: VisitRules.Check) -> ActivityLogger.VisitEntry {
        ActivityLogger.VisitEntry(entryId: entryId, resort: resort, park: park, date: date, plan: plan(check: check),
                                  publishedPrice: quote?.amount ?? 0, parkingType: parking == .none ? "" : parking.rawValue, note: note)
    }
}

// MARK: - Suggestions

extension VisitDraft {
    /// The park you're probably at, from whatever is known. Never asks for location.
    /// Siri has no `viewModel`, so there it goes by what you've logged.
    static func suggestedPark(resort: ParkGroup, store: SavingsStore, viewModel: WaitTimesViewModel?) -> String {
        let epicToday = resort == .universal && EpicReservationService.shared.reservation(on: EpicDay.key(.now)) != nil
        let parks = viewModel?.parksByGroup[resort] ?? []
        let focused = viewModel?.selectedGroup == resort ? viewModel?.filterPark?.name : nil
        return ParkSuggestion.pick(
            near: PassPark.nearest(to: LocationService.shared.userCoordinate, in: parks, resort: resort)?.name,
            lastLoggedToday: loggedToday(resort: resort, store: store),
            focused: focused.flatMap { PassPark.named($0, resort: resort)?.name },
            reserved: epicToday ? "Epic Universe" : nil,
            lastVisited: store.book.visits.filter { $0.resort == resort.rawValue && !$0.park.isEmpty }.max { $0.date < $1.date }?.park
        ) ?? PassPark.parks(at: resort).first?.name ?? ""
    }

    /// The park of the last visit or ride logged today
    static func loggedToday(resort: ParkGroup, store: SavingsStore) -> String? {
        var logged = store.book.visits.filter { $0.resort == resort.rawValue }.map { (park: $0.park, date: $0.date) }
        if let ride = store.lastRide, ride.resort == resort.rawValue, let park = PassPark.named(ride.park, resort: resort)?.name {
            logged.append((park, ride.date))
        }
        return ParkSuggestion.latest(logged, on: .now)
    }

    static func suggested(resort: ParkGroup, park: String? = nil, date: Date = .now, store: SavingsStore,
                          prefs: PassholderPrefs, viewModel: WaitTimesViewModel?) -> VisitDraft {
        let passHolders = store.people(at: resort).map(\.key)
        let last = (prefs.lastHolders[resort.rawValue] ?? []).filter(passHolders.contains)
        var draft = VisitDraft(resort: resort, park: park ?? suggestedPark(resort: resort, store: store, viewModel: viewModel),
                               date: date, holders: last.isEmpty ? passHolders : last)
        draft.applyPrices(prefs: prefs)
        draft.suggestParking(store: store)
        // No pass here: you paid to get in, so there's no admission to count as savings
        if !draft.holders.contains(where: { !store.currentTier(at: resort, holder: $0).isEmpty }) { draft.method = .excluded }
        return draft
    }

    /// The offline price for this park and day, valued the way you've chosen for the resort.
    mutating func applyPrices(prefs: PassholderPrefs) {
        quote = PassPark.named(park, resort: resort).flatMap { AdmissionPricing.offline(park: $0, date: date) }
        let preference = prefs.admissionPreference(for: resort)
        let value = preference.value(published: quote?.amount)
        switch value.method {
        case .custom:   method = .custom; customAdmission = value.amount
        case .multiDay: method = .multiDay; multiDayAdmission = value.amount
        case .excluded: method = .excluded
        default:        method = .published
        }
    }

    /// Parking the pass includes, unless it's already counted today: one car parks once a day.
    mutating func suggestParking(store: SavingsStore) {
        parking = .none
        parkingPrice = 0
        parkingHolders = []
        guard let holder = holders.first, !Self.hasParking(on: date, resort: resort, book: store.book) else { return }
        // Whoever in the party has the best parking
        let choices = holders.map { (holder: $0, choice: ParkingChoice.included(resort: resort, tierRaw: store.currentTier(at: resort, holder: $0))) }
        guard let best = choices.max(by: { $0.choice.typicalPrice(at: resort) < $1.choice.typicalPrice(at: resort) }),
              best.choice != .none else {
            parkingHolders = [holder]
            return
        }
        parking = best.choice
        parkingPrice = best.choice.typicalPrice(at: resort)
        parkingHolders = [best.holder]
    }

    /// Parking already logged that day, with a visit or on its own
    static func hasParking(on date: Date, resort: ParkGroup, book: SavingsBook) -> Bool {
        book.visits.contains { $0.resort == resort.rawValue && $0.parking > 0 && book.calendar.isDate($0.date, inSameDayAs: date) }
            || book.purchases.contains {
                $0.resort == resort.rawValue && $0.category == SpendCategory.parking && book.calendar.isDate($0.date, inSameDayAs: date)
            }
    }

    init(editing model: VisitSaving) {
        let resort = ParkGroup(rawValue: model.resort) ?? .disney
        self.init(resort: resort, park: model.parkName, date: model.date, holders: model.holders)
        entryId = model.entryId
        let saved = Money.from(model.gateValue)
        customAdmission = saved
        multiDayAdmission = saved
        if model.publishedPrice > 0 {
            quote = AdmissionQuote(amount: Money.from(model.publishedPrice), source: .saved)
        }
        method = AdmissionMethod(rawValue: model.admissionMethod) ?? .legacy
        // Keep exactly what was saved, even if it's no longer what the price list says
        if method == .published, quote?.amount != saved { method = .custom }
        if method == .unknown { method = saved > 0 ? .custom : .published }
        countsHopAdmission = true
        parking = ParkingChoice(rawValue: model.parkingType) ?? (model.parkingValue > 0 ? .standard : .none)
        parkingPrice = Money.from(model.parkingValue)
        parkingHolders = model.parkingHolders
        note = model.typedNote
    }
}

// MARK: - Saving

extension VisitDraft {
    /// Saves, then shows what it was worth with Undo. Throws with nothing saved.
    @MainActor
    func save(store: SavingsStore, prefs: PassholderPrefs, in context: ModelContext) throws {
        let check = check(in: store.book)
        let value = total(check: check)
        let models = try ActivityLogger.saveVisit(entry(check: check), in: context)
        prefs.setLastHolders(holders, for: resort)
        LogCenter.shared.didSave(value > 0 ? "Visit logged · \(Money.signed(value))" : "Visit logged", detail: park) {
            try ActivityLogger.remove(models, in: context)
        }
    }

    /// Anything worth knowing before logging this: a missing add-on or a blocked date. Never stops
    /// you, since the gate is the authority.
    func notices(appState: AppState, guests: [Guest], store: SavingsStore) -> [String] {
        VisitNotice.merged(holders.compactMap { holder in
            guard let pass = PassBook.details(resort, holder: holder, appState: appState, guests: guests), pass.hasPass,
                  let notice = notice(pass) else { return nil }
            return (store.name(for: holder), notice)
        })
    }

    private func notice(_ pass: PassDetails) -> VisitNotice? {
        switch resort {
        case .disney:
            return BlockOutService.isBlockedOut(date, disney: DisneyPassTier(rawValue: pass.tierRaw) ?? .none) ? .blockedOut : nil
        case .universal:
            let tier = UniversalPassTier(rawValue: pass.tierRaw) ?? .none
            if park == "Epic Universe" {
                if !pass.epic { return .noEpic }
                return BlockOutService.isEpicBlockedOut(date, universal: tier, hasEpic: true) ? .blockedOutAtEpic : nil
            }
            if park == "Volcano Bay", !pass.volcanoBay { return .noVolcanoBay }
            return BlockOutService.isBlockedOut(date, universal: tier) ? .blockedOut : nil
        case .seaworld:
            let tier = SeaWorldPassTier(rawValue: pass.tierRaw) ?? .none
            let blocked = park == "Aquatica Orlando" ? BlockOutService.isAquaticaBlockedOut(date, seaworld: tier)
                : BlockOutService.isBlockedOut(date, seaworld: tier)
            return blocked ? .blockedOut : nil
        }
    }
}

/// Something to know about a pass before logging a visit with it.
enum VisitNotice: CaseIterable {
    case blockedOut, blockedOutAtEpic, noEpic, noVolcanoBay

    /// One line per reason, naming everyone it's true for
    static func merged(_ found: [(name: String, notice: VisitNotice)]) -> [String] {
        allCases.compactMap { notice in
            let names = found.filter { $0.notice == notice }.map(\.name)
            return names.isEmpty ? nil : notice.text(names)
        }
    }

    private func text(_ names: [String]) -> String {
        let one = names.count == 1
        let passes = NameList.format(names.map { "\($0)'s" }) + (one ? " pass" : " passes")
        switch self {
        case .blockedOut:       return "\(passes) \(one ? "is" : "are") blocked out on this date"
        case .blockedOutAtEpic: return "\(passes) \(one ? "is" : "are") blocked out at Epic on this date"
        case .noEpic:           return "\(passes) \(one ? "doesn't" : "don't") include Epic Universe"
        case .noVolcanoBay:     return "\(passes) \(one ? "doesn't" : "don't") include Volcano Bay"
        }
    }
}
