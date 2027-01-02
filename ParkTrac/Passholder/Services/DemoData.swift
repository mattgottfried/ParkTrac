#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData

/// Made-up records for UI tests and screenshots. Only in debug builds on a simulator, only when
/// launched with `-demoData typical` (or `empty`, `large`), and only ever in memory: the real
/// store isn't opened, and iCloud isn't used. Pass settings come from launch arguments too
/// (`-disneyPassTier "Sorcerer Pass"`), which iOS keeps out of saved settings.
enum DemoData: String {
    case empty, typical, large

    static var requested: DemoData? { UserDefaults.standard.string(forKey: "demoData").flatMap(DemoData.init(rawValue:)) }

    func makeContainer() -> ModelContainer {
        let schema = Schema(PersistenceController.userModels + PersistenceController.telemetryModels)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            let container = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(container)
            fill(context)
            try context.save()
            return container
        } catch {
            fatalError("Demo data: \(error)")
        }
    }

    private func fill(_ context: ModelContext) {
        switch self {
        case .empty: return
        case .typical: addYear(context, visits: 9, spacing: 15, purchasesPerVisit: 2)
        case .large: addYear(context, visits: 400, spacing: 2, purchasesPerVisit: 6)
        }
        let guest = Guest(name: "Sam", hasDisneyPass: true, hasUniversalPass: true, disneyPassTier: DisneyPassTier.pirate.rawValue,
                          universalPassTier: UniversalPassTier.preferred.rawValue)
        guest.disneyPassCost = 869
        guest.universalPassCost = 594.99
        context.insert(guest)
        context.insert(PassPeriod(resort: ParkGroup.disney.rawValue, tier: DisneyPassTier.pirate.rawValue, cost: 829,
                                  startDate: day(-720), endDate: day(-355)))
        // Yesterday's dinner, to rate on the Bucket List
        let dinner = Calendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: day(-1)) ?? day(-1)
        context.insert(BucketRestaurant(name: "Garden Grill Restaurant", park: "EPCOT", resort: ParkGroup.disney.rawValue, category: "Character Dining"))
        context.insert(DiningReservation(restaurantName: "Garden Grill", resort: ParkGroup.disney.rawValue, date: dinner))
        context.insert(DiningReservation(restaurantName: "Le Cellier Steakhouse", resort: ParkGroup.disney.rawValue,
                                         date: Calendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: day(1)) ?? day(1), partySize: 2))
    }

    private func day(_ offset: Int) -> Date {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now) ?? .now
        return calendar.date(byAdding: .day, value: offset, to: noon) ?? .now
    }

    /// The same figures every time: nothing here is random.
    private func addYear(_ context: ModelContext, visits: Int, spacing: Int, purchasesPerVisit: Int) {
        let parks: [(resort: ParkGroup, name: String, price: Double)] = [
            (.disney, "EPCOT", 189), (.disney, "Magic Kingdom", 199), (.universal, "Islands of Adventure", 149), (.disney, "Animal Kingdom", 159),
        ]
        let places: [(category: String, name: String, price: Double)] = [
            (SpendCategory.food, "Connections Eatery", 42.50), (SpendCategory.merchandise, "Creations Shop", 58),
            (SpendCategory.food, "Le Cellier Steakhouse", 124), (SpendCategory.food, "Les Halles Boulangerie-Patisserie", 21.75),
        ]
        for index in 0..<visits {
            let park = parks[index % parks.count]
            let date = day(-(index * spacing + 2))
            let visit = VisitSaving(date: date, resort: park.resort.rawValue, gateValue: park.price)
            visit.park = park.name
            visit.note = park.name
            visit.admissionMethod = AdmissionMethod.published.rawValue
            visit.publishedPrice = park.price
            visit.holderKeys = PassHolders.encode(park.resort == .disney ? [PassHolders.me, "guest:Sam"] : ["guest:Sam"])
            visit.parkingValue = park.resort == .disney ? 30 : 35
            visit.parkingType = ParkingChoice.standard.rawValue
            visit.parkingHolder = PassHolders.encode([park.resort == .disney ? PassHolders.me : "guest:Sam"])
            context.insert(visit)
            for number in 0..<purchasesPerVisit {
                let place = places[(index + number) % places.count]
                var draft = PurchaseDraft(resort: park.resort.rawValue, park: park.name, location: place.name, category: place.category,
                                          method: .before, amount: Money.from(place.price), rate: Decimal(10) / 100)
                draft.isConfirmed = number == 0
                let result = draft.breakdown
                let purchase = PurchaseLog(amount: Money.double(result.paid), category: place.category, resort: park.resort.rawValue, note: place.name,
                                           isAPEligible: true, passHolder: park.resort == .disney ? PassHolders.me : "guest:Sam")
                purchase.date = date.addingTimeInterval(Double(number + 1) * 3_600)
                purchase.park = park.name
                purchase.listAmount = Money.double(result.original)
                purchase.discountAmount = Money.double(result.discount)
                purchase.discountRate = 0.1
                purchase.discountBasis = draft.basis.rawValue
                context.insert(purchase)
            }
            for ride in 0..<3 {
                context.insert(RideLog(rideId: "demo-\(ride)", rideName: ["Test Track", "Soarin'", "Frozen Ever After"][ride], parkId: "demo",
                                       parkName: park.name, resort: park.resort.rawValue, riddenAt: date.addingTimeInterval(Double(ride) * 2_400),
                                       waitMinutes: 20 + ride * 15))
            }
        }
    }
}
#endif
