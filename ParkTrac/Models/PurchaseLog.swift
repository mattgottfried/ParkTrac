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
