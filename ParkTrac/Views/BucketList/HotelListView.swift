import SwiftUI
import SwiftData

struct HotelListView: View {
    @Binding var selectedTab: BucketTab
    @Environment(AppState.self) private var appState
    @Query(sort: \HotelStay.hotelName) private var allHotels: [HotelStay]
    @State private var selectedHotel: HotelStay?
    @State private var visitedFilter: BucketVisitedFilter = .all
    @State private var tierFilter: String?
    @State private var sortOrder: BucketSortOrder = .name
    @State private var showAddSheet = false

    static func tiers(for resort: ParkGroup) -> [String] {
        switch resort {
        case .disney:         return ["Value", "Moderate", "Deluxe", "Disney Vacation Club"]
        case .universal:      return ["Premier", "Preferred", "Standard"]
        case .seaworld:       return ["Official Hotel", "Hotel Partner"]   // SeaWorld's own names; none on site
        }
    }

    private var resortHotels: [HotelStay] {
        allHotels.filter { $0.resort == appState.selectedResort.rawValue }
    }

    private func filtered(_ hotels: [HotelStay]) -> [HotelStay] {
        let matches = hotels
            .filter {
                switch visitedFilter {
                case .all: return true
                case .visited: return $0.isVisited
                case .notVisited: return !$0.isVisited
                }
            }
            .filter { tierFilter == nil || $0.tier == tierFilter }

        switch sortOrder {
        case .name:
            return matches.sorted(byKey: \.hotelName) { $0.localizedCompare($1) == .orderedAscending }
        case .rating:
            return matches.sorted(byKey: { $0.averageRating ?? -1 }, >)
        case .dateVisited:
            return matches.sorted(byKey: { $0.checkIn ?? .distantPast }, >)
        }
    }

    private var hasActiveFilters: Bool {
        visitedFilter != .all || tierFilter != nil || sortOrder != .name
    }

    var body: some View {
        // Worked out once per redraw, not at each place they're used
        let resortHotels = resortHotels
        let filtered = filtered(resortHotels)
        List {
            BucketListHeader(selectedTab: $selectedTab)

            hotelStatsStrip(resortHotels)
                .padding(.bottom, 8)
                .bucketHeaderRow()

            if resortHotels.isEmpty {
                ContentUnavailableView {
                    Label("No Hotels Yet", systemImage: "bed.double")
                } description: {
                    Text("Add hotels you've stayed at or want to try at \(appState.selectedResort.shortName).")
                } actions: {
                    Button("Add Hotel") { showAddSheet = true }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
                .bucketHeaderRow()
            } else if filtered.isEmpty {
                ContentUnavailableView {
                    Label("No Matches", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("No hotels match the current filters.")
                } actions: {
                    Button("Clear Filters") {
                        visitedFilter = .all
                        tierFilter = nil
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
                .bucketHeaderRow()
            } else {
                ForEach(filtered) { hotel in
                    HotelRow(hotel: hotel)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedHotel = hotel }
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .canvasBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Show", selection: $visitedFilter) {
                        ForEach(BucketVisitedFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Tier", selection: $tierFilter) {
                        Text("All Tiers").tag(String?.none)
                        ForEach(Self.tiers(for: appState.selectedResort), id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(BucketSortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: hasActiveFilters
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Filter and sort")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add hotel")
            }
        }
        .onChange(of: appState.selectedResort) { _, _ in tierFilter = nil }
        .sheet(item: $selectedHotel) { HotelDetailView(hotel: $0) }
        .sheet(isPresented: $showAddSheet) {
            AddHotelSheet(resort: appState.selectedResort)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Stats strip

    private func hotelStatsStrip(_ hotels: [HotelStay]) -> some View {
        let counts = VisitedCount.byGroup(hotels, group: \.tier, isVisited: \.isVisited)
        let cards: [(label: String, tiers: [String], color: Color)] = switch appState.selectedResort {
        case .disney:
            [("Deluxe / DVC", ["Deluxe", "Disney Vacation Club"], .purple),
             ("Moderate", ["Moderate"], .orange),
             ("Value", ["Value"], .green)]
        case .universal:
            [("Premier", ["Premier"], .purple), ("Preferred", ["Preferred"], .orange), ("Standard", ["Standard"], .green)]
        case .seaworld:
            Self.tiers(for: .seaworld).map { ($0, [$0], .purple) }
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(cards, id: \.label) { card in
                    let tiers = card.tiers.compactMap { counts[$0] }
                    hotelStatCard(label: card.label, visited: tiers.map(\.visited).reduce(0, +),
                                  total: tiers.map(\.total).reduce(0, +), color: card.color)
                }
            }
            .padding(.horizontal)
        }
    }

    private func hotelStatCard(label: String, visited: Int, total: Int, color: Color) -> some View {
        let pct = total > 0 ? Int((Double(visited) / Double(total) * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("\(visited) / \(total)")
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text("\(pct)%")
                .font(.caption2)
                .foregroundStyle(color.opacity(0.8))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct HotelRow: View {
    let hotel: HotelStay

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: hotel.isVisited ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(hotel.isVisited ? Color.purple : Color.secondary)
                .font(.title3)

            VStack(alignment: .leading, spacing: 3) {
                Text(hotel.hotelName)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(hotel.isVisited, color: .secondary)
                HStack(spacing: 6) {
                    Text(hotel.resort)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(hotel.tier)
                        .font(.caption)
                        .foregroundStyle(tierColor(hotel.tier))
                }
                if hotel.isVisited, let checkIn = hotel.checkIn, let nights = hotel.nightsStayed {
                    Text("\(checkIn, style: .date) · \(nights) night\(nights == 1 ? "" : "s")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if hotel.isVisited, let avg = hotel.averageRating {
                StarDisplayView(rating: avg)
            }
        }
        .padding(.vertical, 4)
    }

    private func tierColor(_ tier: String) -> Color {
        switch tier {
        case "Deluxe", "Premier":    return .purple
        case "Disney Vacation Club": return .blue
        case "Preferred":            return .green
        case "Moderate", "Standard": return .orange
        default:                     return .gray
        }
    }
}

// MARK: - Add Custom Hotel

private struct AddHotelSheet: View {
    let resort: ParkGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var saveFailure: SaveFailure?
    @State private var name = ""
    @State private var tier: String

    init(resort: ParkGroup) {
        self.resort = resort
        _tier = State(initialValue: HotelListView.tiers(for: resort).first ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Hotel") {
                    TextField("Name", text: $name)
                }
                Section {
                    Picker("Tier", selection: $tier) {
                        ForEach(HotelListView.tiers(for: resort), id: \.self) { Text($0) }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("Tier")
                } footer: {
                    Text("Added to your \(resort.rawValue) bucket list.")
                }
            }
            .navigationTitle("Add Hotel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .saveFailureAlert($saveFailure)
        }
    }

    private func save() {
        let hotel = HotelStay(
            hotelName: name.trimmingCharacters(in: .whitespaces),
            resort: resort.rawValue,
            tier: tier
        )
        do {
            try context.insertAndSave(hotel)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your hotel", error) { save() }
        }
    }
}
