import ImageIO
import PhotosUI
import SwiftData
import SwiftUI

// What the restaurant, hotel and character pages of the Bucket List share.

// MARK: - The navy card

/// How much of this resort's list is done. Brings its own records, so the list under it doesn't
/// redraw when a count changes.
struct BucketHeroCard: View {
    let tab: BucketTab
    let resort: ParkGroup

    var body: some View {
        switch tab {
        case .restaurants: RestaurantHero(resort: resort)
        case .hotels:      HotelHero(resort: resort)
        case .characters:  CharacterHero(resort: resort)
        }
    }
}

private struct RestaurantHero: View {
    @Query private var restaurants: [BucketRestaurant]

    init(resort: ParkGroup) {
        let name = resort.rawValue
        _restaurants = Query(filter: #Predicate<BucketRestaurant> { $0.resort == name })
    }

    var body: some View {
        let mine = restaurants.filter(\.countsTowardList)
        let places = VisitedCount.byGroup(mine, group: { BucketPlace.of($0.park).rawValue }, isVisited: \.isVisited)
        let parks = places[BucketPlace.park.rawValue] ?? VisitedCount()
        let hotels = places[BucketPlace.hotel.rawValue] ?? VisitedCount()
        let year = Calendar.current.component(.year, from: .now)
        let recent = mine.filter { place in
            guard place.isVisited, let date = place.visitDate else { return false }
            return Calendar.current.component(.year, from: date) == year
        }.count
        HeroFigures(title: "Restaurants tried", count: VisitedCount.of(mine, isVisited: \.isVisited), tiles: [
            HeroPill(value: "\(parks.visited)/\(parks.total)", label: "In the parks"),
            HeroPill(value: "\(hotels.visited)/\(hotels.total)", label: "At hotels"),
            HeroPill(value: "\(recent)", label: "This year"),
        ], isEven: true)
    }
}

private struct HotelHero: View {
    let resort: ParkGroup
    @Query private var hotels: [HotelStay]

    init(resort: ParkGroup) {
        self.resort = resort
        let name = resort.rawValue
        _hotels = Query(filter: #Predicate<HotelStay> { $0.resort == name })
    }

    var body: some View {
        let counts = VisitedCount.byGroup(hotels, group: \.tier, isVisited: \.isVisited)
        HeroFigures(title: "Hotels stayed at", count: VisitedCount.of(hotels, isVisited: \.isVisited), tiles: tiles(counts))
    }

    private func tiles(_ counts: [String: VisitedCount]) -> [HeroPill] {
        let groups: [(label: String, kinds: [String])]
        switch resort {
        case .disney:
            groups = [("Deluxe, Vacation Club", ["Deluxe", "Disney Vacation Club"]), ("Moderate", ["Moderate"]), ("Value", ["Value"])]
        case .universal, .seaworld:
            groups = HotelKind.all(at: resort).map { ($0, [$0]) }
        }
        return groups.map { group in
            let found = group.kinds.compactMap { counts[$0] }
            let visited = found.reduce(0) { $0 + $1.visited }
            let total = found.reduce(0) { $0 + $1.total }
            return HeroPill(value: "\(visited)/\(total)", label: group.label)
        }
    }
}

private struct CharacterHero: View {
    let resort: ParkGroup
    @Query private var characters: [CharacterMeet]

    init(resort: ParkGroup) {
        self.resort = resort
        let name = resort.rawValue
        _characters = Query(filter: #Predicate<CharacterMeet> { $0.resort == name })
    }

    var body: some View {
        let counts = VisitedCount.byGroup(characters, group: \.park, isVisited: \.isMet)
        let tiles: [HeroPill] = PassPark.parks(at: resort).compactMap { park in
            guard let count = counts[park.name] else { return nil }
            return HeroPill(value: "\(count.visited)/\(count.total)", label: BucketPlace.shortName(park.name))
        }
        HeroFigures(title: "Characters met", count: VisitedCount.of(characters, isVisited: \.isMet), tiles: Array(tiles.prefix(4)))
    }
}

private struct HeroFigures: View {
    let title: String
    let count: VisitedCount
    let tiles: [HeroPill]
    /// Columns of the same width; otherwise each is as wide as its words
    var isEven = false

    var body: some View {
        HeroPanel {
            Text(title).type(15, .semibold).foregroundStyle(Theme.gold)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(count.visited)").type(42, .bold, .rounded).monospacedDigit().contentTransition(.numericText())
                Text("of \(count.total)").type(19).opacity(0.8)
            }
            ThinBar(fraction: count.total == 0 ? 0 : Double(count.visited) / Double(count.total), fill: Theme.gold, track: .white.opacity(0.2))
            if !tiles.isEmpty {
                if isEven { columns } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: tiles.count > 3 ? 13 : 34) {
                            ForEach(tiles) { HeroStat($0.value, $0.label).fixedSize() }
                        }
                        columns
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var columns: some View {
        HStack(spacing: 8) { ForEach(tiles) { HeroStat($0.value, $0.label) } }
    }
}

// MARK: - Top of each list

/// The navy card and the switch between the three lists. The card is away while you search.
struct BucketListTop: View {
    @Binding var tab: BucketTab
    let resort: ParkGroup
    var showsCard = true

    var body: some View {
        VStack(spacing: 14) {
            if showsCard { BucketHeroCard(tab: tab, resort: resort) }
            CapsulePicker(choices: BucketTab.allCases.map { (value: $0, title: $0.rawValue) }, selection: $tab)
        }
        .padding(.top, 4)
        .padding(.bottom, 14)
    }
}

/// The search field under the title, ready to type in.
struct BucketSearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($isFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("bucketSearch")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("Clear")
            }
        }
        .fieldBox()
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.bottom, 10)
        .background(Theme.canvas)
        .onAppear { isFocused = true }
    }
}

extension View {
    /// How each of the three lists sits on the page
    func bucketList() -> some View {
        environment(\.defaultMinListRowHeight, 0)   // no gap when there's no meal to ask about
            .cardList()
            .contentMargins(.horizontal, Theme.Space.gutter, for: .scrollContent)
            .scrollDismissesKeyboard(.immediately)
    }

    /// A tappable row in the white card
    func bucketListRow() -> some View {
        buttonStyle(.plain)
            .listRowBackground(Theme.card)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 38 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
    }
}

/// One place, hotel or character: tick, name, a line about it, and the stars it got.
struct BucketRow: View {
    let isDone: Bool
    /// "Tried", "Not tried"
    let state: String
    let title: String
    let detail: String
    var rating: Double?
    var hasPhotos = false
    /// "Closed for good"
    var warning: String?
    var remark: String?

    var body: some View {
        HStack(spacing: 13) {
            TickMark(isOn: isDone).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(17, .semibold).foregroundStyle(.primary).lineLimit(2)
                if !detail.isEmpty { Text(detail).type(13.5).foregroundStyle(.secondary).lineLimit(2) }
                if let warning { Text(warning).type(13.5, .semibold).foregroundStyle(Theme.loss) }
                if let remark { Text(remark).type(13.5, .semibold).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if let rating {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill").type(13).foregroundStyle(Theme.accent)
                    Text(rating, format: .number.precision(.fractionLength(1))).type(17, .bold, .rounded).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(String(format: "%g of 5 stars", rating))
            }
            if hasPhotos {
                Image(systemName: "photo.fill").type(15).foregroundStyle(.secondary).accessibilityLabel("Has photos")
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(state)
    }
}

/// Nothing to list, and what to do about it
struct BucketEmptyNote: View {
    let title: String
    let symbol: String
    let text: String
    let button: String
    var isGold = false
    let action: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(text)
        } actions: {
            if isGold { Button(button, action: action).buttonStyle(.smallGold) } else { Button(button, action: action).buttonStyle(.smallQuiet) }
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}

enum BucketText {
    static func joined(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

    /// "Jan 1, 2027"
    static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().year()) }

    static func nights(_ count: Int) -> String { "\(count) night\(count == 1 ? "" : "s")" }

    /// "To your Disney bucket list"
    static func addingTo(_ resort: ParkGroup) -> String {
        switch resort {
        case .disney:    return "To your Disney bucket list"
        case .universal: return "To your Universal bucket list"
        case .seaworld:  return "To your SeaWorld bucket list"
        }
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Sheets

/// "Tried", with its date or nights at the far side
struct BucketDoneRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").type(22).foregroundStyle(Theme.gain).accessibilityHidden(true)
            Text(title).type(17, .semibold)
            Spacer(minLength: 4)
            trailing
        }
    }
}

struct BucketNotesCard: View {
    @Binding var notes: String
    var prompt = "Anything to remember"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle("Notes")
            TextField(prompt, text: $notes, axis: .vertical).type(16).lineLimit(1...8)
                .accessibilityLabel("Notes")
        }
        .cardStyle()
    }
}

/// The photos saved so far, the ones just picked, and a square to add more. Picked ones are made
/// smaller once, here; saved ones are never touched.
struct BucketPhotosCard: View {
    let saved: [Data]
    @Binding var added: [Data]
    /// Save waits for this
    @Binding var isLoading: Bool
    @State private var picked: [PhotosPickerItem] = []
    @State private var thumbnails: [UIImage?] = []
    @State private var failed = 0

    var body: some View {
        let count = saved.count + added.count
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("Photos")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(0..<count, id: \.self) { index in
                        square(index < thumbnails.count ? thumbnails[index] : nil).accessibilityLabel("Photo \(index + 1) of \(count)")
                    }
                    PhotosPicker(selection: $picked, matching: .images) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
                            .overlay {
                                if isLoading { ThinkingOrb(size: 30) } else {
                                    Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.accentText)
                                }
                            }
                            .frame(width: 88, height: 88)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)
                    .accessibilityLabel(isLoading ? "Adding photos" : "Add Photos")
                }
            }
            if failed > 0 {
                InlineNotice(text: failed == 1 ? "One photo couldn't be added. Try picking it again." : "\(failed) photos couldn't be added. Try picking them again.", kind: .warning)
            }
        }
        .cardStyle()
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            isLoading = true
            Task { await load(items) }
        }
        .task(id: count) { await makeThumbnails() }
    }

    private func square(_ image: UIImage?) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.raised)
            .frame(width: 88, height: 88)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                    Image(systemName: "photo").font(.system(size: 26)).foregroundStyle(.tertiary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .ignore)
    }

    private func load(_ items: [PhotosPickerItem]) async {
        var missed = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let small = await Self.smaller(data) { added.append(small) } else { missed += 1 }
        }
        failed = missed
        picked = []
        isLoading = false
    }

    private func makeThumbnails() async {
        let all = saved + added
        for index in all.indices where index >= thumbnails.count {
            let image = await Self.thumbnail(all[index])
            guard !Task.isCancelled, index == thumbnails.count else { return }
            thumbnails.append(image)
        }
    }

    private static func smaller(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { UIImage(data: data)?.jpegData(compressionQuality: 0.7) }.value
    }

    private static func thumbnail(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 400]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }.value
    }
}

/// The words at the bottom of a page: gold ones open something, "Remove Tick" is quiet.
struct BucketLinkStyle: ButtonStyle {
    var isQuiet = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.type(16, .semibold)
            .foregroundStyle(isQuiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accentText))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.5 : 1)
    }
}

/// Keeps a swipe from throwing away what was typed, and asks when the close button is tapped.
private struct AskBeforeClosing: ViewModifier {
    let hasChanges: Bool
    @Binding var isAsking: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(hasChanges)
            .confirmationDialog("Close without saving?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("What you entered here hasn't been saved.")
            }
    }
}

extension View {
    func askBeforeClosing(hasChanges: Bool, isAsking: Binding<Bool>) -> some View {
        modifier(AskBeforeClosing(hasChanges: hasChanges, isAsking: isAsking))
    }

    /// The short sheet of something not done yet, or the full page once it is.
    func bucketSheetSize(isDone: Bool, title: String, short: CGFloat, full: PresentationDetent = .large) -> some View {
        modifier(BucketSheetSize(isDone: isDone, title: title, short: short, full: full))
    }
}

private struct BucketSheetSize: ViewModifier {
    let isDone: Bool
    let title: String
    let short: CGFloat
    let full: PresentationDetent
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        // A long name takes a second line
        let height = (short + (title.count > 24 ? 34 : 0)) * scale
        content.presentationDetents(isDone ? [full, .large] : [.height(height), .large])
    }
}
