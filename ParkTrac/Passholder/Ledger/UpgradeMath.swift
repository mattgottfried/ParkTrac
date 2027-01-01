import Foundation

extension SavingsBook {
    /// What this pass year's food and merchandise would have saved on top at other rates. Compares
    /// prices before any discount, so it's right whether or not today's pass takes anything off.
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
            let rate = pass.rate(for: purchase.category)
            let price: Decimal
            if current != 0, rate > 0 { price = current / rate }
            else if rate == 0 { price = purchase.paid + current }
            else { return 0 }
            return Money.round(price * newRate - price * rate)
        }
    }
}
