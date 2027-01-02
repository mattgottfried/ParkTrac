import SwiftUI
import SwiftData

/// The kinds of hotel each resort has
enum HotelKind {
    static func all(at resort: ParkGroup) -> [String] {
        switch resort {
        case .disney:         return ["Value", "Moderate", "Deluxe", "Disney Vacation Club"]
        case .universal:      return ["Premier", "Preferred", "Standard"]
        case .seaworld:       return ["Official Hotel", "Hotel Partner"]   // SeaWorld's own names; none on site
        }
    }

    /// In the order of the chips
    static func chips(at resort: ParkGroup) -> [String] {
        resort == .disney ? ["Value", "Deluxe", "Moderate", "Disney Vacation Club"] : all(at: resort)
    }

    /// Campgrounds, partner hotels and the like, which are in none of the kinds above
    static let other = "Other"

    static func of(_ tier: String, at resort: ParkGroup) -> String { all(at: resort).contains(tier) ? tier : other }

    /// "Disney's Animal Kingdom Villas, Kidani Village". Only for showing.
    static func fullName(_ name: String) -> String { name.replacingOccurrences(of: " – ", with: ", ") }

    /// The list leaves out "Disney's" in front, which every one of them has
    static func listName(_ name: String) -> String {
        let name = fullName(name)
        return name.hasPrefix("Disney's ") ? String(name.dropFirst(9)) : name
    }
}

struct HotelListView: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query(sort: \HotelStay.hotelName) private var allHotels: [HotelStay]
    @State private var selectedHotel: HotelStay?
    @State private var visitedFilter: BucketVisitedFilter = .all
    /// A kind, or `HotelKind.other`
    @State private var kind: String?
    @State private var sortOrder: BucketSortOrder = .name
    @State private var showAddSheet = false

    private var resortHotels: [HotelStay] {
        allHotels.filter { $0.resort == appState.selectedResort.rawValue }
    }

    private func filtered(_ hotels: [HotelStay]) -> [HotelStay] {
        let resort = appState.selectedResort
        let matches = hotels
            .filter {
                switch visitedFilter {
                case .all: return true
                case .visited: return $0.isVisited
                case .notVisited: return !$0.isVisited
                }
            }
            .filter { kind == nil || HotelKind.of($0.tier, at: resort) == kind }

        switch sortOrder {
        case .name:
            return matches.sorted(byKey: { HotelKind.listName($0.hotelName) }) { $0.localizedCompare($1) == .orderedAscending }
        case .rating:
            return matches.sorted(byKey: { $0.averageRating ?? -1 }, >)
        case .dateVisited:
            return matches.sorted(byKey: { $0.checkIn ?? .distantPast }, >)
        }
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resort = appState.selectedResort
        let resortHotels = resortHotels
        let filtered = filtered(resortHotels)
        let hasOther = resortHotels.contains { HotelKind.of($0.tier, at: resort) == HotelKind.other }
        let kinds = HotelKind.chips(at: resort) + (hasOther ? [HotelKind.other] : [])
        List {
            Section {
                BucketListTop(tab: $selectedTab, resort: resort).onPage()
                chips(kinds).onPage()
                if filtered.isEmpty { nothing(isListEmpty: resortHotels.isEmpty).onPage() }
            }
            if !filtered.isEmpty {
                Section {
                    ForEach(filtered) { hotel in
                        Button { selectedHotel = hotel } label: { HotelRow(hotel: hotel) }
                            .bucketListRow()
                    }
                }
            }
        }
        .bucketList()
        .pageTitle("Bucket List") {
            filterMenu(kinds)
            Button { showAddSheet = true } label: { RoundButtonLabel("plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add hotel")
        }
        .onChange(of: appState.selectedResort) { _, _ in kind = nil }
        .sheet(item: $selectedHotel) { HotelDetailView(hotel: $0) }
        .sheet(isPresented: $showAddSheet) { AddHotelSheet(resort: appState.selectedResort) }
    }

    private func chips(_ kinds: [String]) -> some View {
        ChipRow {
            ChoiceChip(title: "Not Stayed", isSelected: visitedFilter == .notVisited) { visitedFilter = visitedFilter == .notVisited ? .all : .notVisited }
            ChoiceChip(title: "Stayed", isSelected: visitedFilter == .visited) { visitedFilter = visitedFilter == .visited ? .all : .visited }
            ForEach(kinds, id: \.self) { value in
                ChoiceChip(title: value == "Disney Vacation Club" ? "Vacation Club" : value, isSelected: kind == value) { kind = kind == value ? nil : value }
            }
        }
    }

    /// Gold when the order isn't the usual one; the chips show the rest
    private func filterMenu(_ kinds: [String]) -> some View {
        Menu {
            Picker("Show", selection: $visitedFilter) {
                ForEach(BucketVisitedFilter.allCases, id: \.self) { Text($0.title("Stayed")).tag($0) }
            }
            Picker("Kind", selection: $kind) {
                Text("All Kinds").tag(String?.none)
                ForEach(kinds, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            Picker("Sort By", selection: $sortOrder) {
                ForEach(BucketSortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        } label: {
            RoundButtonLabel("line.3.horizontal.decrease", isOn: sortOrder != .name)
        }
        .accessibilityLabel("Filter and sort")
    }

    @ViewBuilder
    private func nothing(isListEmpty: Bool) -> some View {
        if isListEmpty {
            BucketEmptyNote(title: "No Hotels Yet", symbol: "bed.double",
                            text: "Add hotels you've stayed at or want to try at \(appState.selectedResort.shortName).",
                            button: "Add Hotel", isGold: true) { showAddSheet = true }
        } else {
            BucketEmptyNote(title: "No Matches", symbol: "line.3.horizontal.decrease.circle",
                            text: "No hotels match the current filters.", button: "Clear Filters") {
                visitedFilter = .all
                kind = nil
            }
        }
    }
}

private struct HotelRow: View {
    let hotel: HotelStay

    var body: some View {
        let isStayed = hotel.isVisited
        let nights = isStayed ? hotel.nightsStayed : nil
        BucketRow(isDone: isStayed, state: isStayed ? "Stayed" : "Not stayed", title: HotelKind.listName(hotel.hotelName),
                  detail: BucketText.joined([hotel.tier, isStayed ? hotel.checkIn.map(BucketText.day) : nil, nights.map(BucketText.nights)]),
                  rating: hotel.averageRating)
    }
}

// MARK: - Add Custom Hotel

private struct AddHotelSheet: View {
    let resort: ParkGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var saveFailure: SaveFailure?
    @State private var isAskingToClose = false
    @State private var name = ""
    @State private var tier: String

    init(resort: ParkGroup) {
        self.resort = resort
        _tier = State(initialValue: HotelKind.all(at: resort).first ?? "")
    }

    private var hasChanges: Bool { !BucketText.trimmed(name).isEmpty }

    var body: some View {
        SheetPage(title: "Add a Hotel", subtitle: BucketText.addingTo(resort),
                  onClose: { if hasChanges { isAskingToClose = true } else { dismiss() } }) {
            TextField("Name", text: $name).fieldBox()
            CardTitle("What kind?")
            WrappingRow {
                ForEach(HotelKind.all(at: resort), id: \.self) { kind in
                    ChoiceChip(title: kind, isSelected: tier == kind) { tier = kind }
                }
            }
        } footer: {
            Button("Add to Bucket List", action: save).buttonStyle(.wideGold).disabled(!hasChanges)
        }
        .askBeforeClosing(hasChanges: hasChanges, isAsking: $isAskingToClose)
        .saveFailureAlert($saveFailure)
        .presentationDetents([.fraction(0.5), .large])
    }

    private func save() {
        let hotel = HotelStay(hotelName: BucketText.trimmed(name), resort: resort.rawValue, tier: tier)
        do {
            try context.insertAndSave(hotel)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your hotel", error) { save() }
        }
    }
}
