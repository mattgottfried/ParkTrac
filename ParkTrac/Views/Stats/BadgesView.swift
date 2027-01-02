import SwiftUI
import SwiftData

private extension BadgeDefinition {
    /// How to earn it in one short line, where the full wording is long
    var shortHow: String {
        switch id {
        case "universal_vip":      return "Stay at Portofino Bay, Hard Rock or Royal Pacific"
        case "bicoastal":          return "Visit a restaurant at Disney and at Universal"
        case "first_ride_log":     return "Tap Rode It on any ride"
        case "century_rider":      return "Log 100 rides"
        case "ride_repeat":        return "Ride the same thing 10 times"
        case "early_bird":         return "Ride before 9 AM with a wait of 15 min or less"
        case "night_owl":          return "Ride at 9 PM or later"
        case "short_wait_streak":  return "Log 10 rides with a wait of 15 min or less"
        case "beat_the_wait":      return "Time a wait that's 20 min shorter than the sign"
        case "rope_dropper":       return "Ride within 15 min of opening, 5 times"
        case "deal_hunter":        return "Log 10 rides while they're a Good Time to Ride"
        case "marathoner":         return "Log 15 rides in one day"
        case "coaster_collector":  return "Ride every coaster at one resort, over any number of trips"
        case "world_traveler":     return "Ride at Disney, Universal and SeaWorld"
        case "park_completionist": return "Visit every park at a resort in one trip"
        case "penny_pincher":      return "Get back what you paid for a pass"
        default:                   return howToEarn.hasSuffix(".") ? String(howToEarn.dropLast()) : howToEarn
        }
    }
}

struct BadgesView: View {
    @Query private var allRestaurants: [BucketRestaurant]
    @Query private var allHotels: [HotelStay]
    @Query private var allRideLogs: [RideLog]
    @State private var selectedBadge: BadgeDefinition?

    private static let toEarnShown = 3, earnedShown = 8

    var body: some View {
        // Each badge checks your whole history, so ask each one once
        let restaurants = allRestaurants.filter(\.countsTowardList)
        let earnedIds = Set(allBadges.filter { $0.isEarned(restaurants, allHotels, allRideLogs) }.map(\.id))
        let earned = allBadges.filter { earnedIds.contains($0.id) }
        let toEarn = allBadges.filter { !earnedIds.contains($0.id) }
        LookBackPage(title: "Badges") {
            HeroPanel {
                LookBackEyebrow("Badges earned")
                LookBackCount(value: "\(earned.count)", word: "of \(allBadges.count)", wordSize: 18)
                ThinBar(fraction: Double(earned.count) / Double(max(allBadges.count, 1)), fill: Theme.gold, track: .white.opacity(0.2))
                Text("Counts all three resorts").type(13.5).opacity(0.85)
            }
            if !toEarn.isEmpty {
                VStack(alignment: .leading, spacing: 11) {
                    CardTitle(title: "Still to earn") {
                        if toEarn.count > Self.toEarnShown {
                            NavigationLink("See All \(toEarn.count)") { BadgeListPage(title: "Still to Earn", badges: toEarn, isEarned: false) }
                        }
                    }
                    BadgeRows(badges: Array(toEarn.prefix(Self.toEarnShown)), isEarned: false) { selectedBadge = $0 }
                }
                .cardStyle()
            }
            if !earned.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle(title: "Earned") {
                        if earned.count > Self.earnedShown {
                            NavigationLink("See All \(earned.count)") { BadgeListPage(title: "Earned", badges: earned, isEarned: true) }
                        }
                    }
                    EarnedGrid(badges: Array(earned.prefix(Self.earnedShown))) { selectedBadge = $0 }
                }
                .cardStyle()
            }
        }
        .sheet(item: $selectedBadge) { BadgeDetailView(badge: $0, isEarned: earnedIds.contains($0.id)) }
    }
}

// MARK: - Every badge of one kind

private struct BadgeListPage: View {
    let title: String
    let badges: [BadgeDefinition]
    let isEarned: Bool
    @State private var selectedBadge: BadgeDefinition?

    var body: some View {
        LookBackPage(title: title) {
            VStack(alignment: .leading, spacing: 11) {
                BadgeRows(badges: badges, isEarned: isEarned) { selectedBadge = $0 }
            }
            .cardStyle()
        }
        .sheet(item: $selectedBadge) { BadgeDetailView(badge: $0, isEarned: isEarned) }
    }
}

private struct BadgeRows: View {
    let badges: [BadgeDefinition]
    let isEarned: Bool
    let open: (BadgeDefinition) -> Void

    var body: some View {
        ForEach(badges) { badge in
            Button { open(badge) } label: {
                HStack(spacing: 12) {
                    BadgeCircle(symbol: badge.systemImage, isEarned: isEarned, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(badge.title).type(16.5, .semibold)
                        Text(isEarned ? badge.description : badge.shortHow).type(13.5).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            if badge.id != badges.last?.id { RowDivider(inset: 54) }
        }
    }
}

private struct EarnedGrid: View {
    let badges: [BadgeDefinition]
    let open: (BadgeDefinition) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4)
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(badges) { badge in
                Button { open(badge) } label: {
                    VStack(spacing: 6) {
                        BadgeCircle(symbol: badge.systemImage, isEarned: true, size: 54)
                        Text(badge.title).type(12.5, .semibold).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(badge.title)
            }
        }
    }
}

private struct BadgeCircle: View {
    let symbol: String
    let isEarned: Bool
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(isEarned ? AnyShapeStyle(WaitsPalette.onGold) : AnyShapeStyle(.secondary))
            .frame(width: size, height: size)
            .background(isEarned ? Theme.gold : Color.primary.opacity(0.06), in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - One badge

private struct BadgeDetailView: View {
    let badge: BadgeDefinition
    let isEarned: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: badge.title, subtitle: isEarned ? badge.description : "Not earned yet") {
            BadgeCircle(symbol: badge.systemImage, isEarned: isEarned, size: 96).frame(maxWidth: .infinity)
            if isEarned {
                HStack(spacing: 8) {
                    TickMark(isOn: true)
                    Text("Earned").type(17, .semibold)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    CardTitle("How to earn it")
                    Text(badge.shortHow).type(16).fixedSize(horizontal: false, vertical: true)
                }
                .cardStyle()
            }
        } footer: {
            Button("Done") { dismiss() }.buttonStyle(.wideGold)
        }
        .presentationDetents([.medium, .large])
    }
}
