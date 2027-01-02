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
    /// An `.exact` discount that was worked out earlier, not read from a receipt
    var isEstimate = false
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
        return isConfirmed || isFromReceipt ? .confirmed : .suggested
    }

    /// The discount was read off a receipt, so there's no percentage to check
    var isFromReceipt: Bool { method == .exact && !isEstimate }

    /// Puts back a discount worked out before. As a percentage when that gives the same cents, from
    /// the price after it or the price before it, so the discount follows if the amount changes.
    /// Otherwise as the same dollars, and no more certain than it was.
    mutating func restoreDiscount(_ discount: Decimal, rate: Decimal, isConfirmed: Bool) {
        let paid = amount
        self.rate = rate
        self.isConfirmed = isConfirmed
        isSuggestedRate = false
        // Only whole percentages: a receipt's own figure rarely works out to one
        let percent = rate * 100
        if rate > 0, rate < 1, percent == Decimal(NSDecimalNumber(decimal: percent).intValue) {
            for (method, amount) in [(DiscountEntryMethod.after, paid), (.before, paid + discount)] {
                let worked = DiscountMath.breakdown(method: method, amount: amount, rate: rate)
                if worked.discount == discount, worked.discounted == paid {
                    self.method = method
                    self.amount = amount
                    return
                }
            }
        }
        method = .exact
        exactDiscount = discount
        isEstimate = !isConfirmed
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

/// Everything a form can be opened with.
struct LogPrefill: Hashable {
    var resort: String?
    var park: String?
    var location: String?
    var category: String?
    /// Eligible items after the discount, or before it with `method: .before`; tax, tip and other
    /// items are on their own below
    var amount: Decimal?
    var holder: String?
    var memo: String?
    var date: Date?
    var isRefund = false
    var tax: Decimal = 0
    var tip: Decimal = 0
    var ineligible: Decimal = 0
    /// A discount to use instead of the suggested one
    var rate: Decimal?
    var exactDiscount: Decimal?
    /// `exactDiscount` was worked out, not read from a receipt
    var isEstimate = false
    var isConfirmed = false
    var method: DiscountEntryMethod?
}

extension PurchaseDraft {
    /// Buying the same thing again. A discount you checked last time is used again, as an estimate
    /// until you check the new receipt, and so is no discount with a pass. Otherwise it's
    /// suggested afresh.
    var again: LogPrefill {
        var prefill = base
        if basis == .confirmed || (basis == .none && !tierRaw.isEmpty) { prefill.rate = breakdown.rate }
        return prefill
    }

    /// Money back for this purchase: the discount goes back with it, as certain as it was.
    var refund: LogPrefill {
        var prefill = base
        prefill.isRefund = true
        let b = breakdown
        // A rate follows along when only part is refunded, so use one if it gives the same cents
        if DiscountMath.breakdown(method: .after, amount: b.discounted, rate: b.rate).discount == b.discount {
            prefill.rate = b.rate
            prefill.isConfirmed = basis == .confirmed
        } else {
            prefill.exactDiscount = b.discount
            prefill.isEstimate = basis != .confirmed
        }
        return prefill
    }

    private var base: LogPrefill {
        let b = breakdown
        return LogPrefill(resort: resort, park: park.isEmpty ? nil : park, location: location, category: category, amount: b.discounted,
                          holder: holder, tax: b.tax, tip: b.tip, ineligible: b.ineligible)
    }

    /// Takes everything the prefill has an answer for
    mutating func fill(from prefill: LogPrefill) {
        if let value = prefill.location { location = value }
        if let value = prefill.category { category = value }
        if let value = prefill.park { park = value }
        if let value = prefill.holder { holder = value }
        if let value = prefill.memo { memo = value }
        if let value = prefill.date { date = value }
        amount = prefill.amount ?? 0
        tax = prefill.tax
        tip = prefill.tip
        ineligible = prefill.ineligible
        isRefund = prefill.isRefund
        if let value = prefill.method { method = value }
        if let value = prefill.exactDiscount {
            method = .exact
            exactDiscount = value
            isEstimate = prefill.isEstimate
            isSuggestedRate = false
        } else if let value = prefill.rate {
            rate = value
            isSuggestedRate = false
            isConfirmed = prefill.isConfirmed
        }
    }
}
