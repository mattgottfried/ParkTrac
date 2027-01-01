import Foundation
import SwiftData

@Model final class VisitSaving {
    var date: Date = Date()
    var resort: String = ""
    var gateValue: Double = 0
    var note: String = ""
    // Parking the pass covered that day (0 / "" when not tracked).
    // Defaulted for CloudKit lightweight migration of existing records.
    var parkingValue: Double = 0
    var parkingType: String = ""  // "Standard" or "Valet"
    /// Whose passes got the gate ticket value — comma-separated `PassHolders` keys; "" = just you
    /// (every visit logged before per-person passes). Each holder is credited `gateValue`.
    var holderKeys: String = ""
    /// Whose pass covered the parking ("" = you) — one car, one person.
    /// Several people means several cars: a comma-separated list, each credited `parkingValue`.
    var parkingHolder: String = ""

    // Added with the passholder refresh (defaulted; older records keep the park in `note`)
    var park: String = ""
    /// `AdmissionMethod`; "" = logged before it was recorded
    var admissionMethod: String = ""
    /// That day's single-day price when it was logged, whatever `gateValue` used. 0 = unknown.
    var publishedPrice: Double = 0
    /// Made once per form, so retrying a failed save can't add a second record
    var entryId: String = ""

    var holders: [String] { PassHolders.decode(holderKeys) }
    var parkingHolders: [String] { parkingValue > 0 ? PassHolders.decode(parkingHolder) : [] }
    /// Ticket value for everyone on the visit, plus parking once per car
    var totalValue: Double { gateValue * Double(holders.count) + parkingValue * Double(parkingHolders.count) }

    init(date: Date = .now, resort: String, gateValue: Double, note: String = "",
         parkingValue: Double = 0, parkingType: String = "",
         holderKeys: [String] = [PassHolders.me], parkingHolder: String = PassHolders.me) {
        self.date = date
        self.resort = resort
        self.gateValue = gateValue
        self.note = note
        self.parkingValue = parkingValue
        self.parkingType = parkingType
        self.holderKeys = PassHolders.encode(holderKeys)
        self.parkingHolder = PassHolders.store(parkingHolder)
    }
}

/// Whose pass something belongs to. "self" (`EpicPassMember.selfKey`) is the pass in Settings →
/// Annual Passes; "guest:<name>" is a party guest with their own pass (`Guest`). Stored as ""
/// for "self", so every record from before per-person passes counts as yours.
enum PassHolders {
    static let me = EpicPassMember.selfKey

    static func guestKey(_ name: String) -> String { EpicPassMember.guestKey(name) }

    /// Stored value → key ("" → me)
    static func key(_ stored: String) -> String { stored.isEmpty ? me : stored }
    /// Key → stored value (me → "")
    static func store(_ key: String) -> String { key == me ? "" : key }

    static func decode(_ stored: String) -> [String] {
        let keys = stored.split(separator: ",").map { String($0) }.filter { !$0.isEmpty }
        return keys.isEmpty ? [me] : keys
    }

    static func encode(_ keys: [String]) -> String {
        let clean = keys.map { $0.replacingOccurrences(of: ",", with: " ") }
        return clean == [me] || clean.isEmpty ? "" : clean.joined(separator: ",")
    }

    /// Does this visit credit `key` with the ticket value / the parking?
    static func gateCounts(_ saving: VisitSaving, for key: String) -> Bool { saving.holders.contains(key) }
    static func parkingCounts(_ saving: VisitSaving, for key: String) -> Bool {
        saving.parkingHolders.contains(key)
    }
}
