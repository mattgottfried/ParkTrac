import AppIntents
import Foundation
import SwiftData

// Siri, Shortcuts and the Action Button for passholder logging. They save through
// `ActivityLogger` like the forms do, and ask first when something is unsure.

/// What the intents work from. They can run without the app's screens ever having loaded, so they
/// read the saved records themselves.
@MainActor
private struct PassIntentData {
    let appState = AppState()
    let store = SavingsStore()
    let context = PersistenceController.container.mainContext

    init() throws {
        // Nothing real is open, so a total would be wrong and an entry wouldn't last
        guard PersistenceController.storageMode != .inMemory else { throw PassIntentError.noData }
        let built = SavingsStore.build(visits: try context.fetch(FetchDescriptor<VisitSaving>()),
                                       purchases: try context.fetch(FetchDescriptor<PurchaseLog>()),
                                       periods: try context.fetch(FetchDescriptor<PassPeriod>()),
                                       guests: try context.fetch(FetchDescriptor<Guest>()), appState: appState)
        store.update(book: built.book, people: built.people)
    }
}

/// What Siri says when it couldn't be done
private enum PassIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noData

    var localizedStringResource: LocalizedStringResource {
        "ThrillTrack couldn't open your saved data. Check that your device has free storage, open ThrillTrack once, then try again."
    }
}

extension ActivityLogger.SaveError: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "ThrillTrack couldn't save this, so it wasn't logged. Check that your device has free storage, then try again."
    }
}

// MARK: - Choices

/// Parks a pass gets you into. Names match `PassPark`.
enum PassParkOption: String, AppEnum {
    case magicKingdom = "Magic Kingdom"
    case epcot = "EPCOT"
    case hollywoodStudios = "Hollywood Studios"
    case animalKingdom = "Animal Kingdom"
    case blizzardBeach = "Blizzard Beach"
    case typhoonLagoon = "Typhoon Lagoon"
    case universalStudios = "Universal Studios Florida"
    case islandsOfAdventure = "Islands of Adventure"
    case epicUniverse = "Epic Universe"
    case volcanoBay = "Volcano Bay"
    case seaWorld = "SeaWorld Orlando"
    case aquatica = "Aquatica Orlando"
    case discoveryCove = "Discovery Cove Orlando"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Park")
    static let caseDisplayRepresentations: [PassParkOption: DisplayRepresentation] = [
        .magicKingdom: "Magic Kingdom", .epcot: "EPCOT", .hollywoodStudios: "Hollywood Studios",
        .animalKingdom: "Animal Kingdom", .blizzardBeach: "Blizzard Beach", .typhoonLagoon: "Typhoon Lagoon",
        .universalStudios: "Universal Studios", .islandsOfAdventure: "Islands of Adventure", .epicUniverse: "Epic Universe",
        .volcanoBay: "Volcano Bay", .seaWorld: "SeaWorld", .aquatica: "Aquatica", .discoveryCove: "Discovery Cove",
    ]

    var resort: ParkGroup {
        ParkGroup.allCases.first { PassPark.parks(at: $0).contains { $0.name == rawValue } } ?? .disney
    }
}

enum PurchaseKind: String, AppEnum {
    case dining, merchandise, experience, other

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Purchase Type")
    static let caseDisplayRepresentations: [PurchaseKind: DisplayRepresentation] = [
        .dining: "Dining", .merchandise: "Merchandise", .experience: "Experience", .other: "Other",
    ]

    var action: LogAction {
        switch self {
        case .dining:      return .dining
        case .merchandise: return .merchandise
        case .experience:  return .experience
        case .other:       return .expense
        }
    }
}

// MARK: - Purchase

/// "Log a dining purchase in ThrillTrack" → Siri asks for the amount.
struct LogPurchaseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a Purchase"
    static let description = IntentDescription("Saves what you paid at the resort you're at, with your pass's usual discount marked as an estimate.")

    @Parameter(title: "Type", default: .dining)
    var kind: PurchaseKind

    @Parameter(title: "Amount Paid", description: "The price after any discount, before tax and tip.", controlStyle: .field,
               inclusiveRange: (0.01, 100_000), requestValueDialog: "How much did you pay, after the discount?")
    var amount: Double

    @Parameter(title: "Place", description: "A restaurant or shop. Optional.")
    var place: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log a \(\.$kind) purchase of \(\.$amount)") { \.$place }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let data = try PassIntentData()
        let resort = data.appState.selectedResort
        var draft = PurchaseDraft(resort: resort.rawValue, category: kind.action.category ?? SpendCategory.other)
        draft.amount = Money.from(amount)
        draft.location = place ?? ""
        draft.park = data.store.book.visits.filter { $0.resort == resort.rawValue && Calendar.current.isDateInToday($0.date) }
            .max { $0.date < $1.date }?.park ?? ""
        draft.holder = data.store.people(at: resort).first?.key ?? PassHolders.me
        draft.suggestDiscount(store: data.store)
        try ActivityLogger.savePurchase(draft, in: data.context)
        await MealReminders.shared.update(context: data.context)
        let result = draft.breakdown
        var text = "Logged \(Money.text(result.paid)) for \(kind.action.title.lowercased())"
        if let place, !place.isEmpty { text += " at \(place)" }
        text += " at \(resort.shortName)."
        if result.discount > 0 { text += " Your pass should have saved about \(Money.text(result.discount)). Check it against the receipt in ThrillTrack." }
        return .result(dialog: "\(text)")
    }
}

// MARK: - Visit

/// "Log my visit to EPCOT in ThrillTrack"
struct LogVisitIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a Park Visit"
    static let description = IntentDescription("Saves today's visit with the usual people, ticket value and parking.")

    @Parameter(title: "Park", requestValueDialog: "Which park?")
    var park: PassParkOption

    static var parameterSummary: some ParameterSummary { Summary("Log a visit to \(\.$park)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let data = try PassIntentData()
        let prefs = PassholderPrefs.shared
        let draft = VisitDraft.suggested(resort: park.resort, park: park.rawValue, store: data.store, prefs: prefs, viewModel: nil)
        let check = draft.check(in: data.store.book)
        let names = NameList.format(VisitRules.adding(draft.holders, check: check).map(data.store.name(for:)))
        if case .duplicate = check {
            return .result(dialog: "You've already logged \(park.rawValue) today, so I didn't add it again.")
        }
        let value = draft.total(check: check)
        // Who came is a guess the first time
        if VisitRules.adding(draft.holders, check: check).count > 1, prefs.lastHolders[park.resort.rawValue] == nil {
            try await requestConfirmation(result: .result(dialog: "Log \(park.rawValue) today for \(names), worth \(Money.text(value))?"))
        }
        let models = try ActivityLogger.saveVisit(draft.entry(check: check), in: data.context)
        guard !models.isEmpty else { return .result(dialog: "There was nothing new to log for \(park.rawValue) today.") }
        prefs.setLastHolders(draft.holders, for: park.resort)
        return .result(dialog: value > 0 ? "Logged \(park.rawValue) for \(names). That's \(Money.text(value)) of value from your pass."
            : "Logged \(park.rawValue) for \(names).")
    }
}

// MARK: - Savings

/// "How much have I saved with my annual pass?"
struct PassSavingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Annual Pass Savings"
    static let description = IntentDescription("Tells you what your passes at the selected resort have saved this pass year, and how close they are to paying for themselves.")
    /// Not read out from a locked phone
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let data = try PassIntentData()
        let resort = data.appState.selectedResort
        let summary = data.store.book.summary(SavingsQuery(resorts: [resort.rawValue]))
        return .result(dialog: "\(PassSavingsAnswer.text(summary, resort: resort.shortName))")
    }
}

enum PassSavingsAnswer {
    static func text(_ summary: SavingsSummary, resort: String) -> String {
        guard !summary.passes.isEmpty else { return "You haven't added a \(resort) pass in ThrillTrack yet." }
        let passes = summary.passes.count == 1 ? "Your \(resort) pass has" : "Your \(resort) passes have"
        var text = "\(passes) given you \(Money.text(summary.totalValue)) of value this pass year, over \(summary.visits) visit\(summary.visits == 1 ? "" : "s")."
        guard let net = summary.netValue else { return text + " Add what you paid to see whether that covers the cost." }
        if net >= 0 {
            text += " That's \(Money.text(net)) more than you paid."
        } else {
            text += " \(Money.text(-net)) to go before it covers what you paid."
            if let visits = summary.visitsToBreakEven { text += " That's about \(visits) more visit\(visits == 1 ? "" : "s")." }
        }
        return text
    }
}
