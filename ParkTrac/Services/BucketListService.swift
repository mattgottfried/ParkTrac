import Foundation
import OSLog
import SwiftData

actor BucketListService {
    static let shared = BucketListService()

    /// Restaurants that have permanently closed in real life (Sept 2026), keyed "name|park".
    /// `markClosedRestaurants` sets `isClosed` on any existing row rather than deleting it, so a
    /// guest's rating/notes/photos on a since-closed restaurant are never lost — the row just
    /// shows a CLOSED banner. New installs don't get these seeded at all (removed from
    /// `allSeedRestaurants`), so this only ever affects installs that had them already.
    static let closedRestaurantKeys: Set<String> = [
        "Wolfgang Puck Bar & Grill|Disney Springs",
        "Thunder Falls Terrace|Islands of Adventure",
        // Hot Dog Hall of Fame® closed and was replaced by a different restaurant (Fat One's
        // Hot Dogs & Italian Ice) in the same spot — not a rename, so the old one is marked
        // closed rather than renamed, and Fat One's is seeded separately.
        "Hot Dog Hall of Fame®|CityWalk",
    ]

    // Each step below throws when the list can't be read or saved. A failed read must never look like
    // an empty list, or every restaurant would be added a second time (on every synced device).

    // Seeds restaurants and hotels into SwiftData on first launch.
    // Skips entries that already exist (matched by name + park).
    @MainActor
    func seedIfNeeded(context: ModelContext) async {
        // Launch speed: these walk every restaurant/hotel/character row on the main thread, so
        // only run them when the bundled seed lists (or the closed list) changed since last time.
        let signature = Self.seedSignature()
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.seedSignatureKey) != signature else { return }
        do {
            try await markClosedRestaurants(context: context)
            try await seedRestaurants(context: context)
            try await seedHotels(context: context)
            try await seedCharacters(context: context)
            // Not in a temporary store: the real one still needs seeding next launch
            guard PersistenceController.storageMode != .inMemory else { return }
            defaults.set(signature, forKey: Self.seedSignatureKey)
        } catch {
            // The signature stays as it was, so the next launch tries again. Each step adds only
            // what's missing, so nothing is added twice.
            Logger.storage.error("Bucket list seeding stopped: \(RecordSaving.describe(error), privacy: .public)")
        }
    }

    static let seedSignatureKey = "bucketSeedSignature"

    /// A stable fingerprint (FNV-1a — not `hashValue`, which changes every launch) of every
    /// seeded name and the closed list, so a renamed, added or closed entry reseeds.
    static func seedSignature() -> String {
        var parts: [String] = []
        parts += allSeedRestaurants.map { "r:\($0.name)|\($0.park)" }
        parts += allSeedHotels.map { "h:\($0.name)" }
        parts += allCharacterAppearances.map { "c:\($0.character)|\($0.park)" }
        parts += closedRestaurantKeys.sorted().map { "x:\($0)" }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in parts.joined(separator: "\n").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "\(parts.count)-\(String(hash, radix: 16))"
    }

    @MainActor
    func markClosedRestaurants(context: ModelContext) async throws {
        let existing = try context.fetch(FetchDescriptor<BucketRestaurant>())
        for restaurant in existing {
            let key = "\(restaurant.name)|\(restaurant.park)"
            if Self.closedRestaurantKeys.contains(key), !restaurant.isClosed {
                restaurant.isClosed = true
            }
        }
        try RecordSaving.save(context)
    }

    @MainActor
    func seedRestaurants(context: ModelContext) async throws {
        let existing = try context.fetch(FetchDescriptor<BucketRestaurant>())
        let existingKeys = Set(existing.map { "\($0.name)|\($0.park)" })

        var missing: [BucketRestaurant] = []
        for seed in allSeedRestaurants {
            let key = "\(seed.name)|\(seed.park)"
            guard !existingKeys.contains(key) else { continue }
            // Catalog only. SeedData's isVisited / ratings are Matt & Heather's personal
            // history, kept in the file for reference — never import them, or every new
            // install (any Apple ID) would start with their visits and stats.
            let restaurant = BucketRestaurant(
                name: seed.name,
                park: seed.park,
                resort: seed.resort,
                category: seed.category
            )
            missing.append(restaurant)
        }

        if !missing.isEmpty { try context.insertAndSave(missing) }
    }

    @MainActor
    func seedHotels(context: ModelContext) async throws {
        let existing = try context.fetch(FetchDescriptor<HotelStay>())
        let existingNames = Set(existing.map(\.hotelName))

        var missing: [HotelStay] = []
        for seed in allSeedHotels {
            guard !existingNames.contains(seed.name) else { continue }
            let hotel = HotelStay(
                hotelName: seed.name,
                resort: seed.resort,
                tier: seed.tier
            )
            missing.append(hotel)
        }

        if !missing.isEmpty { try context.insertAndSave(missing) }
    }

    @MainActor
    func seedCharacters(context: ModelContext) async throws {
        let existing = try context.fetch(FetchDescriptor<CharacterMeet>())
        let existingKeys = Set(existing.map { "\($0.character)|\($0.park)" })

        var missing: [CharacterMeet] = []
        for seed in allCharacterAppearances {
            let key = "\(seed.character)|\(seed.park)"
            guard !existingKeys.contains(key) else { continue }
            let meet = CharacterMeet(character: seed.character, park: seed.park, resort: seed.resort, location: seed.location)
            missing.append(meet)
        }

        if !missing.isEmpty { try context.insertAndSave(missing) }
    }

    // Attempts to fetch additional restaurants from ThemeParks.wiki API
    // and merge them in alongside the seed data.
    @MainActor
    func fetchAndMergeAPIRestaurants(parkId: String, parkName: String, resort: String, context: ModelContext) async {
        guard let entries = try? await ParkAPIService.shared.fetchAttractionChildren(parkId: parkId) else { return }
        let diningEntries = entries.filter { $0.entityType == "RESTAURANT" || $0.entityType == "DINING" }

        guard let existing = try? context.fetch(FetchDescriptor<BucketRestaurant>()) else { return }
        let existingKeys = Set(existing.map { "\($0.name)|\($0.park)" })

        var missing: [BucketRestaurant] = []
        for entry in diningEntries {
            let key = "\(entry.name)|\(parkName)"
            guard !existingKeys.contains(key) else { continue }
            let restaurant = BucketRestaurant(
                name: entry.name,
                park: parkName,
                resort: resort,
                category: "Quick Service",
                isFromAPI: true
            )
            missing.append(restaurant)
        }

        do {
            if !missing.isEmpty { try context.insertAndSave(missing) }
        } catch {
            Logger.storage.error("Restaurants from the API weren't saved: \(RecordSaving.describe(error), privacy: .public)")
        }
    }
}
