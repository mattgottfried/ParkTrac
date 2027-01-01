import Foundation

/// How the amount on a purchase was typed in.
enum DiscountEntryMethod: String, CaseIterable, Codable, Identifiable {
    /// The price of the eligible items before the discount
    case before
    /// What the eligible items cost after the discount
    case after
    /// What you paid, plus the discount printed on the receipt
    case exact

    var id: String { rawValue }
}

/// How sure a purchase's discount is. Stored on `PurchaseLog.discountBasis` — don't rename.
enum DiscountBasis: String, Codable {
    /// Logged before discounts were saved with the purchase: worked out from the pass held that day
    case legacy = ""
    /// From the receipt, or confirmed by you
    case confirmed
    /// ThrillTrack's usual rate for this pass and place, not confirmed
    case suggested
    /// No discount on this purchase
    case none
}

/// A purchase worked out in full. Every figure is rounded to cents.
struct DiscountBreakdown: Equatable {
    /// Eligible items before the discount
    let original: Decimal
    let discount: Decimal
    /// Eligible items after the discount
    let discounted: Decimal
    /// 0…1 — the rate used, or the one the receipt works out to
    let rate: Decimal
    let tax: Decimal
    let tip: Decimal
    /// Items the discount doesn't apply to
    let ineligible: Decimal

    /// Everything that left your wallet
    var paid: Decimal { discounted + ineligible + tax + tip }
}

enum DiscountMath {
    /// Works out a purchase from one typed amount.
    ///
    /// Tax, tip and ineligible items never earn a discount. `amountIsTotal` means the amount is
    /// the receipt's bottom line, so they're taken out of it first (after / exact only — a
    /// pre-discount price can't be a total you paid).
    static func breakdown(method: DiscountEntryMethod, amount: Decimal, rate: Decimal,
                          exactDiscount: Decimal = 0, tax: Decimal = 0, tip: Decimal = 0,
                          ineligible: Decimal = 0, amountIsTotal: Bool = false) -> DiscountBreakdown {
        let rate = min(max(rate, 0), 1)
        let extras = tax + tip + ineligible
        let eligible = amountIsTotal && method != .before ? max(amount - extras, 0) : amount

        let original: Decimal
        let discount: Decimal
        let discounted: Decimal
        let effectiveRate: Decimal
        switch method {
        case .before:
            original = Money.round(eligible)
            discount = Money.round(original * rate)
            discounted = original - discount
            effectiveRate = rate
        case .after:
            discounted = Money.round(eligible)
            // A 100% discount can't be worked back from the price paid
            original = rate < 1 ? Money.round(discounted / (1 - rate)) : discounted
            discount = original - discounted
            effectiveRate = rate < 1 ? rate : 0
        case .exact:
            discounted = Money.round(eligible)
            discount = Money.round(max(exactDiscount, 0))
            original = discounted + discount
            effectiveRate = original > 0 ? discount / original : 0
        }
        return DiscountBreakdown(original: original, discount: discount, discounted: discounted, rate: effectiveRate,
                                 tax: Money.round(tax), tip: Money.round(tip), ineligible: Money.round(ineligible))
    }

    /// The discount behind a price already paid: paid × rate ÷ (1 − rate).
    static func discount(fromPaid paid: Decimal, rate: Decimal) -> Decimal {
        guard rate > 0, rate < 1 else { return 0 }
        return Money.round(paid / (1 - rate)) - Money.round(paid)
    }
}
