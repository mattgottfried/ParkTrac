import SwiftUI

// MARK: - Location data

/// Shops that aren't on Disney's list of who gives the pass discount. The ones that are come from
/// `PlaceDiscounts.disneyShops`.
private let disneyOtherShops: [String: [String]] = [
    "EPCOT": [
        "Canada — Northwest Mercantile", "China — Yong Feng Shangdian", "France — Plume et Palette",
        "Japan — Mitsukoshi", "Morocco — Casablanca Carpets", "Norway — The Puffin's Roost"
    ],
    "Hollywood Studios": [
        "Indiana Jones Adventure Outpost", "Dok-Ondar's Den of Antiquities", "The Creature Stall", "Elias & Co."
    ],
    "Animal Kingdom": ["Bhaktapur Market", "Pongu Pongu (merchandise only)"],
    "Disney Springs": [
        "Disney Style", "Basin White", "Curl by Sammy Duvall", "Splitsville (merchandise)", "Twenty Eight & Main"
    ],
    "Grand Floridian Resort": ["Summer Lace", "Boulangerie Patisserie"],
    "Polynesian Village Resort": ["Trader Jack's"],
    "BoardWalk": ["Screen Door General Store"],
    "Caribbean Beach Resort": ["Calypso Trading Post"],
]

private let disneyMerchLocations: [String: [String]] = PlaceDiscounts.disneyShops
    .mapValues { $0.values.flatMap { $0 } }
    .merging(disneyOtherShops) { $0 + $1 }
    .mapValues { $0.sorted() }

private let universalMerchLocations: [String: [String]] = [
    "Universal Studios Florida": [
        "Universal Studios Store", "Universal Studios Gear", "Minion Mart",
        "Super Silly Stuff", "ET's Toy Closet", "Hello Kitty",
        "Weasleys' Wizard Wheezes", "Magical Menagerie",
        "The Simpsons store", "Revenge of the Mummy gift shop"
    ],
    "Islands of Adventure": [
        "Islands of Adventure Trading Company", "Marvel Alterniverse Store",
        "Jurassic Outfitters", "Dervish and Banges (IOA)", "Filch's Emporium",
        "Skull Kingdom", "Cats, Hats & Things", "Mulberry Street Store"
    ],
    "Epic Universe": [
        "Epic Universe main shops", "Ministry of Magic gift shop",
        "Nintendo gift shop", "How to Train Your Dragon gift shop",
        "Universal Monsters gift shop", "Celestial Park shops",
        // Universal's own list, Jan 1, 2027. The general names above are on older purchases.
        "1-UP Factory", "Cosme Acajor Baguettes Magique", "Funky's Fly 'n' Buy", "Hiccup's Work Shop",
        "How to Treat Your Dragon", "K. Rammelle", "Lens Flare", "Les Galeries Mirifiques", "Mario Motors",
        "Moonship Chocolates & Celestial Sweets", "Nintendo Super Star Store", "North Star Wintry Wonders",
        "Other Worlds Mercantile", "Pretorius' Scientific Oddities", "Sensorium Emporium", "Shop-in-Shop",
        "The Guild of Mystics", "The Manor Storehouse", "Toothless' Treasures", "Tour en Floo", "Viking Traders"
    ],
    "CityWalk": [
        "Universal Studios Store at CityWalk", "Fossil",
        "Endangered Species Store", "Hart & Huntington Tattoo"
    ],
    "Portofino Bay Hotel": ["Portofino Bay shops"],
    "Hard Rock Hotel": ["Hard Rock Hotel gift shop"],
    "Royal Pacific Resort": ["Royal Pacific gift shop"],
    "Sapphire Falls Resort": ["Sapphire Falls gift shop"],
    "Cabana Bay Beach Resort": ["Cabana Bay gift shop"],
]

/// From seaworld.com's shopping page and OpenStreetMap (Dec 2026). Aquatica and Discovery Cove
/// have no published shop list, so those just set the park.
private let seaworldMerchLocations: [String: [String]] = [
    "SeaWorld Orlando": [
        "Build-A-Bear Workshop", "Coconut Bay Traders", "Exit Gifts", "Expedition Odyssey Gifts",
        "Fins Gifts", "Flamingo Pointe", "Glacial Collections", "Glacial Supply",
        "Golden Seahorse Gifts", "Guy Harvey", "High Surf", "Hooper's Store", "Kraken Gifts",
        "Oyster's Secret", "Reef's Treasures", "SeaWorld Rescue Store", "SeaWorld Store",
        "Simply Shamu", "Simply Southern", "Trek Treasures", "Under the Sun", "Whitewater Supply"
    ],
    "Aquatica Orlando": [],
    "Discovery Cove Orlando": [],
]

/// Every listed place by category, for pickers and recents outside this file.
enum PlaceDirectory {
    static func shops(resort: String) -> [String: [String]] {
        switch ParkGroup(rawValue: resort) {
        case .disney:    return disneyMerchLocations
        case .universal: return universalMerchLocations
        case .seaworld:  return seaworldMerchLocations
        case nil:        return [:]
        }
    }
}

// MARK: - Picker view

struct LocationPickerView: View {
    let resort: String
    let category: String
    @Binding var selectedPark: String
    @Binding var selectedLocation: String
    @Binding var isAPEligible: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var drillPark: String? = nil
    @State private var searchText = ""

    private var isDisney: Bool { resort == ParkGroup.disney.rawValue }
    private var isSeaWorld: Bool { resort == ParkGroup.seaworld.rawValue }
    private var merchLocations: [String: [String]] {
        isDisney ? disneyMerchLocations : isSeaWorld ? seaworldMerchLocations : universalMerchLocations
    }

    // MARK: Parks

    private var parks: [String] {
        if category == "Food" {
            let restaurants = allFoodPlaces.filter { $0.resort == resort }
            return Array(Set(restaurants.map(\.park))).sorted()
        } else if isSeaWorld {   // same three for shops and everything else
            return ["SeaWorld Orlando", "Aquatica Orlando", "Discovery Cove Orlando"]
        } else if category == "Merchandise" {
            return Array(merchLocations.keys).sorted()
        } else {
            // Generic park list
            return isDisney
                ? ["Magic Kingdom", "EPCOT", "Hollywood Studios", "Animal Kingdom",
                   "Disney Springs", "Resort Hotels", "BoardWalk"]
                : ["Universal Studios Florida", "Islands of Adventure", "Epic Universe",
                   "CityWalk", "Resort Hotels"]
        }
    }

    // MARK: Locations for a park

    private func locations(for park: String) -> [String] {
        if category == "Food" {
            let base = allFoodPlaces
                .filter { $0.resort == resort && $0.park == park }
                .map(\.name)
                .sorted()
            return ["Outdoor Cart / Quick Grab"] + base
        } else if category == "Merchandise" {
            return merchLocations[park] ?? []
        } else {
            return []
        }
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            Group {
                if let park = drillPark {
                    locationList(for: park)
                } else {
                    parkList
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if drillPark != nil {
                        Button("Back") { drillPark = nil }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
    }

    private var parkList: some View {
        List(parks, id: \.self) { park in
            Button {
                if !locations(for: park).isEmpty {
                    drillPark = park
                } else {
                    // No list of places to pick from: just set the park and close
                    selectedPark = park
                    selectedLocation = park
                    dismiss()
                }
            } label: {
                HStack {
                    Text(park)
                        .foregroundStyle(.primary)
                    Spacer()
                    if !locations(for: park).isEmpty {
                        Image(systemName: "chevron.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Select Park")
        .searchable(text: $searchText, prompt: "Search")
    }

    private func locationList(for park: String) -> some View {
        let locs = locations(for: park)
            .filter { searchText.isEmpty || $0.localizedCaseInsensitiveContains(searchText) }

        return List(locs, id: \.self) { loc in
            let eligible = isEligible(location: loc, park: park)
            Button {
                selectedPark = park
                selectedLocation = loc
                isAPEligible = eligible ?? false
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(loc).foregroundStyle(.primary)
                        if category == "Food", let cat = diningCategory(for: loc) {
                            Text(cat)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if eligible == true {
                        Label("AP eligible", systemImage: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else {
                        Text(eligible == nil ? "Not on the discount list" : "Not eligible")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(park)
        .searchable(text: $searchText, prompt: "Search \(park)")
    }

    private func isEligible(location: String, park: String) -> Bool? {
        DiscountRules.isEligible(location: location, park: park, category: category, resort: resort)
    }

    private func diningCategory(for name: String) -> String? {
        allFoodPlaces.first(where: { $0.name == name })?.category
    }
}
