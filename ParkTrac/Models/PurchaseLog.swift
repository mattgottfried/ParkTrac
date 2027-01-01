import Foundation
import SwiftData

@Model final class PurchaseLog {
    var amount: Double = 0
    var category: String = ""  // "Food", "Merchandise", "Tickets", the resort's return-pass name ("Lightning Lane" at Disney, "Express Pass" at Universal), "Other"
    var date: Date = Date()
    var resort: String = ""
    var note: String = ""
    var isAPEligible: Bool = true  // counts toward AP discount savings calculation
    /// Whose pass got the discount ("" = you — `PassHolders`)
    var passHolder: String = ""

    // Added with the passholder refresh. All defaulted: older records have none of it, and
    // `amount` is still what was paid, so nothing that reads it had to change.

    /// Where the park is known; the place itself (restaurant, shop) is `note`
    var park: String = ""
    /// Your own note, apart from the place
    var memo: String = ""
    /// Eligible items before the discount
    var listAmount: Double? = nil
    var discountAmount: Double? = nil
    /// 0…1, as it was that day — a later tier or rate change doesn't touch it
    var discountRate: Double? = nil
    /// `DiscountBasis`; "" = logged before discounts were saved with the purchase
    var discountBasis: String = ""
    /// Parts of `amount` that earn no discount
    var taxAmount: Double = 0
    var tipAmount: Double = 0
    var ineligibleAmount: Double = 0
    /// Tier held that day (raw value)
    var passTierRaw: String = ""
    /// Money back: `amount`, `listAmount` and `discountAmount` are negative
    var isRefund: Bool = false
    /// Kept beside the photo so lists needn't load it to know it's there
    var hasReceipt: Bool = false
    /// Photo of the receipt
    @Attribute(.externalStorage) var receiptData: Data? = nil
    /// Made once per form, so retrying a failed save can't add a second record
    var entryId: String = ""

    init(amount: Double, category: String, resort: String, note: String = "", isAPEligible: Bool = true,
         passHolder: String = PassHolders.me) {
        self.passHolder = PassHolders.store(passHolder)
        self.amount = amount
        self.category = category
        self.date = .now
        self.resort = resort
        self.note = note
        self.isAPEligible = isAPEligible
    }
}
