import SwiftData
import SwiftUI

// The one place saved records become ledger rows; no screen reads the models for math. Swapped for
// `docs/passholder-integration/PocketRows.swift` when the savings ledger joins, so both agree.

extension PocketVisit {
    init(_ saving: VisitSaving, ref: Int) {
        self.init(ref: ref, date: saving.date, resort: saving.resort, place: saving.note, gate: saving.gateValue,
                  holders: saving.holders, parking: saving.parkingValue, parkingType: saving.parkingType,
                  parkingHolders: [PassHolders.key(saving.parkingHolder)])
    }
}

extension PocketPurchase {
    init(_ log: PurchaseLog, ref: Int) {
        self.init(ref: ref, date: log.date, resort: log.resort, category: log.category, place: log.note, amount: log.amount,
                  eligible: log.isAPEligible, holder: PassHolders.key(log.passHolder))
    }
}

extension PocketRide {
    init(_ log: RideLog, ref: Int) {
        self.init(ref: ref, date: log.riddenAt, resort: log.resort, name: log.rideName, park: log.parkName, rideId: log.rideId)
    }
}
