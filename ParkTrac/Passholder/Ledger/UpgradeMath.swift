import Foundation

extension SavingsBook {
    /// What this pass year's food and merchandise would have saved on top at other rates. Compares
    /// prices before any discount, without tax, tip or items that don't qualify, and takes off the
    /// discount you actually got, so a purchase that already did better adds nothing.
    /// Purchases that don't qualify for a discount are left out when the current pass has one; a
    /// pass with no discount can't tell us which would qualify, so all of them count.
    func extraDiscount(resort: String, holder: String, foodRate: Decimal, merchRate: Decimal, now: Date = .now) -> Decimal {
        guard let pass = passes.first(where: { $0.isCurrent && $0.resort == resort && $0.holder == holder }) else { return 0 }
        return purchases(SavingsQuery(resorts: [resort], holders: [holder], scope: .passYear), now: now).sum { purchase in
            let newRate: Decimal
            switch purchase.category {
            case SpendCategory.food:        newRate = foodRate
            case SpendCategory.merchandise: newRate = merchRate
            default: return 0
            }
            let current = discount(of: purchase).amount
            if current == 0, pass.rate(for: purchase.category) > 0 { return 0 }
            let price = purchase.paid - purchase.extras + current
            let more = Money.round(abs(price) * newRate) - abs(current)
            // A refund takes back what it added
            return more > 0 ? (price < 0 ? -more : more) : 0
        }
    }
}
