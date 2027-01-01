import SwiftUI
import SwiftData

struct PocketPlace: Identifiable {
    let name: String
    let park: String
    let category: String
    let eligible: Bool
    var id: String { [category, park, name].joined(separator: "|") }
}

enum PocketMath {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ParkGroup.disney.timeZone
        return calendar
    }

    static func quote(_ text: String, percent: Int, locale: Locale = .current) -> (paid: Decimal, saved: Decimal)? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = input.components(separatedBy: locale.decimalSeparator ?? ".")
        guard (0...100).contains(percent), parts.count <= 2,
              parts.count == 1 || parts[1].count <= 2,
              parts.joined().allSatisfy({ $0.isASCII && $0.isNumber }),
              let amount = Decimal(string: input, locale: locale), amount > 0, amount <= 999999 else { return nil }
        var raw = amount * Decimal(percent) / 100
        var saved = Decimal.zero
        NSDecimalRound(&saved, &raw, 2, .plain)
        return (amount - saved, saved)
    }

    static func money(_ value: Double, hidden: Bool) -> String {
        hidden ? "••••" : value.formatted(.currency(code: "USD"))
    }
}

struct PocketPass: Identifiable {
    let id: ParkGroup
    let tier: String
    let cost: Double
    let expiry: Date?
    let food: Double
    let merch: Double

    @MainActor init(_ group: ParkGroup, _ app: AppState) {
        id = group
        switch group {
        case .disney:
            tier = app.disneyPassTier.rawValue
            cost = app.disneyPassCost
            expiry = app.disneyPassExpiry
            food = PassDiscountRates.disneyFoodRate(app.disneyPassTier)
            merch = PassDiscountRates.disneyMerchRate(app.disneyPassTier)
        case .universal:
            tier = app.universalPassTier.rawValue
            cost = app.universalPassCost
            expiry = app.universalPassExpiry
            food = PassDiscountRates.universalFoodRate(app.universalPassTier)
            merch = PassDiscountRates.universalMerchRate(app.universalPassTier)
        case .seaworld:
            tier = app.seaworldPassTier.rawValue
            cost = app.seaworldPassCost
            expiry = app.seaworldPassExpiry
            food = PassDiscountRates.seaworldFoodRate(app.seaworldPassTier)
            merch = PassDiscountRates.seaworldMerchRate(app.seaworldPassTier)
        }
    }

    func rate(_ category: String) -> Double {
        category == "Food" ? food : category == "Merchandise" ? merch : 0
    }
}

struct PocketDay: Identifiable {
    let id: Date
    var visits: [VisitSaving] = []
    var purchases: [PurchaseLog] = []
    var rides: [RideLog] = []
    var value: Double { visits.reduce(0) { $0 + $1.totalValue } }
    var paid: Double { purchases.reduce(0) { $0 + $1.amount } }
    var count: Int { visits.count + purchases.count + rides.count }
}

struct PocketLedger {
    var days: [Date: PocketDay] = [:]
    var ordered: [PocketDay] { days.values.sorted { $0.id > $1.id } }

    init(resort: ParkGroup, visits: [VisitSaving], purchases: [PurchaseLog], rides: [RideLog]) {
        let calendar = PocketMath.calendar
        for visit in visits where visit.resort == resort.rawValue {
            let day = calendar.startOfDay(for: visit.date)
            days[day, default: PocketDay(id: day)].visits.append(visit)
        }
        for purchase in purchases where purchase.resort == resort.rawValue {
            let day = calendar.startOfDay(for: purchase.date)
            days[day, default: PocketDay(id: day)].purchases.append(purchase)
        }
        for ride in rides where ride.resort == resort.rawValue {
            let day = calendar.startOfDay(for: ride.riddenAt)
            days[day, default: PocketDay(id: day)].rides.append(ride)
        }
    }

    func recovered(_ pass: PocketPass, since start: Date) -> Double {
        var total = 0.0
        for day in days.values {
            for visit in day.visits where visit.date >= start {
                if PassHolders.gateCounts(visit, for: PassHolders.me) { total += visit.gateValue }
                if PassHolders.parkingCounts(visit, for: PassHolders.me) { total += visit.parkingValue }
            }
            for item in day.purchases where item.date >= start && item.isAPEligible &&
                PassHolders.key(item.passHolder) == PassHolders.me {
                let rate = pass.rate(item.category)
                total += item.amount * rate / (1 - rate)
            }
        }
        return total
    }
}
