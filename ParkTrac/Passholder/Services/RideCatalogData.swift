import Foundation

// Every ride's facts, one entry per ride, from the parks' own listings (checked 2 Jan 2027).
//
// - The first text is the ride's permanent ThrillTrack ID. It's never shown and never changes:
//   counts, Must-Dos, wait history and badges are matched with it (see RideCatalog.swift).
// - A new name, holiday version or new theme of the same ride: put the old name in `also`, and add
//   the live feed's new id to `ids` (keep the old one). A different ride in the same spot gets an
//   entry of its own, and the old one is marked `.closedForGood`.
// - Heights are inches: the least to ride at all, `alone` the least to ride without a companion,
//   `max` the most. Only the park's own page counts as confirmed; otherwise `.notConfirmed`.
// - Leave out `indoors` and `single` (single rider line) when the park doesn't say.
// - The thrill level is ThrillTrack's own rating, based on the park's words: "Slow Rides", "Kid
//   Friendly" = family; "Small Drops", "Family Thrill" = moderate; "Thrill", "Big Drops" =
//   thrilling; "Extreme", "Maximum Thrills" and the biggest coasters = extreme.

enum RideCatalogData {
    static let all: [CatalogRide] = [
        (magicKingdom, ParkGroup.disney, "Magic Kingdom"),
        (epcot, ParkGroup.disney, "EPCOT"),
        (hollywoodStudios, ParkGroup.disney, "Disney's Hollywood Studios"),
        (animalKingdom, ParkGroup.disney, "Disney's Animal Kingdom"),
        (typhoonLagoon, ParkGroup.disney, "Disney's Typhoon Lagoon"),
        (blizzardBeach, ParkGroup.disney, "Disney's Blizzard Beach"),
        (universalStudios, ParkGroup.universal, "Universal Studios Florida"),
        (islandsOfAdventure, ParkGroup.universal, "Universal Islands of Adventure"),
        (epicUniverse, ParkGroup.universal, "Universal Epic Universe"),
        (volcanoBay, ParkGroup.universal, "Universal Volcano Bay"),
        (seaWorld, ParkGroup.seaworld, "SeaWorld Orlando"),
        (aquatica, ParkGroup.seaworld, "Aquatica Orlando"),
    ].flatMap { rides, resort, park in rides.map { $0.placed(in: park, at: resort) } }

    /// The coasters the Coaster Collector badge asks for. A fixed list, so a new or newly listed
    /// coaster never takes a badge away.
    static let badgeCoasters: Set<String> = [
        "mk.space-mountain", "mk.big-thunder", "mk.mine-train", "ak.everest", "mk.tron", "ep.cosmic-rewind", "hs.rock-n-roller", "hs.slinky",
        "ioa.hulk", "ioa.velocicoaster", "ioa.hagrid", "usf.mummy", "eu.stardust-racers", "eu.mine-cart", "eu.werewolf",
        "sw.mako", "sw.manta", "sw.kraken", "sw.pipeline", "sw.ice-breaker", "sw.penguin-trek",
    ]

    // MARK: Magic Kingdom

    private static let magicKingdom: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("mk.railroad", "Walt Disney World Railroad", .noMinimum, .transport, .family, indoors: false, single: false, senses: [.loud, .dark],
            ids: ["06c599f9-1ddf-4d47-9157-a992acafc96b", "e40ac396-cbac-43f4-8752-764ed60ccceb", "e39b831b-7731-49bb-815b-289b4f49a9fd"],
            also: ["Walt Disney World Railroad - Main Street, U.S.A.", "Walt Disney World Railroad - Fantasyland", "Walt Disney World Railroad - Frontierland"]),
        // Disney's listing, Jan 2027
        .init("mk.main-street-vehicles", "Main Street Vehicles", .noMinimum, .transport, .family, indoors: false, single: false,
            ids: ["888fb4a4-7adf-47a1-8ba2-c258cc64fd75"]),
        // Disney's listing, Jan 2027
        .init("mk.jungle-cruise", "Jungle Cruise", .noMinimum, .water, .family, pass: true, indoors: false, single: false, senses: [.loud, .dark],
            ids: ["796b0a25-c51e-456e-9bb8-50a324e301b3"],
            also: ["Jingle Cruise"]),
        // Disney's listing, Jan 2027
        .init("mk.magic-carpets", "The Magic Carpets of Aladdin", .noMinimum, .spinner, .family, pass: true, indoors: false, single: false,
            ids: ["96455de6-f4f1-403c-9391-bf8396979149"],
            also: ["Magic Carpets of Aladdin"]),
        // Disney's listing, Jan 2027
        .init("mk.pirates", "Pirates of the Caribbean", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["352feb94-e52e-45eb-9c92-e4b44c6b1a9d"]),
        // Disney's listing, Jan 2027
        .init("mk.big-thunder", "Big Thunder Mountain Railroad", .minimum(38), .coaster, .moderate, pass: true, indoors: false, single: false, senses: [.loud, .suddenMoment],
            ids: ["de3309ca-97d5-4211-bffe-739fed47e92f"]),
        // Disney's listing, Jan 2027
        .init("mk.tianas", "Tiana's Bayou Adventure", .minimum(40), .water, .thrilling, pass: true, indoors: false, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["73cb9445-0695-47a3-87ce-d08ae36b5f3c"]),
        // Disney's listing, Jan 2027
        .init("mk.haunted-mansion", "Haunted Mansion", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["2551a77d-023f-4ab1-9a19-8afec0190f39"],
            also: ["The Haunted Mansion"]),
        // third-party sites, Jan 2027
        .init("mk.riverboat", "Liberty Square Riverboat", .notConfirmed, .transport, .family, indoors: false, single: false, status: .closedForGood,
            also: ["Liberty Belle", "Liberty Belle Riverboat", "Richard F. Irvine Riverboat"]),
        // Disney's listing, Jan 2027
        .init("mk.small-world", "\"it's a small world\"", .noMinimum, .water, .family, pass: true, indoors: true, single: false, senses: [.loud],
            ids: ["f5aad2d4-a419-4384-bd9a-42f86385c750"],
            also: ["it's a small world", "It's a Small World"]),
        // Disney's listing, Jan 2027
        .init("mk.barnstormer", "The Barnstormer", .minimum(35), .coaster, .family, pass: true, indoors: false, single: false, senses: [.suddenMoment],
            ids: ["924a3b2c-6b4b-49e5-99d3-e9dc3f2e8a48"],
            also: ["The Barnstormer Starring the Great Goofini", "The Barnstormer featuring Goofy as the Great Goofini"]),
        // Disney's listing, Jan 2027
        .init("mk.dumbo", "Dumbo the Flying Elephant", .noMinimum, .spinner, .family, pass: true, indoors: false, single: false,
            ids: ["890fa430-89c0-4a3f-96c9-11597888005e"]),
        // Disney's listing, Jan 2027
        .init("mk.tea-party", "Mad Tea Party", .noMinimum, .spinner, .family, pass: true, indoors: false, single: false,
            ids: ["0aae716c-af13-4439-b638-d75fb1649df3"]),
        // Disney's listing, Jan 2027
        .init("mk.winnie-the-pooh", "The Many Adventures of Winnie the Pooh", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["0d94ad60-72f0-4551-83a6-ebaecdd89737"],
            also: ["Many Adventures of Winnie the Pooh"]),
        // Disney's listing, Jan 2027
        .init("mk.peter-pan", "Peter Pan's Flight", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["86a41273-5f15-4b54-93b6-829f140e5161"]),
        // Disney's listing, Jan 2027
        .init("mk.carrousel", "Prince Charming Regal Carrousel", .noMinimum, .family, .family, indoors: false, single: false, senses: [.loud],
            ids: ["273ddb8d-e7b5-4e34-8657-1113f49262a5"],
            also: ["Prince Charming Regal Carousel"]),
        // Disney's listing, Jan 2027
        .init("mk.mine-train", "Seven Dwarfs Mine Train", .minimum(38), .coaster, .moderate, pass: true, indoors: false, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["9d4d5229-7142-44b6-b4fb-528920969a2c"]),
        // Disney's listing, Jan 2027
        .init("mk.little-mermaid", "Under the Sea - Journey of The Little Mermaid", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["3cba0cb4-e2a6-402c-93ee-c11ffcb127ef"],
            also: ["Under the Sea ~ Journey of The Little Mermaid", "Under the Sea – Journey of The Little Mermaid"]),
        // Disney's listing, Jan 2027
        .init("mk.astro-orbiter", "Astro Orbiter", .noMinimum, .spinner, .family, indoors: false, single: false, senses: [.loud],
            ids: ["d9d12438-d999-4482-894b-8955fdb20ccf"]),
        // Disney's listing, Jan 2027
        .init("mk.buzz", "Buzz Lightyear's Space Ranger Spin", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["72c7343a-f7fb-4f66-95df-c91016de7338"],
            also: ["Buzz Lightyear’s Space Ranger Spin"]),
        // Disney's listing, Jan 2027
        .init("mk.space-mountain", "Space Mountain", .minimum(44), .coaster, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["b2260923-9315-40fd-9c6b-44dd811dbe64"]),
        // Disney's listing, Jan 2027
        .init("mk.speedway", "Tomorrowland Speedway", .minimum(32), alone: 54, .family, .family, pass: true, indoors: false, single: false, senses: [.loud],
            ids: ["f163ddcd-43e1-488d-8276-2381c1db0a39"]),
        // Disney's listing, Jan 2027
        .init("mk.peoplemover", "Tomorrowland Transit Authority PeopleMover", .noMinimum, .transport, .family, indoors: false, single: false, senses: [.dark],
            ids: ["ffcfeaa2-1416-4920-a1ed-543c1a1695c4"],
            also: ["PeopleMover"]),
        // Disney's listing, Jan 2027
        .init("mk.tron", "TRON Lightcycle / Run", .minimum(48), .coaster, .thrilling, pass: true, indoors: false, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["5a43d1a7-ad53-4d25-abfe-25625f0da304"],
            also: ["TRON Lightcycle/Run"]),
        // Disney's listing, Jan 2027
        .init("mk.carousel-of-progress", "Walt Disney's Carousel of Progress", .noMinimum, .showOrLive, .family, indoors: true, single: false, senses: [.dark], status: .refurbishment,
            ids: ["8183f3f2-1b59-4b9c-b634-6a863bdf8d84"],
            also: ["Carousel of Progress"]),
        // Disney's listing, Jan 2027
        .init("mk.ridge-run-rally", "Cars Ridge Run Rally", .notConfirmed, .family, .family, status: .notOpenYet),
        // Disney's listing, Jan 2027
        .init("mk.spin-along", "Miss Fritter's Daredevil Spin-Along", .notConfirmed, .spinner, .family, status: .notOpenYet),
        // Closed in 2023 and replaced by Tiana's Bayou Adventure, a ride of its own. ThrillTrack's earlier list, no longer on Disney's site
        .init("mk.splash-mountain", "Splash Mountain", .minimum(40), .water, .moderate, indoors: false, single: false, status: .closedForGood),
    ]

    // MARK: EPCOT

    private static let epcot: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("ep.spaceship-earth", "Spaceship Earth", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.dark],
            ids: ["480fde8f-fe58-4bfb-b3ab-052a39d4db7c"]),
        // Disney's listing, Jan 2027
        .init("ep.figment", "Journey Into Imagination With Figment", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["75449e85-c410-4cef-a368-9d2ea5d52b58"],
            also: ["Journey into Imagination with Figment"]),
        // Disney's listing, Jan 2027
        .init("ep.cosmic-rewind", "Guardians of the Galaxy: Cosmic Rewind", .minimum(42), .coaster, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["e3549451-b284-453d-9c31-e3b1207abd79"]),
        // Disney's listing, Jan 2027; the Orange side needs 44 in
        .init("ep.mission-space", "Mission: SPACE", .minimum(40), note: "The Orange Mission needs 44 in (112 cm)", .simulator, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["5b6475ad-4e9a-4793-b841-501aa382c9c0"]),
        // Disney's listing, Jan 2027
        .init("ep.test-track", "Test Track", .minimum(40), .family, .moderate, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["37ae57c5-feaf-4e47-8f27-4b385be200f0"],
            also: ["Test Track Presented by General Motors", "Test Track Presented by Chevrolet"]),
        // Disney's listing, Jan 2027
        .init("ep.living-with-the-land", "Living with the Land", .noMinimum, .water, .family, pass: true, indoors: true, single: false, senses: [.loud],
            ids: ["8f353879-d6ac-4211-9352-4029efb47c18"],
            also: ["Living with the Land – Glimmering Greenhouses", "Living with the Land - Glimmering Greenhouses", "Glimmering Greenhouses"]),
        // Disney's listing, Jan 2027
        .init("ep.soarin", "Soarin' Across America", .minimum(40), .simulator, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["81b15dfd-cf6a-466f-be59-3dd65d2a2807"],
            also: ["Soarin' Around the World", "Soarin'", "Soarin' Across America — New!"]),
        // Disney's listing, Jan 2027
        .init("ep.nemo", "The Seas with Nemo & Friends", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.dark],
            ids: ["fb076275-0570-4d62-b2a9-4d6515130fa3"],
            also: ["The Seas with Nemo and Friends"]),
        // Disney's listing, Jan 2027
        .init("ep.frozen", "Frozen Ever After", .noMinimum, .water, .family, pass: true, indoors: true, single: false, senses: [.suddenMoment],
            ids: ["8d7ccdb1-a22b-4e26-8dc8-65b1938ed5f0"]),
        // Disney's listing, Jan 2027
        .init("ep.gran-fiesta", "Gran Fiesta Tour Starring The Three Caballeros", .noMinimum, .water, .family, indoors: true, single: false, senses: [.loud],
            ids: ["22f48b73-01df-460e-8969-9eb2b4ae836c"],
            also: ["Gran Fiesta Tour", "Grand Fiesta Tour Starring the Three Caballeros"]),
        // Disney's listing, Jan 2027
        .init("ep.remy", "Remy's Ratatouille Adventure", .noMinimum, .darkRide, .family, pass: true, single: true,
            ids: ["1e735ffb-4868-47f1-b2cd-2ac1156cd5f0"]),
        // Disney's listing, Jan 2027; no confirmed minimum height
        .init("ep.friendship-boats", "FriendShip Boats", .notConfirmed, .transport, .family, single: false,
            also: ["Friendship Boats", "World Showcase Friendship Boats"]),
    ]

    // MARK: Disney's Hollywood Studios

    private static let hollywoodStudios: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("hs.runaway-railway", "Mickey & Minnie's Runaway Railway", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["6e118e37-5002-408d-9d88-0b5d9cdb5d14"],
            also: ["Mickey and Minnie's Runaway Railway"]),
        // Disney's listing, Jan 2027
        .init("hs.star-tours", "Star Tours – The Adventures Continue", .minimum(40), .simulator, .moderate, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["3b290419-8ca2-44bc-a710-a6c83fca76ec"],
            also: ["Star Tours", "Star Tours - The Adventures Continue", "Star Tours: The Adventures Continue"]),
        // Disney's listing, Jan 2027
        .init("hs.rise-of-the-resistance", "Star Wars: Rise of the Resistance", .minimum(40), .darkRide, .moderate, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["1a2e70d9-50d5-4140-b69e-799e950f7d18"],
            also: ["Rise of the Resistance"]),
        // Disney's listing, Jan 2027
        .init("hs.smugglers-run", "Millennium Falcon: Smugglers Run", .minimum(38), .simulator, .moderate, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["34c4916b-989b-4ff1-a7e3-a6a846a3484f"],
            also: ["Smugglers Run", "Millennium Falcon Smugglers Run"]),
        // Disney's listing, Jan 2027
        .init("hs.swirling-saucers", "Alien Swirling Saucers", .minimum(32), .spinner, .family, pass: true, indoors: false, single: false, senses: [.loud],
            ids: ["d56506e2-6ad3-443a-8065-fea37987248d"],
            also: ["Alien Swirling Saucers: Lilypad's Jams"]),
        // Disney's listing, Jan 2027
        .init("hs.slinky", "Slinky Dog Dash", .minimum(38), .coaster, .moderate, pass: true, indoors: false, single: false, senses: [.loud, .suddenMoment],
            ids: ["399aa0a1-98e2-4d2b-b297-2b451e9665e1"]),
        // Disney's listing, Jan 2027
        .init("hs.toy-story-mania", "Toy Story Mania!", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud],
            ids: ["20b5daa8-e1ea-436f-830c-2d7d18d929b5"],
            also: ["Toy Story Mania", "Toy Story Midway Mania!"]),
        // Disney's listing, Jan 2027
        .init("hs.rock-n-roller", "Rock 'n' Roller Coaster Starring The Muppets", .minimum(48), .coaster, .extreme, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["e516f303-e82d-4fd3-8fbf-8e6ab624cf89"],
            also: ["Rock 'n' Roller Coaster Starring Aerosmith", "Rock 'n' Roller Coaster", "Rock ’n’ Roller Coaster Starring The Muppets", "Rock 'n' Roller Coaster Starring Aerosmith Presented by Firehouse Rocks"]),
        // Disney's listing, Jan 2027
        .init("hs.tower-of-terror", "The Twilight Zone Tower of Terror", .minimum(40), .darkRide, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["6f6998e8-a629-412c-b964-2cb06af8e26b"],
            also: ["Tower of Terror", "Twilight Zone Tower of Terror", "The Twilight Zone™ Tower of Terror"]),
        // A show that closed for good in 2025. ThrillTrack's earlier list, no longer on Disney's site
        .init("hs.muppet-vision", "MUPPET*VISION 3D", .notConfirmed, .showOrLive, .family, indoors: true, single: false, status: .closedForGood),
    ]

    // MARK: Disney's Animal Kingdom

    private static let animalKingdom: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("ak.flight-of-passage", "Avatar Flight of Passage", .minimum(44), .simulator, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["24cf863c-b6ba-4826-a056-0b698989cbf7"],
            also: ["Flight of Passage"]),
        // Disney's listing, Jan 2027
        .init("ak.navi-river", "Na'vi River Journey", .noMinimum, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.dark],
            ids: ["7a5af3b7-9bc1-4962-92d0-3ea9c9ce35f0"],
            also: ["Navi River Journey"]),
        // Disney's listing, Jan 2027
        .init("ak.safaris", "Kilimanjaro Safaris", .noMinimum, .family, .family, pass: true, indoors: false, single: false, senses: [.loud],
            ids: ["32e01181-9a5f-4936-8a77-0dace1de836c", "1ab682a3-c6ce-46bb-b306-0689168b8266"],
            also: ["Kilimanjaro Safaris: Twilight Tales", "Kilimanjaro Safaris: Twilight Tales — Limited Time Offering"]),
        // Disney's listing, Jan 2027
        .init("ak.wildlife-express", "Wildlife Express Train", .noMinimum, .transport, .family, indoors: false, single: false, senses: [.loud],
            ids: ["4f391f0e-52be-4f9d-99d6-b3ae0373b43c"],
            also: ["Wildlife Express"]),
        // Disney's listing, Jan 2027
        .init("ak.kali", "Kali River Rapids", .minimum(38), .water, .moderate, pass: true, indoors: false, single: false,
            ids: ["d58d9262-ec95-4161-80a0-07ca43b2f5f3"]),
        // Disney's listing, Jan 2027
        .init("ak.everest", "Expedition Everest - Legend of the Forbidden Mountain", .minimum(44), .coaster, .thrilling, pass: true, indoors: false, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["64a6915f-a835-4226-ba5c-8389fc4cade3"],
            also: ["Expedition Everest"]),
        // Disney's listing, Jan 2027; height from its removed page
        .init("ak.dinosaur", "DINOSAUR", .minimum(40), .darkRide, .thrilling, indoors: true, senses: [.loud, .dark, .suddenMoment], status: .closedForGood,
            also: ["Countdown to Extinction", "Dinosaur"]),
        // Disney's listing, Jan 2027
        .init("ak.triceratop-spin", "TriceraTop Spin", .notConfirmed, .aerial, .family, status: .closedForGood,
            also: ["Triceratop Spin"]),
        // Disney's listing, Jan 2027
        .init("ak.indiana-jones", "Indiana Jones and the Myth of the Jade Serpent", .notConfirmed, .darkRide, .moderate, status: .notOpenYet),
        // Disney's listing, Jan 2027
        .init("ak.encanto", "Antonio's Fiesta de Encanto", .notConfirmed, .darkRide, .family, status: .notOpenYet),
        // Disney's listing, Jan 2027
        .init("ak.animalitos", "El Carrusel de los Animalitos", .notConfirmed, .family, .family, status: .notOpenYet,
            also: ["El Carousel de los Animalitos"]),
    ]

    // MARK: Disney's Typhoon Lagoon

    private static let typhoonLagoon: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("tl.bay-slides", "Bay Slides", .notConfirmed, max: 60, .water, .family, indoors: false, single: false, status: .refurbishment,
            ids: ["1b39b2bc-8bf3-4482-b0cf-9ad7329dc42f"]),
        // Disney's listing, Jan 2027
        .init("tl.castaway-creek", "Castaway Creek", .noMinimum, .water, .family, indoors: false, single: false, status: .refurbishment,
            ids: ["5327448f-463d-4567-8c5d-f1a169f4c14f"]),
        // Disney's listing, Jan 2027
        .init("tl.crush-n-gusher", "Crush 'n' Gusher", .minimum(48), .water, .moderate, indoors: false, single: false, status: .refurbishment,
            ids: ["9fd9c4e3-2fbc-4705-975e-67abe45c4281"],
            also: ["Crush N Gusher", "Banana Blaster", "Coconut Crusher", "Pineapple Plunger"]),
        // Disney's listing, Jan 2027
        .init("tl.gangplank-falls", "Gangplank Falls", .noMinimum, .water, .moderate, indoors: false, single: false, status: .refurbishment,
            ids: ["f8f36470-ca60-4072-ba2c-9d186a337cac"],
            also: ["Gang Plank Falls"]),
        // Disney's listing, Jan 2027
        .init("tl.humunga", "Humunga Kowabunga", .minimum(48), .water, .thrilling, indoors: false, single: false, senses: [.dark, .suddenMoment], status: .refurbishment,
            ids: ["7dec8e5f-e082-4453-8fb3-f2f1da8b8aca"]),
        // Disney's listing, Jan 2027
        .init("tl.keelhaul-falls", "Keelhaul Falls", .noMinimum, .water, .moderate, indoors: false, single: false, status: .refurbishment,
            ids: ["a3886522-e19f-4154-8cdf-1ca7160e4e2b"]),
        // Disney's listing, Jan 2027
        .init("tl.mayday-falls", "Mayday Falls", .noMinimum, .water, .moderate, indoors: false, single: false, status: .refurbishment,
            ids: ["0164bf43-29ab-4528-8052-98befbe81bcb"]),
        // Disney's listing, Jan 2027
        .init("tl.miss-adventure-falls", "Miss Adventure Falls", .noMinimum, .water, .family, indoors: false, single: false, status: .refurbishment,
            ids: ["d298e9e5-cb62-40f7-803a-5e8500023474"],
            also: ["Misadventure Falls"]),
        // Disney's listing, Jan 2027
        .init("tl.storm-slides", "Storm Slides", .noMinimum, .water, .family, indoors: false, single: false, status: .refurbishment,
            ids: ["f61c4451-d0d6-440a-bdc7-cf059b5ffbc3"],
            also: ["Jib Jammer", "Stern Burner", "Rudder Buster"]),
    ]

    // MARK: Disney's Blizzard Beach

    private static let blizzardBeach: [CatalogRide] = [
        // Disney's listing, Jan 2027
        .init("bb.summit-plummet", "Summit Plummet", .minimum(48), .water, .thrilling, indoors: false, single: false, senses: [.dark, .suddenMoment],
            ids: ["b9516054-a8b4-4d4c-aa0b-a60f3c3dc360"]),
        // Disney's listing, Jan 2027
        .init("bb.slush-gusher", "Slush Gusher", .minimum(48), .water, .thrilling, indoors: false, single: false, status: .refurbishment,
            ids: ["161f82e8-eaf8-4401-811b-fe2b45cccd0e"]),
        // Disney's listing, Jan 2027
        .init("bb.teamboat-springs", "Teamboat Springs", .noMinimum, .water, .moderate, indoors: false, single: false,
            ids: ["6f427ef0-9c56-4041-8f78-357ad2fcf390"]),
        // Disney's listing, Jan 2027
        .init("bb.double-dipper", "Downhill Double Dipper", .minimum(48), .water, .thrilling, indoors: false, single: false, senses: [.dark],
            ids: ["fdc8e386-4fc9-4d0f-ba0d-d3df695df071"]),
        // Disney's listing, Jan 2027
        .init("bb.snow-stormers", "Snow Stormers", .noMinimum, .water, .moderate, indoors: false, single: false,
            ids: ["896053f3-55e7-40f9-9473-208d4bc43d33"]),
        // Disney's listing, Jan 2027
        .init("bb.toboggan-racers", "Toboggan Racers", .noMinimum, .water, .moderate, indoors: false, single: false,
            ids: ["849728c7-0043-4bbe-af64-e65679679e09"],
            also: ["Toboggan Racer"]),
        // Disney's listing, Jan 2027
        .init("bb.runoff-rapids", "Runoff Rapids", .noMinimum, .water, .moderate, indoors: false, single: false, senses: [.dark],
            ids: ["ada6a611-31ef-426a-a1f4-bfce8503f4a6"],
            also: ["Run-Off Rapids"]),
        // Disney's listing, Jan 2027
        .init("bb.cross-country-creek", "Cross Country Creek", .noMinimum, .water, .family, indoors: false, single: false,
            ids: ["2b3e5eeb-0cbc-4d19-a46e-07b5ddf8a700"]),
        // Disney's listing, Jan 2027
        .init("bb.ski-patrol", "Ski Patrol Training Camp", .noMinimum, .water, .family, indoors: false, single: false,
            ids: ["b218c3de-0f7f-436c-be44-2f5112d5d139"],
            also: ["Cool Runners", "Snow Falls", "Frozen Pipe Springs", "Freezin' Pipe Springs", "Fahrenheit Drops"]),
        // Disney's listing, Jan 2027
        .init("bb.chairlift", "Chairlift", .minimum(32), alone: 49, .transport, .family, indoors: false,
            ids: ["97011c19-a864-4922-b63b-6519ca9e6ed0"],
            also: ["Chair Lift"]),
    ]

    // MARK: Universal Studios Florida

    private static let universalStudios: [CatalogRide] = [
        // Universal's listing, Jan 2027
        .init("usf.despicable-me", "Despicable Me Minion Mayhem", .minimum(40), alone: 48, .simulator, .family, pass: true, indoors: true, single: false, senses: [.loud],
            ids: ["7288f24a-396e-4eeb-bb3b-4a90e65269f2"],
            also: ["Despicable Me: Minion Mayhem", "Despicable Me Minion Mayhem™"]),
        // Universal's listing, Jan 2027
        .init("usf.villain-con", "Illumination's Villain-Con Minion Blast", .noMinimum, alone: 48, note: "No babies in arms", .family, .family, pass: true, indoors: true, single: false, senses: [.loud],
            ids: ["25d47d04-a917-405a-9904-9be2b499b2dd"],
            also: ["Villain-Con Minion Blast"]),
        // Universal's listing, Jan 2027
        .init("usf.trolls", "Trolls Trollercoaster", .minimum(36), alone: 48, .coaster, .family, pass: true, indoors: false, single: false, senses: [.suddenMoment],
            ids: ["37989fb7-5576-4247-bd6e-e981bc70cca2"],
            also: ["Woody Woodpecker's Nuthouse Coaster"]),
        // Universal's listing, Jan 2027
        .init("usf.et", "E.T. Adventure", .minimum(34), alone: 48, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.loud, .dark],
            ids: ["1e16afdd-15e3-4e4a-b3af-8aeebd7534f8"],
            also: ["E.T. Adventure Ride"]),
        // Universal's listing, Jan 2027
        .init("usf.fallon", "Race Through New York Starring Jimmy Fallon", .minimum(40), alone: 48, .simulator, .moderate, pass: true, indoors: true, single: false, senses: [.loud, .suddenMoment],
            ids: ["625a3cc3-7d7e-468b-96fe-1ec00df7b739"],
            also: ["Race Through New York"]),
        // Universal's listing, Jan 2027
        .init("usf.mummy", "Revenge of the Mummy", .minimum(48), alone: 48, .coaster, .thrilling, pass: true, indoors: true, single: true, senses: [.dark, .suddenMoment],
            ids: ["ec25d9a7-b4d4-4ebf-a6c4-c18389351764"],
            also: ["Revenge of the Mummy - The Ride"]),
        // Universal's listing, Jan 2027
        .init("usf.transformers", "TRANSFORMERS: The Ride-3D", .minimum(40), alone: 48, .darkRide, .thrilling, pass: true, indoors: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["750939c5-a69e-408a-8d55-66c272fa265e"],
            also: ["Transformers The Ride 3D", "TRANSFORMERS: The Ride - 3D", "TRANSFORMERS™: The Ride-3D"]),
        // Universal's listing, Jan 2027
        .init("usf.gringotts", "Harry Potter and the Escape from Gringotts", .minimum(42), alone: 48, .coaster, .thrilling, pass: true, indoors: true, single: true, senses: [.dark, .suddenMoment],
            ids: ["70ac72a3-9675-4c41-a1b1-e4801072927a"],
            also: ["Escape from Gringotts", "Harry Potter and the Escape from Gringotts™"]),
        // Universal's listing, Jan 2027
        .init("usf.hogwarts-kings-cross", "Hogwarts Express - King's Cross Station", .noMinimum, alone: 48, .transport, .family, pass: true, single: false, senses: [.loud, .dark],
            ids: ["f0750e5e-7629-4c53-99d2-e0924a8afeed"],
            also: ["Hogwarts Express: King's Cross Station", "Hogwarts Express™ - King's Cross Station"]),
        // Universal's listing, Jan 2027
        .init("usf.men-in-black", "MEN IN BLACK Alien Attack", .minimum(42), alone: 48, .darkRide, .moderate, pass: true, indoors: true, single: true, senses: [.suddenMoment],
            ids: ["91cae293-64f8-48b6-88ec-02dcfcdd1f91"],
            also: ["MEN IN BLACK Alien Attack!", "MEN IN BLACK™ Alien Attack!"]),
        // Universal's listing, Jan 2027
        .init("usf.simpsons", "The Simpsons Ride", .minimum(40), alone: 48, .simulator, .thrilling, pass: true, indoors: true, single: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["7e70bc9e-7dce-4dd2-8823-57b8d6ec7570"],
            also: ["Simpsons Ride", "The Simpsons Ride™"]),
        // Universal's listing, Jan 2027
        .init("usf.kang-kodos", "Kang & Kodos' Twirl 'n' Hurl", .noMinimum, alone: 48, note: "No babies in arms", .spinner, .family, pass: true, indoors: false, single: false,
            ids: ["96e71193-49f0-40b2-9bba-644e530d8115"],
            also: ["Kang and Kodos' Twirl 'n' Hurl"]),
        // third-party sites, Jan 2027
        .init("usf.supercharged", "Fast & Furious - Supercharged", .minimum(40), alone: 48, .darkRide, .moderate, single: false, senses: [.loud], status: .closedForGood,
            also: ["Fast & Furious: Supercharged"]),
        // Universal's listing, Jan 2027; the height is no longer published
        .init("usf.rockit", "Hollywood Rip Ride Rockit", .notConfirmed, .coaster, .extreme, indoors: false, single: false, status: .closedForGood,
            also: ["Rip Ride Rockit"]),
        // Universal's listing, Jan 2027
        .init("usf.hollywood-drift", "Fast & Furious: Hollywood Drift", .notConfirmed, .coaster, .thrilling, indoors: false, status: .notOpenYet),
    ]

    // MARK: Universal Islands of Adventure

    private static let islandsOfAdventure: [CatalogRide] = [
        // Universal's listing, Jan 2027
        .init("ioa.hulk", "The Incredible Hulk Coaster", .minimum(54), alone: 54, .coaster, .extreme, pass: true, indoors: false, single: true, senses: [.loud, .suddenMoment],
            ids: ["fa743143-281b-4b5b-b87b-d49fcb006772"],
            also: ["Incredible Hulk Coaster", "The Incredible Hulk Coaster®"]),
        // Universal's listing, Jan 2027
        .init("ioa.storm-force", "Storm Force Accelatron", .noMinimum, alone: 48, note: "No babies in arms", .spinner, .family, pass: true, single: false, senses: [.loud],
            ids: ["b694d5a5-155e-4796-af7e-5dbdcf3deba4"],
            also: ["Storm Force Accelatron®"]),
        // Universal's listing, Jan 2027
        .init("ioa.doctor-doom", "Doctor Doom's Fearfall", .minimum(52), alone: 52, .aerial, .extreme, pass: true, indoors: false, single: true, senses: [.loud, .suddenMoment],
            ids: ["2f95b213-daaa-4370-8349-c2cd57be470e"],
            also: ["Dr. Doom's Fearfall", "Doctor Doom's Fearfall®"]),
        // Universal's listing, Jan 2027; single rider from live wait feeds
        .init("ioa.spider-man", "The Amazing Adventures of Spider-Man", .minimum(40), alone: 48, .darkRide, .moderate, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["6be23178-7d00-4884-9e88-76787da1df86"],
            also: ["Amazing Adventures of Spider-Man", "The Amazing Adventures of Spider-Man®"]),
        // Universal's listing, Jan 2027
        .init("ioa.bilge-rat-barges", "Popeye & Bluto's Bilge-Rat Barges", .minimum(42), alone: 48, .water, .moderate, pass: true, indoors: false, single: false, senses: [.suddenMoment],
            ids: ["b4445a1c-4d5c-4fca-a04a-f8867f1b6619"],
            also: ["Popeye and Bluto's Bilge-Rat Barges", "Popeye & Bluto's Bilge-Rat Barges®"]),
        // Universal's listing, Jan 2027
        .init("ioa.ripsaw-falls", "Dudley Do-Right's Ripsaw Falls", .minimum(44), alone: 48, .water, .thrilling, pass: true, indoors: false, senses: [.dark, .suddenMoment],
            ids: ["905d7888-b866-4e74-90d1-07fc6ef6706f"],
            also: ["Dudley Do-Rights Ripsaw Falls", "Dudley Do-Right's Ripsaw Falls®"]),
        // Universal's listing, Jan 2027
        .init("ioa.kong", "Skull Island: Reign of Kong", .minimum(36), alone: 48, .darkRide, .thrilling, pass: true, indoors: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["370ba4d1-f199-4dc2-be6d-6bb09b442891"],
            also: ["Reign of Kong"]),
        // Universal's listing, Jan 2027
        .init("ioa.jurassic-river", "Jurassic Park River Adventure", .minimum(42), alone: 48, .water, .thrilling, pass: true, indoors: false, senses: [.loud, .dark, .suddenMoment], status: .refurbishment,
            ids: ["db5b2165-15c2-4e51-8bd1-611e9c351866"]),
        // Universal's listing, Jan 2027
        .init("ioa.velocicoaster", "Jurassic World VelociCoaster", .minimum(51), alone: 51, .coaster, .extreme, pass: true, indoors: false, single: false, senses: [.loud, .suddenMoment],
            ids: ["61079a31-4165-4fb0-b36f-c01c5971f80a"],
            also: ["VelociCoaster"]),
        // Universal's listing, Jan 2027
        .init("ioa.pteranodon", "Pteranodon Flyers", .minimum(36), alone: 48, note: "Over 56 in (143 cm), only with a child who is tall enough", .coaster, .family, indoors: false, single: false,
            ids: ["3daca54f-50f0-44e9-a993-d706ce7520a0"]),
        // Universal's listing, Jan 2027
        .init("ioa.forbidden-journey", "Harry Potter and the Forbidden Journey", .minimum(48), alone: 48, .darkRide, .thrilling, pass: true, indoors: true, single: true, senses: [.dark, .suddenMoment],
            ids: ["6af80308-647d-4d8b-bcf6-37517a93bdbc"],
            also: ["Harry Potter and the Forbidden Journey™"]),
        // Universal's listing, Jan 2027
        .init("ioa.hagrid", "Hagrid's Magical Creatures Motorbike Adventure", .minimum(48), alone: 48, .coaster, .thrilling, indoors: false, senses: [.loud, .dark, .suddenMoment],
            ids: ["578bbd12-1975-4ec3-9879-ea641c780342"],
            also: ["Hagrid's Motorbike Adventure", "Hagrid's Magical Creatures Motorbike Adventure™"]),
        // Universal's listing, Jan 2027
        .init("ioa.hippogriff", "Flight of the Hippogriff", .minimum(36), alone: 48, .coaster, .moderate, pass: true, indoors: false, single: false, senses: [.suddenMoment],
            ids: ["23b613e0-ae83-455b-9163-231bdbd5c427"],
            also: ["Flight of the Hippogriff™"]),
        // Universal's listing, Jan 2027
        .init("ioa.hogwarts-hogsmeade", "Hogwarts Express - Hogsmeade Station", .noMinimum, alone: 48, .transport, .family, pass: true, single: false, senses: [.loud, .dark],
            ids: ["144450b9-4574-46be-abdf-4b1ca8974d9d"],
            also: ["Hogwarts Express: Hogsmeade Station", "Hogwarts Express™ - Hogsmeade™ Station"]),
        // Universal's listing, Jan 2027
        .init("ioa.seuss-trolley", "The High in the Sky Seuss Trolley Train Ride!", .minimum(36), alone: 48, .family, .family, pass: true, indoors: false, single: false, senses: [.loud],
            ids: ["b73e3256-9ee0-439e-9a3b-ffed287e10bb"],
            also: ["High in the Sky Seuss Trolley Train Ride", "The High in the Sky Seuss Trolley Train Ride!™"]),
        // Universal's listing, Jan 2027
        .init("ioa.caro-seuss-el", "Caro-Seuss-el", .noMinimum, alone: 48, .family, .family, pass: true, single: false,
            ids: ["3cb52134-e9d6-4212-83c8-3ce1321dcb05"],
            also: ["Caro-Seuss-el™"]),
        // Universal's listing, Jan 2027
        .init("ioa.one-fish", "One Fish, Two Fish, Red Fish, Blue Fish", .noMinimum, alone: 48, note: "No babies in arms", .spinner, .family, pass: true, indoors: false, single: false,
            ids: ["b1e94e05-b360-4e3f-be8a-2a3744a97f97"],
            also: ["One Fish, Two Fish, Red Fish, Blue Fish™"]),
        // Universal's listing, Jan 2027
        .init("ioa.cat-in-the-hat", "The Cat in the Hat", .minimum(36), alone: 48, .darkRide, .family, pass: true, indoors: true, single: false, senses: [.suddenMoment],
            ids: ["2365495a-790b-4a41-831e-65592c8a4359"],
            also: ["The Cat in The Hat", "The Cat in The Hat™"]),
    ]

    // MARK: Universal Epic Universe

    private static let epicUniverse: [CatalogRide] = [
        // Universal's listing, Jan 2027
        .init("eu.stardust-racers", "Stardust Racers", .minimum(48), alone: 48, .coaster, .extreme, pass: true, indoors: false, single: true, senses: [.suddenMoment],
            ids: ["447033ce-ee1f-4cca-bb12-47d22583ac12"]),
        // Universal's listing, Jan 2027
        .init("eu.constellation-carousel", "Constellation Carousel", .noMinimum, alone: 48, note: "No babies in arms", .family, .family, pass: true, indoors: false, single: false,
            ids: ["07143999-bacd-475f-a00b-8cc476204aff"]),
        // Universal's listing, Jan 2027
        .init("eu.wing-gliders", "Hiccup's Wing Gliders", .minimum(40), alone: 48, .coaster, .thrilling, pass: true, indoors: false, single: false, senses: [.suddenMoment],
            ids: ["c6b1b8cf-55ef-416c-b00d-e469993617b0"]),
        // Universal's listing, Jan 2027
        .init("eu.dragon-racers", "Dragon Racer's Rally", .minimum(48), alone: 48, .aerial, .thrilling, indoors: false, single: false,
            ids: ["76caa8d0-f54b-4601-9d57-a7f1ddc02af4"],
            also: ["Dragon Racers Rally", "Dragon Racer Rally", "Dragon's Racers Rally"]),
        // Universal's listing, Jan 2027
        .init("eu.fyre-drill", "Fyre Drill", .noMinimum, alone: 48, note: "No babies in arms", .water, .family, pass: true, indoors: false, single: false, senses: [.loud],
            ids: ["281bc9e6-b208-4a70-85d2-0fb749c7658b"]),
        // Universal's listing, Jan 2027
        .init("eu.ministry", "Harry Potter and the Battle at the Ministry", .minimum(40), alone: 48, .darkRide, .thrilling, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["dbc4f0d8-fdef-4dfc-a1c2-33917f742f40"],
            also: ["Battle at the Ministry", "Harry Potter and the Battle at the Ministry™"]),
        // Universal's listing, Jan 2027
        .init("eu.werewolf", "Curse of the Werewolf", .minimum(40), alone: 48, .coaster, .thrilling, pass: true, indoors: false, single: true, senses: [.loud, .suddenMoment],
            ids: ["eaca831d-bcbb-4a1e-9bf0-6ea97ccc88e0"]),
        // Universal's listing, Jan 2027; single rider and indoors from third-party sites
        .init("eu.monsters-unchained", "Monsters Unchained: The Frankenstein Experiment", .minimum(48), alone: 48, .darkRide, .extreme, pass: true, indoors: true, single: true, senses: [.loud, .dark, .suddenMoment],
            ids: ["1fda5e1f-8712-4165-a81d-ad74eef3e8ee"],
            also: ["Monsters Unchained"]),
        // Universal's listing, Jan 2027; indoors from third-party sites
        .init("eu.mario-kart", "Mario Kart: Bowser's Challenge", .minimum(40), alone: 48, .darkRide, .moderate, pass: true, indoors: true, single: true, senses: [.loud, .dark],
            ids: ["43df71bf-aa7c-46c0-925c-46f69d8bf23f"],
            also: ["Mario Kart Bowser's Challenge", "Mario Kart™: Bowser's Challenge"]),
        // Universal's listing, Jan 2027; single rider and outdoors from third-party sites
        .init("eu.mine-cart", "Mine-Cart Madness", .minimum(40), alone: 48, .coaster, .thrilling, pass: true, indoors: false, single: true, senses: [.loud, .suddenMoment],
            ids: ["dd8c015d-511f-47d4-b98b-18ce15735588"],
            also: ["Mine Cart Madness", "Donkey Kong Mine-Cart Madness", "Mine-Cart Madness™"]),
        // Universal's listing, Jan 2027
        .init("eu.yoshi", "Yoshi's Adventure", .minimum(34), alone: 48, .family, .family, pass: true, indoors: false, single: false,
            ids: ["00feb57b-4fcc-48bc-9490-c9af71f30c1c"],
            also: ["Yoshi's Adventure™"]),
    ]

    // MARK: Universal Volcano Bay

    private static let volcanoBay: [CatalogRide] = [
        // Universal's listing, Jan 2027
        .init("vb.krakatau", "Krakatau Aqua Coaster", .minimum(42), alone: 48, .water, .thrilling, pass: true, indoors: false, status: .refurbishment,
            ids: ["c1cdeb80-67e3-4b75-b057-440004c8f499"]),
        // Universal's listing, Jan 2027
        .init("vb.kookiri", "Ko'okiri Body Plunge", .minimum(48), alone: 48, .water, .extreme, pass: true, indoors: false, senses: [.loud, .suddenMoment], status: .refurbishment,
            ids: ["b2a614e0-a40c-4f46-85f9-c0556086f6a8"],
            also: ["Kookiri Body Plunge"]),
        // Universal's listing, Jan 2027
        .init("vb.kala-tai-nui", "Kala & Tai Nui Serpentine Body Slides", .minimum(48), alone: 48, .water, .extreme, pass: true, indoors: false, senses: [.loud, .suddenMoment], status: .refurbishment,
            ids: ["4eb17ae5-c47c-4ad2-97f3-189e56fa6d52"],
            also: ["Kala and Tai Nui Serpentine Body Slides", "Kala of Kala and Tai Nui Serpentine Body Slides", "Kala & Ta Nui Serpentine Body Slides"]),
        // Universal's listing, Jan 2027
        .init("vb.ohyah", "Ohyah of Ohyah & Ohno Drop Slides", .minimum(48), alone: 48, .water, .extreme, pass: true, indoors: false, status: .refurbishment,
            ids: ["10da7e41-bdcb-4aec-979d-058325565cc5"],
            also: ["Ohyah and Ohno Drop Slides", "Ohyah of Ohyah and Ohno Drop Slides"]),
        // Universal's listing, Jan 2027
        .init("vb.ohno", "Ohno of Ohyah & Ohno Drop Slides", .minimum(48), alone: 48, .water, .extreme, pass: true, indoors: false, status: .refurbishment,
            ids: ["12f59f8b-b684-430e-b5f2-2ebee0e03335"],
            also: ["Ohno of Ohyah and Ohno Drop Slides"]),
        // Universal's listing, Jan 2027
        .init("vb.honu", "Honu of Honu ika Moana", .minimum(48), alone: 48, .water, .extreme, pass: true, indoors: false, status: .refurbishment,
            ids: ["89f2586a-328a-413e-802f-307260d9ce37"],
            also: ["Honu of the Honu ika Moana", "Honu"]),
        // Universal's listing, Jan 2027
        .init("vb.ika-moana", "ika Moana of Honu ika Moana", .minimum(42), alone: 48, .water, .thrilling, pass: true, indoors: false, status: .refurbishment,
            ids: ["74fde289-fcc3-47dc-ad9b-395efb04e89e"],
            also: ["ika Moana of the Honu ika Moana", "ika Moana"]),
        // Universal's listing, Jan 2027
        .init("vb.maku", "Maku of Maku Puihi Round Raft Rides", .minimum(42), alone: 48, .water, .thrilling, pass: true, indoors: false, status: .refurbishment,
            ids: ["3c1498f0-69d2-4f19-b585-ea050f85c844"],
            also: ["Maku of the Maku Puihi Round Raft Rides", "Maku", "Maku of Maku Puihi Round Raft Rides™"]),
        // Universal's listing, Jan 2027
        .init("vb.puihi", "Puihi of Maku Puihi Round Raft Rides", .minimum(42), alone: 48, .water, .extreme, pass: true, indoors: false, status: .refurbishment,
            ids: ["7f6b4ceb-8129-43ea-b1b4-dab5b9edcf66"],
            also: ["Puihi of the Maku Puihi Round Raft Rides", "Puihi", "Puihi of Maku Puihi Round Raft Rides™"]),
        // Universal's listing, Jan 2027
        .init("vb.punga-racers", "Punga Racers", .minimum(42), alone: 42, .water, .thrilling, pass: true, indoors: false, senses: [.dark], status: .refurbishment,
            ids: ["6fd38007-60d4-44cd-802c-13c3e9376267"]),
        // Universal's listing, Jan 2027
        .init("vb.taniwha", "Taniwha Tubes", .minimum(42), alone: 48, .water, .thrilling, pass: true, indoors: false, status: .refurbishment,
            ids: ["3e26ef97-0ef4-49b5-8202-da7f5d1e7909"],
            also: ["Tonga and Raki of Taniwha Tubes", "Tonga of Taniwha Tubes", "Raki of Taniwha Tubes", "Taniwha Tubes™"]),
        // Universal's listing, Jan 2027
        .init("vb.teawa", "TeAwa The Fearless River", .minimum(42), alone: 48, .water, .thrilling, indoors: false, senses: [.loud], status: .refurbishment,
            ids: ["b7ec0e94-e2bf-40b6-9c7a-a5dee143efdc"],
            also: ["TeAwa the Fearless River"]),
        // Universal's listing, Jan 2027
        .init("vb.kopiko", "Kopiko Wai Winding River", .noMinimum, alone: 48, note: "Life vest needed under 48 in (122 cm)", .water, .family, indoors: false, status: .refurbishment,
            ids: ["9855e94c-7ccb-40a6-a1de-5de82699e1dd"]),
    ]

    // MARK: SeaWorld Orlando

    private static let seaWorld: [CatalogRide] = [
        // SeaWorld's listing, Jan 2027
        .init("sw.odyssey", "Expedition Odyssey Fire & Ice", .minimum(39), alone: 48, .simulator, .moderate, pass: true, indoors: true, senses: [.suddenMoment],
            ids: ["e3b5dbf4-9424-4831-bb56-d46db73c55b3"],
            also: ["Expedition Odyssey: Fire & Ice", "Expedition Odyssey"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.seaquest", "SEAQuest: Legends of the Deep", .notConfirmed, .darkRide, .family, indoors: true, status: .notOpenYet,
            ids: ["307c2fbd-7dbf-4863-8717-612aa2914790"],
            also: ["SEAQuest", "SeaQuest: Legends of the Deep"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.mako", "Mako", .minimum(54), alone: 54, .coaster, .extreme, pass: true, indoors: false, senses: [.suddenMoment],
            ids: ["ac87a612-ca6b-4478-84e3-c3ac12bf34ca"],
            also: ["Mako®"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.manta", "Manta", .minimum(54), alone: 54, .coaster, .extreme, pass: true, indoors: false, senses: [.suddenMoment],
            ids: ["2590c5e5-0b2a-491b-9cec-ab4586f270c2"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.kraken", "Kraken", .minimum(54), alone: 54, .coaster, .extreme, pass: true, senses: [.suddenMoment],
            ids: ["471452db-4120-45a0-97dc-17b6fab23009"],
            also: ["Kraken Unleashed", "Kraken®"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.pipeline", "Pipeline: The Surf Coaster", .minimum(54), alone: 54, max: 78, .coaster, .extreme, pass: true, senses: [.suddenMoment],
            ids: ["b22de3c6-6c1c-467f-8ae7-b4f1ae3dcd5f"],
            also: ["Pipeline"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.penguin-trek", "Penguin Trek", .minimum(42), alone: 51, max: 78, .coaster, .moderate, pass: true, senses: [.suddenMoment],
            ids: ["95cbadb6-3bdc-4e08-abce-dba9856676dc"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.ice-breaker", "Ice Breaker", .minimum(48), alone: 54, .coaster, .thrilling, pass: true, indoors: false, senses: [.suddenMoment],
            ids: ["aeebb24f-5032-4695-a821-6d62ed18fcb8"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.atlantis", "Journey to Atlantis", .minimum(42), alone: 48, .water, .moderate, pass: true, senses: [.dark, .suddenMoment],
            ids: ["0c03077c-fba3-4718-a8a3-ba23dc21e984"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.infinity-falls", "Infinity Falls", .minimum(42), alone: 48, max: 77, .water, .moderate, pass: true, senses: [.suddenMoment], status: .refurbishment,
            ids: ["ee569e12-ecc2-4186-b0dd-460070c9e40c"],
            also: ["Infinity Falls®"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.sky-tower", "Sky Tower", .noMinimum, alone: 48, .aerial, .family, indoors: true, status: .refurbishment,
            ids: ["90dafba8-171d-40eb-a1c6-9ad3db46a08b"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.paddle-boats", "Flamingo Paddle Boats", .noMinimum, alone: 56, note: "No babies in arms", .water, .family, indoors: false,
            ids: ["0f9aa0e7-5149-45a1-8b3f-f697c1e7ec56"],
            also: ["Paddle Boats"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.box-car-derby", "Super Grover's Box Car Derby", .minimum(38), alone: 42, .coaster, .family,
            ids: ["5937e6c0-3018-4341-8af4-9bf71129c362"],
            also: ["Super Grover's Boxcar Derby"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.flower-tower", "Abby's Flower Tower", .noMinimum, alone: 42, note: "No babies in arms", .spinner, .family,
            ids: ["edf2f6f8-2929-46a0-8cbe-008e2068e604"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.cookie-drop", "Cookie Drop!", .noMinimum, alone: 48, note: "No babies in arms", .family, .family,
            ids: ["2d362520-d4e5-4c7c-9aa0-757bacc2a780"],
            also: ["Cookie Drop"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.choo-choo", "Elmo's Choo Choo Train", .noMinimum, alone: 42, note: "No babies in arms", .family, .family,
            ids: ["82608ab8-4d17-42d7-85b9-509d79f48da2"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.slimey", "Slimey's Slider", .noMinimum, alone: 42, note: "No babies in arms", .family, .family,
            ids: ["d68f5257-e0fc-4dad-860d-bea80d2c595f"],
            also: ["Slimey's Sliders"]),
        // SeaWorld's listing, Jan 2027
        .init("sw.sunny-day", "Sunny Day Carousel", .noMinimum, alone: 42, .family, .family, indoors: false,
            ids: ["b305abf2-ff2a-4f43-9f8f-a6640c35a999"]),
    ]

    // MARK: Aquatica Orlando

    private static let aquatica: [CatalogRide] = [
        // Aquatica's listing, Jan 2027; no confirmed minimum height
        .init("aq.tassie", "Tassie's Underwater Twist", .notConfirmed, .water, .moderate, pass: true,
            ids: ["20dad780-1b32-4943-8dd8-68f054ec7e31"],
            also: ["Tassie's Twisters"]),
        // Aquatica's listing, Jan 2027
        .init("aq.riptide-race", "Riptide Race", .minimum(42), alone: 48, .water, .moderate, pass: true,
            ids: ["db27b041-1d02-4bb5-9257-a7e82c24cda3"]),
        // Aquatica's listing, Jan 2027
        .init("aq.reef-plunge", "Reef Plunge", .minimum(42), alone: 42, .water, .moderate, pass: true,
            ids: ["445ae5ea-03b2-4569-99c4-de8c448a9555"],
            also: ["Dolphin Plunge"]),
        // Aquatica's listing, Jan 2027
        .init("aq.karekare", "KareKare Curl", .minimum(48), .water, .moderate, pass: true,
            ids: ["40724237-c31b-4977-ad1f-65e03ed01b26"],
            also: ["Kare Kare Curl"]),
        // Aquatica's listing, Jan 2027
        .init("aq.ray-rush", "Ray Rush", .minimum(42), .water, .moderate, status: .refurbishment,
            ids: ["2d4cb7b0-e3bc-47d0-8cd4-50d92c9bbe11"]),
        // Aquatica's listing, Jan 2027
        .init("aq.walhalla", "Walhalla Wave", .minimum(42), .water, .moderate, status: .refurbishment,
            ids: ["9b1cd3f3-fc78-4fb3-b104-4b8808ce3814"]),
        // Aquatica's listing, Jan 2027
        .init("aq.ihu", "Ihu's Breakaway Falls", .minimum(48), alone: 48, .water, .extreme, pass: true, senses: [.suddenMoment],
            ids: ["78672b06-d702-4c3c-940b-9d88886853e3"]),
        // Aquatica's listing, Jan 2027
        .init("aq.omaka-rocka", "Omaka Rocka", .minimum(42), alone: 48, .water, .moderate, pass: true,
            ids: ["f30491d8-1b65-4270-9583-eeb8f325bee8"]),
        // Aquatica's listing, Jan 2027
        .init("aq.taumata", "Taumata Racer", .minimum(42), alone: 42, .water, .extreme, pass: true,
            ids: ["3db1512e-177c-4d74-b169-c1aa7fce5e6f"]),
        // Aquatica's listing, Jan 2027; no confirmed minimum height
        .init("aq.whanau-way", "Whanau Way", .notConfirmed, .water, .moderate, pass: true,
            ids: ["dddf1a4c-ab37-4879-ad47-b53374e75d62"]),
        // Aquatica's listing, Jan 2027
        .init("aq.loggerhead", "Loggerhead Lane", .noMinimum, .water, .family,
            ids: ["f303a785-d085-49ed-b297-a541544ef1a1"]),
        // Aquatica's listing, Jan 2027
        .init("aq.roa", "Roa's Rapids", .noMinimum, .water, .moderate,
            ids: ["3a126644-93ef-41e4-a6b4-ebf25acfcaa3"]),
    ]

    // MARK: In the live feed, but not rides

    /// Walkthroughs, films, shows, play areas, beaches, haunted houses and the train's first and last
    /// run: the feed lists them with the rides, but they have no height to check.
    static let notRides: Set<String> = [
        // SeaWorld Orlando
        "Rubber Duckie Water Works",
        "Rosita's Harmony Hills",
        "The Crawl Space",
        "Everything Must Stay",
        "Waterfront Water Works",
        "I Know What You Did Last Summer: The Final Catch",
        "The Dark Net",
        "RETURNING! The Rave Yard",
        // Aquatica Orlando
        "Big Surf Shores",
        "Cutback Cove",
        "Turi’s Kid Cove",
        "Walkabout Waters",
        // Discovery Cove Orlando
        "Freshwater Oasis",
        "Serenity Bay",
        "The Grand Reef",
        "Wind-Away River",
        // Magic Kingdom Park
        "A Pirate's Adventure ~ Treasures of the Seven Seas",
        "Enchanted Tales with Belle",
        "Swiss Family Treehouse",
        "Country Bear Musical Jamboree",
        "Walt Disney's Enchanted Tiki Room",
        "Casey Jr. Splash 'N' Soak Station",
        "Mickey's PhilharMagic",
        "Monsters, Inc. Laugh Floor",
        "The Hall of Presidents",
        "Cinderella Castle",
        // Disney's Hollywood Studios
        "Walt Disney Presents",
        "Vacation Fun - An Original Animated Short with Mickey & Minnie",
        "Olaf Draws!",
        "Once Upon a Studio Theater",
        "Off the Page!",
        // Disney's Animal Kingdom Theme Park
        "Animal Care at Conservation Station",
        "Zootopia: Better Zoogether!",
        "Gorilla Falls Exploration Trail",
        "Wilderness Explorers",
        "Discovery Island Trails",
        "Tree of Life",
        "Maharajah Jungle Trek",
        "The Oasis Exhibits",
        "Bluey's Wild World at Conservation Station",
        "Jumping Junction",
        // Disney's Typhoon Lagoon Water Park
        "Ketchakiddee Creek",
        "Typhoon Lagoon Surf Pool",
        // EPCOT
        "Awesome Planet",
        "Stave Church Gallery",
        "Bruce's Shark World",
        "The American Adventure",
        "Mexico Folk Art Gallery",
        "Project Tomorrow: Inventing the Wonders of the Future",
        "Disney and Pixar Short Film Festival",
        "American Heritage Gallery",
        "Advanced Training Lab",
        "Impressions de France",
        "Turtle Talk With Crush",
        "Reflections of China",
        "Kidcot Fun Stops",
        "Gallery of Arts and History",
        "House of the Whispering Willows",
        "Journey of Water, Inspired by Moana",
        "Beauty and the Beast Sing-Along",
        "Palais du Cinéma",
        "Bijutsu-kan Gallery",
        "Canada Far and Wide in Circle-Vision 360",
        "SeaBase Aquarium",
        "ImageWorks - The \"What If\" Labs",
        // Disney's Blizzard Beach Water Park
        "Melt-Away Bay",
        "Tike's Peak",
        // Universal Volcano Bay
        "The Reef",
        "Waturi Beach",
        "Puka Uli Lagoon",
        "Tot Tiki Reef",
        "Runamukka Reef",
        // Universal Studios Florida
        "H.R. Bloodengutz Presents: A Halloween Fright-Tacular!",
        "Hogwarts™ Express - Last Train",
        "King Harold’s Swamp Symphony",
        "Mama Luna Feline Fiesta",
        "Po’s Kung Fu Training Camp",
        "Poppy’s Playground",
        "Hogwarts™ Express - First Train",
        "Stranger Things 5",
        "Sinners",
        "Ozzy Osbourne: Prince of Darkness",
        "Cybergoria",
        "Evil Dead Burn",
        "Hellraiser",
        "INVASION: Alien Abduction",
        "Jack & Oddfellow: Chaos & Control",
        "MADLANDS: Caged Cannibals",
        // Universal Epic Universe
        "Astronomica",
        "Viking Training Camp",
        "Bowser Jr. Challenge",
        // Universal Islands of Adventure
        "If I Ran The Zoo™",
        "Camp Jurassic™",
        "Me Ship, The Olive®",
        "Jurassic Park Discovery Center™",
    ]
}
