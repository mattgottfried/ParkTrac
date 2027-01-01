import SwiftData
import SwiftUI

// The one place saved records become ledger rows; no screen reads the models for math. Amounts
// come from the savings ledger, so these screens and Savings can't disagree.

extension PocketVisit {
    init(_ saving: VisitSaving, ref: Int) {
        let park = saving.parkName
        self.init(ref: ref, date: saving.date, resort: saving.resort, place: park.isEmpty ? saving.note : park, gate: saving.gateValue,
                  holders: saving.holders, parking: saving.parkingValue, parkingType: saving.parkingType,
                  parkingHolders: saving.parkingHolders)
    }
}

extension PocketPurchase {
    init(_ log: PurchaseLog, ref: Int) {
        let entry = log.ledgerEntry
        self.init(ref: ref, date: log.date, resort: log.resort, category: log.category, place: log.note, amount: log.amount,
                  eligible: log.isAPEligible, holder: entry.holder)
        let book = SavingsStore.shared.book
        // An older record has no discount of its own: the ledger uses the pass held that day. Before
        // the ledger has loaded that pass, the standard rate stands in.
        if entry.basis != .legacy || book.pass(resort: entry.resort, holder: entry.holder, on: entry.date) != nil {
            let discount = book.discount(of: entry)
            savedDiscount = Money.double(discount.amount)
            isConfirmed = discount.certainty == .confirmed
        }
    }
}

extension PocketRide {
    init(_ log: RideLog, ref: Int) {
        self.init(ref: ref, date: log.riddenAt, resort: log.resort, name: log.rideName, park: log.parkName, rideId: log.rideId)
    }
}
