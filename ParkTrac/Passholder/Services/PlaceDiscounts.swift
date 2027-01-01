import Foundation

/// What a pass gets at one place, from the parks' own lists of who takes part.
struct PlaceDiscount: Equatable {
    /// Whole percents: one for every pass or, at Universal, Platinum, Gold, Silver and Bronze
    let percents: [Int]
    /// What it leaves out, in a few words
    var limit = ""
    /// nil = all day
    var hours: Hours? = nil

    struct Hours: Equatable {
        let label: String
        /// Hours of the day in Orlando, `to` not included
        let from: Int
        let to: Int
        var weekdaysOnly = false

        static let lunch = Hours(label: "at lunch", from: 0, to: 16)
        static let dinner = Hours(label: "at dinner", from: 16, to: 24)
        static let weekdayLunch = Hours(label: "on weekdays from 11 AM to 3 PM", from: 11, to: 15, weekdaysOnly: true)

        func contains(_ date: Date) -> Bool {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = ParkGroup.disney.timeZone
            let hour = calendar.component(.hour, from: date)
            return hour >= from && hour < to && !(weekdaysOnly && calendar.isDateInWeekend(date))
        }
    }

    var isGiven: Bool { percents.contains { $0 > 0 } }

    /// 0…1 for this pass
    func rate(tierRaw: String) -> Decimal {
        guard percents.count == 4 else { return Decimal(percents.first ?? 0) / 100 }
        guard let tier = UniversalPassTier(rawValue: tierRaw) else { return 0 }
        switch tier {
        case .premier:        return Decimal(percents[0]) / 100
        case .preferred:      return Decimal(percents[1]) / 100
        case .power, .select: return Decimal(percents[2]) / 100   // the retired Select isn't listed
        case .seasonal:       return Decimal(percents[3]) / 100
        case .none:           return 0
        }
    }
}

/// Place by place, read on `checked` from disneyworld.disney.go.com's Dining and Merchandise
/// Discounts pages (107 restaurants, 151 shops) and universalorlando.com's 2027 pass benefits.
/// SeaWorld publishes rates but no list of places. Read those pages again before changing a rate.
enum PlaceDiscounts {
    static let checked = "January 1, 2027"

    /// nil = the parks' lists don't settle it, so nothing should be promised.
    static func find(location: String, park: String, category: String, resort: ParkGroup) -> PlaceDiscount? {
        guard !location.isEmpty else { return nil }
        let isFood = category == SpendCategory.food
        guard isFood || category == SpendCategory.merchandise else { return nil }
        switch resort {
        case .disney:    return isFood ? disneyFood(location, park: park) : disneyShop(location)
        case .universal: return universal(location, park: park, isFood: isFood)
        case .seaworld:  return seaworldOutsideBrands.contains(key(location)) ? PlaceDiscount(percents: [0]) : nil
        }
    }

    // MARK: Disney

    private static func disneyFood(_ location: String, park: String) -> PlaceDiscount? {
        if location == DiscountRules.outdoorCart { return PlaceDiscount(percents: [0]) }
        let name = key(location)
        if let special = disneyDiningSpecials[name] { return special }
        if disneyDiningKeys.contains(name) { return PlaceDiscount(percents: [10]) }
        // Every restaurant that takes part is on Disney's list, so one that isn't gives nothing.
        // Places other companies run may have an offer of their own.
        guard let seed = seed(name, park: park, resort: .disney) else { return nil }
        let isOutside = disneyOutsideHotels.contains(seed.park) || disneyOutsideDining.contains(name)
        return isOutside ? nil : PlaceDiscount(percents: [0])
    }

    private static func disneyShop(_ location: String) -> PlaceDiscount? {
        location == DiscountRules.outdoorCart ? PlaceDiscount(percents: [0]) : disneyShopRates[key(location)]
    }

    /// With limits, or another percentage than 10
    private static let disneyDiningSpecials: [String: PlaceDiscount] = {
        let list: [(String, PlaceDiscount)] = [
            ("Blaze Fast-Fire'd Pizza", PlaceDiscount(percents: [10], hours: .lunch)),
            ("Chefs de France", PlaceDiscount(percents: [10], hours: .init(label: "before 3 PM", from: 0, to: 15))),
            ("Cookes of Dublin", PlaceDiscount(percents: [10], hours: .weekdayLunch)),
            ("eet by Maneet Chauhan", PlaceDiscount(percents: [10], hours: .init(label: "from 11 AM to 5 PM", from: 11, to: 17))),
            ("Hoop-Dee-Doo Musical Revue", PlaceDiscount(percents: [10], limit: "on the regular show price")),
            ("Joffrey's Coffee & Tea Company", PlaceDiscount(percents: [20])),
            ("La Crêperie de Paris", PlaceDiscount(percents: [10], limit: "table service only", hours: .init(label: "after 3 PM", from: 15, to: 24))),
            ("Maya Grill", PlaceDiscount(percents: [10], hours: .dinner)),
            ("Morimoto Asia", PlaceDiscount(percents: [10], limit: "not at the sushi bar", hours: .lunch)),
            ("Raglan Road Irish Pub and Restaurant", PlaceDiscount(percents: [10], hours: .weekdayLunch)),
            ("Rainforest Cafe", PlaceDiscount(percents: [10], limit: "entrées only")),
            ("Shiki-Sai: Sushi Izakaya", PlaceDiscount(percents: [10], hours: .lunch)),
            ("Space 220", PlaceDiscount(percents: [10], hours: .lunch)),
            ("Summer House on the Lake", PlaceDiscount(percents: [10], limit: "drinks too, for you and one guest")),
            ("T-REX", PlaceDiscount(percents: [10], limit: "entrées only")),
            ("Teppan Edo", PlaceDiscount(percents: [10], hours: .lunch)),
            ("Wine Bar George", PlaceDiscount(percents: [10], hours: .lunch)),
            ("Yak & Yeti Restaurant", PlaceDiscount(percents: [10], limit: "entrées only")),
        ]
        return Dictionary(uniqueKeysWithValues: list.map { (key($0.0), $0.1) })
    }()

    private static let disneyDiningKeys = Set(disneyDining.map(key))
    /// 10% all day, not on alcohol, tax or tips
    private static let disneyDining: [String] = [
        "1900 Park Fare", "50's Prime Time Café", "Akershus Royal Banquet Hall", "Ale & Compass Restaurant",
        "Be Our Guest Restaurant", "Beaches & Cream Soda Shop", "Biergarten Restaurant",
        "Boatwright's Dining Hall", "Boma - Flavors of Africa", "California Grill", "Cape May Cafe",
        "Chef Art Smith's Homecomin'", "Chef Mickey's", "Chicken Guy!", "Cinderella's Royal Table",
        "City Works Eatery & Pour House", "Coral Reef Restaurant", "Cítricos", "Earl of Sandwich",
        "Enzo's Hideaway", "Erin McKenna's Bakery NYC", "Everglazed Donuts & Cold Brew", "Flying Fish",
        "Frontera Cocina", "Garden Grill Restaurant", "Ghirardelli Soda Fountain & Chocolate Shop",
        "Grand Floridian Cafe", "Hollywood & Vine", "House of Blues Restaurant & Bar", "Häagen-Dazs",
        "Jaleo by José Andrés", "Jiko - The Cooking Place", "Jungle Navigation Co. LTD Skipper Canteen",
        "Kona Cafe", "La Hacienda de San Angel", "Le Cellier Steakhouse", "Liberty Tree Tavern",
        "Maria & Enzo's Ristorante", "Morimoto Asia Street Food", "Narcoossee's", "Nine Dragons Restaurant",
        "Ohana", "Olivia's Cafe", "Paddlefish", "Paradiso 37, Taste of the Americas", "Pizza Ponte",
        "Planet Hollywood", "Rix Sports Bar & Grill", "Rose & Crown Dining Room", "Roundup Rodeo BBQ",
        "Salt & Straw", "San Angel Inn Restaurante", "Sanaa", "Sci-Fi Dine-In Theater Restaurant",
        "Sebastian's Bistro", "Spice Road Table", "Splitsville Dining Room", "Steakhouse 71", "STK Steakhouse",
        "Story Book Dining at Artist Point with Snow White", "Terralina Crafted Italian",
        "The Basket at Wine Bar George", "The BOATHOUSE", "The Crystal Palace", "The Edison",
        "The Hollywood Brown Derby", "The Plaza Restaurant", "The Polite Pig", "The Turf Club Bar and Grill",
        "Three Bridges Bar and Grill at Villa del Lago", "Tiffins Restaurant",
        "Toledo - Tapas, Steak & Seafood", "Tony's Town Square Restaurant",
        "Topolino's Terrace - Flavors of the Riviera", "Trattoria al Forno", "Tusker House Restaurant",
        "Tutto Gusto Wine Cellar", "Tutto Italia Ristorante", "Via Napoli Ristorante e Pizzeria",
        "Vivoli il Gelato", "Wetzel's Pretzels Kiosk at Disney Springs Marketplace",
        "Wetzel's Pretzels Kiosk at Disney Springs West Side", "Whispering Canyon Café",
        "Yachtsman Steakhouse", "YeSake Kiosk"
    ]

    private static let disneyOutsideHotels: Set<String> = ["Swan Hotel", "Walt Disney World Swan", "Dolphin Hotel", "Swan Reserve", "Four Seasons Orlando"]
    private static let disneyOutsideDining = Set(["B.B. Wolf's Sausage Co.", "D-Luxe Burger", "Pepe by José Andrés", "The Daily Poutine"].map(key))

    private static let disneyShopRates: [String: PlaceDiscount] = {
        var rates: [String: PlaceDiscount] = [:]
        for (percent, names) in disneyShops.values.flatMap({ $0 }) {
            for name in names { rates[key(name)] = PlaceDiscount(percents: [percent]) }
        }
        for name in disneyNoDiscountShops { rates[key(name)] = PlaceDiscount(percents: [0]) }
        // Names the app used before
        rates[key("MouseGear")] = rates[key("Creations Shop")]
        rates[key("Rainforest Cafe Gift Shop")] = rates[key("Rainforest Cafe Retail Village")]
        return rates
    }()

    /// The merchandise page names these as not taking part
    private static let disneyNoDiscountShops = [
        "Yong Feng Shangdian", "Mitsukoshi", "Casablanca Carpets", "Basin White", "Curl by Sammy Duvall", "Splitsville (merchandise)",
    ]

    /// Park → percent → shops, on select regular-price items
    static let disneyShops: [String: [Int: [String]]] = [
        "Magic Kingdom": [
            20: [
                "Big Top Souvenirs", "Bonjour! Village Gifts", "Box Office Gifts", "Curtain Call Collectibles",
                "Emporium", "Fantasy Faire", "Frontier Trading Post", "Hundred Acre Goods",
                "Main Street Confectionery", "Memento Mori", "Plaza del Sol Caribe Bazaar", "Sir Mickey's",
                "Star Traders", "Store Command", "Tomorrowland Launch Depot", "Uptown Jewelers",
                "Ursa's Major Minor Mart", "Ye Olde Christmas Shoppe"
            ],
            10: [
                "La Princesa de Cristal"
            ],
        ],
        "EPCOT": [
            20: [
                "Art of Disney", "Creations Shop", "Der Teddybär", "Disney Traders", "El Ranchito del Norte",
                "Gateway Gifts", "Il Bel Cristallo", "ImageWorks", "Karamell-Küche", "La Bottega Italiana",
                "La Tienda Encantada", "Mission: SPACE Cargo Bay", "Pin Traders - Camera Center",
                "Plaza de los Amigos", "Port of Entry", "SeaBase Gift Shop", "Test Track Gear Shop",
                "The Fjording", "The Tea Caddy", "Trading Post", "Village Traders", "World Traveler"
            ],
            10: [
                "Glaskunst", "La Princesa de Cristal", "The Crown & Crest"
            ],
        ],
        "Hollywood Studios": [
            20: [
                "Beverly Sunset Boutique", "Celebrity 5 & 10", "Crossroads of the World",
                "Frozen Fractal Gifts", "In Character", "Keystone Clothiers", "Legends of Hollywood",
                "Mickey's of Hollywood", "Once Upon a Time", "Rock Around the Shop", "Studio Store",
                "Tatooine Traders", "Tower Hotel Gifts"
            ],
        ],
        "Animal Kingdom": [
            20: [
                "Africa Hub Cart", "Colors of Mo'ara", "Discovery Trading Company", "Garden Gate Gifts",
                "Island Mercantile", "Kilimanjaro Safaris Cart", "Mariya's Souvenirs", "Mombasa Marketplace",
                "Riverside Depot", "Serka Zong Bazaar", "Windtraders", "Ziwani Traders", "Zuri's Sweets Shop"
            ],
        ],
        "Disney Springs": [
            20: [
                "Disney Ever After", "Disney's Candy Cauldron", "Disney's Days of Christmas",
                "Disney's Pin Traders", "Disney's Wonderful World of Memories",
                "Edward Beiner Purveyor of Fine Eyewear", "Goofy's Candy Company", "JOHNNY WAS",
                "Lilly Pulitzer", "M&M'S", "Marketplace Co-Op", "Once Upon a Toy",
                "Star Wars Galactic Outpost", "The Art of Disney", "Tren-D", "World of Disney"
            ],
            15: [
                "Dino-Store at T-REX", "Jo Malone London", "Kendra Scott", "Levi's", "MAC Cosmetics",
                "Rainforest Cafe Retail Village", "Sperry", "Superdry", "Vera Bradley"
            ],
            10: [
                "ALOHA Collection", "Basin", "Bowes Signature Candles", "Chapel Hats", "Coca-Cola Store",
                "Cole Haan", "Columbia Sportswear", "Corkcicle", "Crystal Arts by Arribas Brothers",
                "Havaianas", "House of Blues Gear Shop", "Just Fun Socks", "Kate Spade New York",
                "L'Occitane en Provence", "Little Words Project", "Lovepop", "Orlando Harley-Davidson",
                "Pandora Jewelry", "Ron Jon Surf Shop", "Savannah Bee Company", "Shop for Ireland", "Stance",
                "Sugarboo & Co.", "Sunglass Hut", "The Art Corner by Artistic Talent Group", "The LEGO Store",
                "The Spice & Tea Exchange", "Tommy Bahama", "UNDER ARMOUR BRAND HOUSE", "UNOde50"
            ],
        ],
        "All-Star Movies Resort": [20: ["Donald's Double Feature"]],
        "All-Star Music Resort": [20: ["Maestro Mickey's"]],
        "All-Star Sports Resort": [20: ["Sport Goofy Gifts and Sundries"]],
        "Animal Kingdom Lodge": [20: ["Johari Treasures", "Zawadi Marketplace"]],
        "Beach Club Resort": [20: ["Beach Club Marketplace"]],
        "Blizzard Beach": [20: ["Beach Haus"]],
        "Contemporary Resort": [20: ["Bayview Gifts"]],
        "Coronado Springs": [20: ["Panchito's Gifts and Sundries"]],
        "ESPN Wide World of Sports": [20: ["Stadium Clubhouse"]],
        "Fort Wilderness": [20: ["Meadow Trading Post", "Settlement Trading Post"]],
        "Grand Floridian Resort": [20: ["Curiouser Clothiers", "M. Mouse Mercantile", "Sandy Cove Gifts and Sundries"]],
        "Old Key West Resort": [20: ["Conch Flats General Store"]],
        "Polynesian Village Resort": [20: ["BouTiki", "Moana Mercantile"]],
        "Pop Century Resort": [20: ["Everything POP Shopping & Dining"]],
        "Port Orleans French Quarter": [20: ["Jackson Square Gifts & Desires"]],
        "Port Orleans Riverside": [20: ["Fulton's General Store"]],
        "Saratoga Springs Resort": [20: ["The Artist's Palette"]],
        "Typhoon Lagoon": [20: ["Singapore Sal's"]],
        "Wilderness Lodge": [20: ["Wilderness Lodge Mercantile"]],
    ]

    // MARK: Universal

    /// In the parks every Universal-run place and cart takes part. At CityWalk and the hotels it's
    /// only the places on the list. Silver gets nothing at CityWalk while Bronze does.
    private static func universal(_ location: String, park: String, isFood: Bool) -> PlaceDiscount? {
        let name = key(location)
        if isFood, name == key("Hard Rock Cafe® Orlando") { return PlaceDiscount(percents: [0]) }   // only its shop
        if universalTenPercent.contains(name) { return PlaceDiscount(percents: [10, 10, 0, 10]) }
        if universalUnlisted.contains(name) { return nil }
        let isCart = location == DiscountRules.outdoorCart
        // Where the place is, which isn't always the park the purchase is filed under
        let home = isFood ? seed(name, park: park, resort: .universal)?.park
            : PlaceDirectory.shops(resort: ParkGroup.universal.rawValue).first { $0.value.contains(location) }?.key
        switch home ?? park {
        case "Universal Studios Florida", "Islands of Adventure", "Epic Universe", "Volcano Bay":
            return PlaceDiscount(percents: [15, 10, 0, 0])
        case "CityWalk":
            return isCart || home != nil || (isFood && cityWalkCounters.contains(name)) ? PlaceDiscount(percents: [15, 10, 0, 10]) : nil
        case "":
            return isCart ? PlaceDiscount(percents: [15, 10, 0, 0]) : nil
        default:
            guard home != nil else { return nil }
            return PlaceDiscount(percents: isFood ? [10, 10, 10, 10] : [15, 10, 0, 0])
        }
    }

    private static let universalTenPercent = Set(["Bubba Gump Shrimp Co.™ Restaurant & Market", "Hart & Huntington Tattoo"].map(key))
    private static let cityWalkCounters = Set([
        "Auntie Anne's", "Cinnabon", "Cold Stone Creamery", "Five Guys", "Menchie's", "Moe's Southwest Grill", "Panda Express", "Starbucks", "Voodoo Doughnut",
    ].map(key))
    /// Not on the 2027 list for their hotel or CityWalk
    private static let universalUnlisted = Set([
        "Bice Ristorante", "Bula Bar & Grille", "Drhum Club Kantine", "Jake's American Bar", "Mama Della's Ristorante", "Sal's Market Deli",
        "Splendido Bar & Grill™", "The Palm", "Wine Riffs", "Fossil", "Quiet Flight", "Endangered Species Store", "Hard Rock Hotel gift shop",
    ].map(key))

    // MARK: SeaWorld

    private static let seaworldOutsideBrands = Set(["Chick-fil-A", "Rita's Italian Ice", "Build-A-Bear Workshop"].map(key))

    // MARK: Names

    /// "Canada — Northwest Mercantile", "The LEGO® Store" → "northwestmercantile", "legostore"
    static func key(_ name: String) -> String {
        let plain = (name.components(separatedBy: " — ").last ?? name)
            .replacingOccurrences(of: "&", with: " and ")
            .filter { !"™®'’".contains($0) }
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        var words = plain.split { !$0.isLetter && !$0.isNumber }
        if words.count > 1, words.first == "the" { words.removeFirst() }
        return words.joined()
    }

    /// The Bucket List's entry for a restaurant. The park settles two with one name.
    private static func seed(_ name: String, park: String, resort: ParkGroup) -> SeedRestaurant? {
        let matches = seeds[resort.rawValue]?[name] ?? []
        return matches.first { $0.park == park } ?? matches.first
    }

    private static let seeds: [String: [String: [SeedRestaurant]]] = Dictionary(grouping: allSeedRestaurants, by: \.resort)
        .mapValues { Dictionary(grouping: $0) { key($0.name) } }
}
