import Foundation

/// What a purchase form holds while it's being filled in, and what it works out to. Pure, so the
/// form, Siri and the tests all get the same answer.
struct PurchaseDraft: Equatable {
    /// Made once per form: a retry after a failed save can't add a second record
    var entryId = UUID().uuidString
    var resort: String
    var park = ""
    /// The restaurant, shop or place
    var location = ""
    var category: String
    var method: DiscountEntryMethod = .after
    var amount: Decimal = 0
    /// From the receipt (`.exact`)
    var exactDiscount: Decimal = 0
    /// 0…1
    var rate: Decimal = 0
    /// The rate came from the rules rather than from you
    var isSuggestedRate = true
    /// You checked the suggested discount against the receipt
    var isConfirmed = false
    /// The discount is what you would otherwise have paid (parking), not a line on a receipt
    var isComparison = false
    var tax: Decimal = 0
    var tip: Decimal = 0
    var ineligible: Decimal = 0
    /// The amount is the receipt's bottom line, tax and tip included
    var amountIsTotal = false
    var holder = ""
    var tierRaw = ""
    var date = Date()
    var memo = ""
    var isRefund = false
    var receipt: Data?

    var hasDiscount: Bool {
        method == .exact ? exactDiscount > 0 : rate > 0
    }

    var breakdown: DiscountBreakdown {
        DiscountMath.breakdown(method: hasDiscount ? method : .after, amount: amount, rate: hasDiscount ? rate : 0,
                               exactDiscount: exactDiscount, tax: tax, tip: tip, ineligible: ineligible,
                               amountIsTotal: amountIsTotal)
    }

    /// An exact discount is the receipt's own figure. A percentage is only an estimate until
    /// you say it matches.
    var basis: DiscountBasis {
        guard breakdown.discount > 0 else { return .none }
        if isComparison { return .suggested }
        return method == .exact || isConfirmed ? .confirmed : .suggested
    }

    /// An amount typed as a total can't be less than the tax, tip and other items inside it
    var problem: String? {
        // Nothing paid is fine when the whole price came off
        if amount <= 0, !(method == .exact && exactDiscount > 0) { return "Enter an amount" }
        if amountIsTotal, method != .before, tax + tip + ineligible > amount { return "Tax, tip and other items are more than the total" }
        return nil
    }

    /// 1, or −1 for money back
    var sign: Decimal { isRefund ? -1 : 1 }
}

/// A benefit with no purchase behind it: a free item, a perk, a discount logged on its own.
struct SavingDraft: Equatable {
    var entryId = UUID().uuidString
    var resort: String
    var park = ""
    var title = ""
    var category: String = SpendCategory.perk
    var value: Decimal = 0
    /// Off = your estimate of what it was worth
    var isConfirmed = false
    var holder = ""
    var date = Date()
    var memo = ""
}

/// What the Home Screen quick log starts from: everything a form can be opened with.
struct LogPrefill: Hashable {
    var resort: String?
    var park: String?
    var location: String?
    var category: String?
    var amount: Decimal?
    var holder: String?
    var memo: String?
    var date: Date?
    var isRefund = false
}
