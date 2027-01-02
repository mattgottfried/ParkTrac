import SwiftData
import SwiftUI
import XCTest
@testable import ParkTrac

/// Draws every passholder screen in a window, with nothing saved and with a year of records, so a
/// crash or a hang shows up here. With POCKET_SHOTS set to a folder it also saves pictures
/// (.github/workflows/passholder-tools.yml).
@MainActor
final class PocketScreenTests: XCTestCase {
    private static let folder = ProcessInfo.processInfo.environment["POCKET_SHOTS"]
    private var restore: [() -> Void] = []

    override func setUp() async throws {
        // These settings are the phone's own, so put back whatever was there
        let state = AppState(), preferences = PocketPreferences.shared
        func keep<Root: AnyObject, Value>(_ root: Root, _ path: ReferenceWritableKeyPath<Root, Value>) {
            let old = root[keyPath: path]
            restore.append { root[keyPath: path] = old }
        }
        keep(state, \.selectedResort); keep(state, \.hasCompletedOnboarding); keep(state, \.tripBudgets)
        keep(state, \.disneyPassTier); keep(state, \.disneyPassCost); keep(state, \.disneyPassExpiry)
        keep(state, \.universalPassTier); keep(state, \.universalPassCost); keep(state, \.universalPassExpiry); keep(state, \.universalPassEpic)
        keep(state, \.seaworldPassTier); keep(state, \.raterOneName); keep(state, \.raterTwoName)
        keep(preferences, \.layout); keep(preferences, \.hidesAmounts); keep(preferences, \.highContrast)
        keep(preferences, \.showsBar); keep(preferences, \.isBarOpen); keep(preferences, \.setupDone); keep(preferences, \.passColors)
        let ask = UserDefaults.standard.object(forKey: LaunchResort.askKey)
        restore.append { UserDefaults.standard.set(ask, forKey: LaunchResort.askKey) }
        // The made-up visit in `testDayBar…` mustn't be there the next time the app opens
        for key in ["pocketArrivals", "pocketEnds"] {
            let saved = UserDefaults.standard.object(forKey: key)
            restore.append { UserDefaults.standard.set(saved, forKey: key) }
        }
    }

    override func tearDown() async throws {
        restore.forEach { $0() }
        restore = []
    }

    // MARK: Records

    private func demoState() -> AppState {
        let state = AppState()
        let day = { PocketMath.calendar.date(byAdding: .day, value: $0, to: .now) }
        state.selectedResort = .disney
        state.hasCompletedOnboarding = true
        state.raterOneName = "Alex"; state.raterTwoName = "Sam"
        state.disneyPassTier = .sorcerer; state.disneyPassCost = 1099; state.disneyPassExpiry = day(118)
        state.universalPassTier = .preferred; state.universalPassCost = 749; state.universalPassExpiry = day(22); state.universalPassEpic = true
        state.seaworldPassTier = .none
        state.tripBudgets = [ParkGroup.disney.rawValue: 600]
        return state
    }

    private func emptyState() -> AppState {
        let state = AppState()
        state.selectedResort = .disney
        state.hasCompletedOnboarding = true
        state.disneyPassTier = .none; state.universalPassTier = .none; state.seaworldPassTier = .none
        return state
    }

    /// About fourteen months of visits, purchases and rides at all three resorts
    private func demoContainer() throws -> ModelContainer {
        let container = try PocketAppTests.makeContainer(), context = container.mainContext
        let sam = Guest(name: "Sam", hasDisneyPass: true, disneyPassTier: DisneyPassTier.pirate.rawValue)
        sam.disneyPassCost = 869
        sam.disneyPassExpiry = PocketMath.calendar.date(byAdding: .day, value: 201, to: .now)
        context.insert(sam)
        let samKey = PassHolders.guestKey("Sam")
        let today = PocketMath.day(.now)
        func at(_ daysAgo: Int, _ hour: Double) -> Date {
            (PocketMath.calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today).addingTimeInterval(hour * 3600)
        }
        let parks: [(ParkGroup, String, String, Double)] = [
            (.disney, "Magic Kingdom", "Space Mountain", 169), (.disney, "EPCOT", "Test Track", 159),
            (.universal, "Islands of Adventure", "Jurassic World VelociCoaster", 164), (.disney, "Disney's Hollywood Studios", "Tower of Terror", 164),
            (.seaworld, "SeaWorld Orlando", "Mako", 140), (.disney, "Disney's Animal Kingdom", "Expedition Everest", 149),
        ]
        let buys: [(String, String, Double, Bool)] = [
            ("Food", "Coffee", 7.25, false), ("Merchandise", "Emporium", 63.99, true), ("Food", "Coffee", 7.25, false),
            ("Food", "Skipper Canteen", 81.5, true), ("Food", "Popcorn", 6.5, false), ("Merchandise", "Creations Shop", 38.4, true),
        ]
        for index in 0..<34 {
            let daysAgo = 3 + index * 12, park = parks[index % parks.count], buy = buys[index % buys.count]
            context.insert(VisitSaving(date: at(daysAgo, 10), resort: park.0.rawValue, gateValue: park.3, note: park.1,
                                       parkingValue: index % 3 == 0 ? 30 : 0, parkingType: index % 3 == 0 ? "Standard" : "",
                                       holderKeys: index % 2 == 0 ? [PassHolders.me, samKey] : [PassHolders.me]))
            let log = PurchaseLog(amount: buy.2 + Double(index % 5), category: buy.0, resort: park.0.rawValue, note: buy.1, isAPEligible: buy.3)
            log.date = at(daysAgo, 13)
            context.insert(log)
            for ride in 0..<(2 + index % 4) {
                context.insert(RideLog(rideId: "demo-\(park.2)", rideName: park.2, parkId: "demo", parkName: park.1, resort: park.0.rawValue,
                                       riddenAt: at(daysAgo, 11 + Double(ride)), waitMinutes: 35, actualWaitMinutes: 28))
            }
        }
        // Today: two rides, lunch, a dinner booked, and no visit logged yet
        let now = Date.now
        for (ride, hoursAgo) in [("Frozen Ever After", 1.9), ("Soarin' Around the World", 0.6)] {
            context.insert(RideLog(rideId: "demo-\(ride)", rideName: ride, parkId: "demo", parkName: "EPCOT", resort: ParkGroup.disney.rawValue,
                                   riddenAt: max(today, now.addingTimeInterval(-hoursAgo * 3600)), waitMinutes: 45, actualWaitMinutes: 40))
        }
        context.insert(PurchaseLog(amount: 24.3, category: "Food", resort: ParkGroup.disney.rawValue, note: "Connections Eatery"))
        context.insert(DiningReservation(restaurantName: "Space 220", resort: ParkGroup.disney.rawValue,
                                         date: now.addingTimeInterval(2 * 3600), partySize: 2))
        let dinner = BucketRestaurant(name: "Space 220", park: "EPCOT", resort: ParkGroup.disney.rawValue, category: "Table Service",
                                     isVisited: true, mattRating: 5, wifeRating: 4)
        context.insert(dinner)
        try context.save()
        return container
    }

    // MARK: Drawing

    /// Anything taller comes out white: at 3x it's over the 8,192 pixels the simulator can draw at once
    private static let tallest: CGFloat = 2600

    private func scrollers(in view: UIView) -> [UIScrollView] { (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap(scrollers) }

    private func snapshot(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = Self.folder == nil ? 1 : 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// One color from edge to edge: nothing was drawn
    private func isBlank(_ image: UIImage) -> Bool {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let source = image.cgImage,
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        return stride(from: 4, to: pixels.count, by: 4).allSatisfy { at in (0..<3).allSatisfy { abs(Int(pixels[at + $0]) - Int(pixels[$0])) < 4 } }
    }

    private func texts(in view: UIView) -> [UITextField] { (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(texts) }

    /// Puts a view in a window of its own, lets it settle, and returns what it drew. A screen taller
    /// than one picture can be is scrolled for the rest, saved as "-2".
    @discardableResult
    private func draw(_ name: String, _ view: some View, height: CGFloat? = nil, dark: Bool = false, large: Bool = false,
                      typing: String? = nil) async throws -> UIImage {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: scene.screen.bounds.width, height: min(height ?? scene.screen.bounds.height, Self.tallest))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.traitOverrides.preferredContentSizeCategory = large ? .accessibilityLarge : .large
        window.rootViewController = UIHostingController(rootView: view)
        window.windowLevel = .alert + 1
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .seconds(Self.folder == nil ? 0.3 : 2))
        if let typing, let field = texts(in: window).first {
            field.becomeFirstResponder()
            field.insertText(typing)
            try await Task.sleep(for: .seconds(0.6))
            field.resignFirstResponder()
            try await Task.sleep(for: .seconds(0.6))
        }
        let image = snapshot(window)
        XCTAssertFalse(isBlank(image), "\(name) drew nothing")
        if let folder = Self.folder {
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
            let file = "\(device)-\(name)\(dark ? "-dark" : "")\(large ? "-large" : "")"
            try image.pngData()?.write(to: URL(filePath: folder).appending(path: "\(file).png"))
            if let height, height > Self.tallest,
               let list = scrollers(in: window).max(by: { $0.contentSize.height < $1.contentSize.height }),
               list.contentSize.height > list.bounds.height {
                list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height), animated: false)
                try await Task.sleep(for: .seconds(1))
                try snapshot(window).pngData()?.write(to: URL(filePath: folder).appending(path: "\(file)-2.png"))
            }
        }
        return image
    }

    private func screen(_ view: some View, state: AppState, container: ModelContainer, live: WaitTimesViewModel? = nil) -> some View {
        NavigationStack { view }
            .environment(state)
            .environment(live ?? WaitTimesViewModel())
            .modelContainer(container)
            .tint(PocketPalette.goldText)
    }

    // MARK: Tests

    func testEveryScreenDrawsWithNothingSaved() async throws {
        let container = try PocketAppTests.makeContainer(), state = emptyState()
        PocketPreferences.shared.layout = PocketLayout()
        PocketPreferences.shared.setupDone = false
        try await draw("empty-tools", screen(PocketToolsView(), state: state, container: container), height: 2200)
        for tool in PocketTool.allCases {
            try await draw("empty-\(tool.rawValue)", screen(tool.screen, state: state, container: container), height: 1500)
        }
    }

    func testEveryScreenDrawsWithAYearOfRecords() async throws {
        let container = try demoContainer(), state = demoState(), live = WaitTimesViewModel()
        PocketPreferences.shared.layout = PocketLayout()
        PocketPreferences.shared.setupDone = true
        if Self.folder != nil { await live.loadAllParks() }
        try await draw("tools", screen(PocketToolsView(), state: state, container: container, live: live), height: 3000)
        try await draw("tools-top", screen(PocketToolsView(), state: state, container: container, live: live), dark: true)
        let typing: [PocketTool: String] = [.calculator: "79.99", .search: "space"]
        for tool in PocketTool.allCases {
            let view = screen(tool.screen, state: state, container: container, live: live)
            try await draw(tool.rawValue, view, height: tool == .records ? 3000 : 1700, typing: typing[tool])
        }
    }

    func testFormsStartFilledIn() async throws {
        let container = try demoContainer(), state = demoState()
        let quote = try XCTUnwrap(PocketMath.quote(subtotal: 79.99, percent: 20, tax: 4.16))
        let rates = PocketPassCard.Tier.disney(.sorcerer).rates
        let saved = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<VisitSaving>()).first)
        let bought = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<PurchaseLog>()).first)
        let drafts: [(String, PocketDraft)] = [
            ("form-purchase", .purchase(.quote(quote, resort: .disney, category: "Merchandise", rates: rates, place: "Emporium"))),
            ("form-purchase-again", .again(bought)),
            ("form-purchase-edit", .editPurchase(bought)),
            ("form-visit", .visit(PocketVisitDraft(resort: .disney, park: "EPCOT", hint: "You're at EPCOT now."))),
            ("form-visit-edit", .editVisit(saved)),
            ("form-reservation", .reservation(resort: .disney)),
        ]
        for (name, draft) in drafts {
            let sheet = PocketDraftSheet(draft: draft, appState: state, viewModel: WaitTimesViewModel())
            try await draw(name, sheet.modelContainer(container).tint(Theme.accent), height: 1300)
        }
        let place = try XCTUnwrap(PocketCatalog.places(.disney).first { $0.eligible && $0.category == "Food" })
        try await draw("place", screen(PocketPlaceView(place: place, resort: .disney), state: state, container: container), height: 1000)
    }

    /// The bar over the whole app, closed and open
    func testDayBarSitsAboveTheTabs() async throws {
        _ = demoState()
        UserDefaults.standard.set(false, forKey: LaunchResort.askKey)
        let container = try demoContainer(), preferences = PocketPreferences.shared
        preferences.showsBar = true
        // Another test may have ended today's visit in this simulator
        preferences.arrive(at: ParkGroup.disney.rawValue, now: .now.addingTimeInterval(-2 * 3600))
        for isOpen in [false, true] {
            preferences.isBarOpen = isOpen
            try await draw(isOpen ? "bar-open" : "bar", ContentView().modelContainer(container))
        }
    }

    /// Slower and only for pictures: dark mode, large text, hidden amounts and extra contrast
    func testPicturesOfTheOtherLooks() async throws {
        try XCTSkipIf(Self.folder == nil, "Only when saving pictures")
        let container = try demoContainer(), state = demoState(), preferences = PocketPreferences.shared
        preferences.layout = PocketLayout()
        preferences.setupDone = true
        for tool in [PocketTool.calendar, .wallet, .records, .benefits] {
            try await draw(tool.rawValue, screen(tool.screen, state: state, container: container), height: tool == .records ? 3000 : 1500, dark: true)
        }
        for tool in [PocketTool.calendar, .calculator, .wallet, .records, .setup] {
            try await draw(tool.rawValue, screen(tool.screen, state: state, container: container), height: 3000, large: true)
        }
        try await draw("tools", screen(PocketToolsView(), state: state, container: container), height: 4200, large: true)
        preferences.hidesAmounts = true
        preferences.highContrast = true
        try await draw("tools-private", screen(PocketToolsView(), state: state, container: container), height: 2600)
        try await draw("wallet-private", screen(PocketWalletView(), state: state, container: container), height: 1500)
    }
}
