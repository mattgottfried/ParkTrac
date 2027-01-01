import Foundation
import SwiftData

/// Saves, edits and removes visits and purchases. Every screen and Siri go through here, so
/// nothing is reported as saved until it is, a failed save leaves no half-written record behind,
/// and a retry can't add a second one.
@MainActor
enum ActivityLogger {
    struct SaveError: LocalizedError, CustomNSError {
        let underlying: any Error
        var errorDescription: String? { SaveFailure("This entry", underlying).message }
        /// So `SaveFailure` can still find a full disk underneath
        var errorUserInfo: [String: Any] { [NSUnderlyingErrorKey: underlying as NSError] }
    }

    typealias Saver = (ModelContext) throws -> Void
    nonisolated static let defaultSaver: Saver = { try RecordSaving.save($0) }

    // MARK: Visits

    /// Everything a visit form knows. `plan` holds the records it turns into.
    struct VisitEntry {
        var entryId: String
        var resort: ParkGroup
        var park: String
        var date: Date
        var plan: [PlannedVisit]
        var publishedPrice: Decimal
        var parkingType: String
        var note: String
    }

    @discardableResult
    static func saveVisit(_ entry: VisitEntry, in context: ModelContext, saver: Saver = defaultSaver) throws -> [VisitSaving] {
        let existing = visits(entryId: entry.entryId, in: context)
        if !existing.isEmpty { return existing }
        let models = entry.plan.map { planned -> VisitSaving in
            let model = VisitSaving(date: entry.date, resort: entry.resort.rawValue, gateValue: 0)
            apply(entry, planned, to: model)
            return model
        }
        try insert(models, in: context, saver: saver)
        return models
    }

    static func updateVisit(_ model: VisitSaving, with entry: VisitEntry, in context: ModelContext, saver: Saver = defaultSaver) throws {
        guard let planned = entry.plan.first else { return }
        let before = VisitSnapshot(model)
        let entryId = model.entryId
        apply(entry, planned, to: model)
        model.entryId = entryId   // editing doesn't make it a new entry
        do { try saver(context) } catch {
            before.restore(model)
            throw SaveError(underlying: error)
        }
    }

    private static func apply(_ entry: VisitEntry, _ planned: PlannedVisit, to model: VisitSaving) {
        model.date = entry.date
        model.resort = entry.resort.rawValue
        model.park = entry.park
        // Screens from before the refresh show `note`, so it keeps a name when you typed none
        model.note = entry.note.isEmpty ? entry.park : entry.note
        model.gateValue = Money.double(planned.admission)
        model.admissionMethod = planned.method.rawValue
        model.publishedPrice = Money.double(entry.publishedPrice)
        model.holderKeys = PassHolders.encode(planned.holders)
        model.parkingValue = planned.parkingHolders.isEmpty ? 0 : Money.double(planned.parking)
        model.parkingType = planned.parkingHolders.isEmpty ? "" : entry.parkingType
        model.parkingHolder = planned.parkingHolders.isEmpty ? "" : PassHolders.encode(planned.parkingHolders)
        model.entryId = entry.entryId
    }

    // MARK: Purchases

    @discardableResult
    static func savePurchase(_ draft: PurchaseDraft, in context: ModelContext, saver: Saver = defaultSaver) throws -> PurchaseLog {
        if let existing = purchase(entryId: draft.entryId, in: context) { return existing }
        let model = PurchaseLog(amount: 0, category: draft.category, resort: draft.resort, note: draft.location,
                                isAPEligible: false, passHolder: draft.holder)
        apply(draft, to: model)
        try insert([model], in: context, saver: saver)
        return model
    }

    static func updatePurchase(_ model: PurchaseLog, with draft: PurchaseDraft, in context: ModelContext, saver: Saver = defaultSaver) throws {
        let before = PurchaseSnapshot(model)
        let entryId = model.entryId
        apply(draft, to: model)
        model.entryId = entryId
        do { try saver(context) } catch {
            before.restore(model)
            throw SaveError(underlying: error)
        }
    }

    private static func apply(_ draft: PurchaseDraft, to model: PurchaseLog) {
        let b = draft.breakdown
        model.amount = Money.double(b.paid * draft.sign)
        model.category = draft.category
        model.date = draft.date
        model.resort = draft.resort
        model.park = draft.park
        model.note = draft.location
        model.memo = draft.memo
        model.listAmount = Money.double(b.original * draft.sign)
        model.discountAmount = Money.double(b.discount * draft.sign)
        model.discountRate = (b.rate as NSDecimalNumber).doubleValue
        model.discountBasis = draft.basis.rawValue
        model.isAPEligible = b.discount > 0
        model.taxAmount = Money.double(b.tax)
        model.tipAmount = Money.double(b.tip)
        model.ineligibleAmount = Money.double(b.ineligible)
        model.passTierRaw = draft.tierRaw
        model.passHolder = PassHolders.store(draft.holder)
        model.isRefund = draft.isRefund
        model.receiptData = draft.receipt
        model.hasReceipt = draft.receipt != nil
        model.entryId = draft.entryId
    }

    /// A saving with nothing bought.
    @discardableResult
    static func saveSaving(_ draft: SavingDraft, in context: ModelContext, saver: Saver = defaultSaver) throws -> PurchaseLog {
        if let existing = purchase(entryId: draft.entryId, in: context) { return existing }
        let model = PurchaseLog(amount: 0, category: draft.category, resort: draft.resort, note: draft.title,
                                isAPEligible: true, passHolder: draft.holder)
        apply(draft, to: model)
        try insert([model], in: context, saver: saver)
        return model
    }

    static func updateSaving(_ model: PurchaseLog, with draft: SavingDraft, in context: ModelContext, saver: Saver = defaultSaver) throws {
        let before = PurchaseSnapshot(model)
        let entryId = model.entryId
        apply(draft, to: model)
        model.entryId = entryId
        do { try saver(context) } catch {
            before.restore(model)
            throw SaveError(underlying: error)
        }
    }

    private static func apply(_ draft: SavingDraft, to model: PurchaseLog) {
        let value = Money.double(draft.value)
        model.amount = 0
        model.category = draft.category
        model.date = draft.date
        model.resort = draft.resort
        model.park = draft.park
        model.note = draft.title
        model.memo = draft.memo
        model.listAmount = value
        model.discountAmount = value
        model.discountRate = value > 0 ? 1 : 0
        model.discountBasis = (draft.isConfirmed ? DiscountBasis.confirmed : .suggested).rawValue
        model.isAPEligible = true
        model.passHolder = PassHolders.store(draft.holder)
        model.entryId = draft.entryId
    }

    // MARK: Shared

    private static func readOne<T: PersistentModel>(_ model: T, in context: ModelContext) {
        var one = FetchDescriptor<T>()
        one.fetchLimit = 1
        _ = try? context.fetchCount(one)
    }

    /// Adds records and saves, along with anything `change` does to other records: all of it is
    /// saved, or none of it. Taking it all back is a rollback, which drops every other unsaved
    /// change too, so whatever was already waiting is saved first, on its own.
    static func insert(_ models: [any PersistentModel], in context: ModelContext, saver: Saver = defaultSaver,
                       with change: () -> Void = {}) throws {
        do {
            if context.hasChanges { try saver(context) }
            for model in models { context.insert(model) }
            change()
            do { try saver(context) } catch {
                context.rollback()
                // A store that refused a save (a full disk) writes its records with the next one,
                // even after a rollback, until something is read: a retry would add a second
                for model in models { readOne(model, in: context) }
                throw error
            }
        } catch {
            throw SaveError(underlying: error)
        }
    }

    /// Takes back something just saved.
    static func remove(_ models: [any PersistentModel], in context: ModelContext, saver: Saver = defaultSaver) throws {
        for model in models where model.modelContext != nil { context.delete(model) }
        do { try saver(context) } catch { throw SaveError(underlying: error) }
    }

    private static func visits(entryId: String, in context: ModelContext) -> [VisitSaving] {
        guard !entryId.isEmpty else { return [] }
        return (try? context.fetch(FetchDescriptor<VisitSaving>(predicate: #Predicate { $0.entryId == entryId }))) ?? []
    }

    private static func purchase(entryId: String, in context: ModelContext) -> PurchaseLog? {
        guard !entryId.isEmpty else { return nil }
        var descriptor = FetchDescriptor<PurchaseLog>(predicate: #Predicate { $0.entryId == entryId })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

// MARK: - Snapshots

/// A visit's fields before an edit, to put back if the save fails or you tap Undo.
struct VisitSnapshot {
    private let date: Date, resort: String, park: String, note: String, gateValue: Double, method: String,
                published: Double, holders: String, parking: Double, parkingType: String, parkingHolder: String

    init(_ m: VisitSaving) {
        date = m.date; resort = m.resort; park = m.park; note = m.note; gateValue = m.gateValue; method = m.admissionMethod
        published = m.publishedPrice; holders = m.holderKeys; parking = m.parkingValue
        parkingType = m.parkingType; parkingHolder = m.parkingHolder
    }

    func restore(_ m: VisitSaving) {
        m.date = date; m.resort = resort; m.park = park; m.note = note; m.gateValue = gateValue; m.admissionMethod = method
        m.publishedPrice = published; m.holderKeys = holders; m.parkingValue = parking
        m.parkingType = parkingType; m.parkingHolder = parkingHolder
    }
}

struct PurchaseSnapshot {
    private let amount: Double, category: String, date: Date, resort: String, park: String, note: String, memo: String
    private let eligible: Bool, holder: String, list: Double?, discount: Double?, rate: Double?, basis: String
    private let tax: Double, tip: Double, ineligible: Double, tier: String, refund: Bool, receipt: Data?

    init(_ m: PurchaseLog) {
        amount = m.amount; category = m.category; date = m.date; resort = m.resort; park = m.park; note = m.note; memo = m.memo
        eligible = m.isAPEligible; holder = m.passHolder; list = m.listAmount; discount = m.discountAmount; rate = m.discountRate
        basis = m.discountBasis; tax = m.taxAmount; tip = m.tipAmount; ineligible = m.ineligibleAmount; tier = m.passTierRaw
        refund = m.isRefund; receipt = m.receiptData
    }

    func restore(_ m: PurchaseLog) {
        m.amount = amount; m.category = category; m.date = date; m.resort = resort; m.park = park; m.note = note; m.memo = memo
        m.isAPEligible = eligible; m.passHolder = holder; m.listAmount = list; m.discountAmount = discount; m.discountRate = rate
        m.discountBasis = basis; m.taxAmount = tax; m.tipAmount = tip; m.ineligibleAmount = ineligible; m.passTierRaw = tier
        m.isRefund = refund; m.receiptData = receipt; m.hasReceipt = receipt != nil
    }
}

// MARK: - Editing drafts

extension PurchaseDraft {
    /// The draft that reproduces a saved purchase. An older one opens with the discount worked
    /// out from the rate it has always been shown with, marked as an estimate.
    init(editing model: PurchaseLog, legacyRate: Decimal) {
        let entry = model.ledgerEntry
        let paid = abs(entry.paid)
        let tax = Money.from(model.taxAmount), tip = Money.from(model.tipAmount), ineligible = Money.from(model.ineligibleAmount)
        self.init(resort: model.resort, park: model.park, location: model.note, category: model.category)
        entryId = model.entryId.isEmpty ? UUID().uuidString : model.entryId
        amount = max(paid - tax - tip - ineligible, 0)
        self.tax = tax
        self.tip = tip
        self.ineligible = ineligible
        holder = PassHolders.key(model.passHolder)
        tierRaw = model.passTierRaw
        date = model.date
        memo = model.memo
        isRefund = model.isRefund || model.amount < 0
        receipt = model.receiptData
        switch model.basis {
        case .legacy:
            method = .after
            rate = model.isAPEligible ? legacyRate : 0
        case .none:
            method = .after
        case .confirmed, .suggested:
            restoreDiscount(abs(Money.from(model.discountAmount ?? 0)),
                            rate: Decimal(Int(((model.discountRate ?? 0) * 1000).rounded())) / 1000,
                            isConfirmed: model.basis == .confirmed)
        }
        // It's history: a new date, place or person doesn't bring in today's usual rate
        isSuggestedRate = false
    }
}

extension SavingDraft {
    init(editing model: PurchaseLog) {
        self.init(resort: model.resort, park: model.park, title: model.note, category: model.category)
        entryId = model.entryId.isEmpty ? UUID().uuidString : model.entryId
        value = Money.from(model.discountAmount ?? 0)
        isConfirmed = model.basis == .confirmed
        holder = PassHolders.key(model.passHolder)
        date = model.date
        memo = model.memo
    }
}

extension PurchaseLog {
    /// A saving with nothing bought, which has its own form
    var isSavingOnly: Bool { amount == 0 && (discountAmount ?? 0) != 0 && category != SpendCategory.parking }
}
