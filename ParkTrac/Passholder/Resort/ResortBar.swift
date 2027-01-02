import SwiftUI

extension ParkGroup {
    /// One word, for the switcher
    var tabName: String {
        switch self {
        case .disney:    return "Disney"
        case .universal: return "Universal"
        case .seaworld:  return "SeaWorld"
        }
    }

    /// Each resort's own hero cards: Disney navy and gold, Universal charcoal, SeaWorld teal and coral.
    var heroPalette: HeroPalette {
        switch self {
        case .disney:
            return .navy
        case .universal:
            return HeroPalette(deep: Color(red: 0.05, green: 0.04, blue: 0.08), base: Color(red: 0.11, green: 0.10, blue: 0.15),
                               light: Color(red: 0.20, green: 0.17, blue: 0.26), middle: Color(red: 0.16, green: 0.13, blue: 0.24),
                               water: Color(red: 0.28, green: 0.17, blue: 0.38), glow: Theme.gold)
        case .seaworld:
            return HeroPalette(deep: Color(red: 0.00, green: 0.15, blue: 0.22), base: Color(red: 0.00, green: 0.25, blue: 0.34),
                               light: Color(red: 0.02, green: 0.33, blue: 0.42), middle: Color(red: 0.00, green: 0.32, blue: 0.40),
                               water: Color(red: 0.00, green: 0.42, blue: 0.47), glow: Color(red: 1.00, green: 0.55, blue: 0.40))
        }
    }

    /// The switcher's color for the area you're in
    var areaColor: Color {
        switch self {
        case .disney:    return Color(light: Color(red: 0.04, green: 0.18, blue: 0.42), dark: Color(red: 0.16, green: 0.36, blue: 0.68))
        case .universal: return Color(light: Color(red: 0.16, green: 0.12, blue: 0.24), dark: Color(red: 0.36, green: 0.27, blue: 0.50))
        case .seaworld:  return Color(light: Color(red: 0.00, green: 0.37, blue: 0.47), dark: Color(red: 0.00, green: 0.43, blue: 0.53))
        }
    }
}

/// The three areas of the app, above every tab. Picking one changes every screen to that resort.
struct ResortBar: View {
    @Environment(AppState.self) private var appState
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(ParkGroup.allCases) { segment($0) }
            }
            .padding(3)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline))
            Button { DeepLinkRouter.shared.open(.settings) } label: {
                Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(Theme.accentText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile and Settings")
            .accessibilityIdentifier("profileButton")
        }
        .padding(.leading, Theme.Space.gutter)
        .padding(.trailing, 8)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: appState.selectedResort)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resort")
    }

    private func segment(_ resort: ParkGroup) -> some View {
        let isSelected = appState.selectedResort == resort
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { DeepLinkRouter.shared.enter(resort, appState: appState) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: resort.systemImage).font(.caption)
                Text(resort.tabName).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isSelected ? Color.white : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background {
                if isSelected { Capsule().fill(resort.areaColor).matchedGeometryEffect(id: "area", in: highlight) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resort.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("resort-\(resort.tabName)")
    }
}

extension SavingsBook {
    /// Only one resort's records and passes
    func only(_ resort: ParkGroup) -> SavingsBook {
        var book = self
        book.visits.removeAll { $0.resort != resort.rawValue }
        book.purchases.removeAll { $0.resort != resort.rawValue }
        book.passes.removeAll { $0.resort != resort.rawValue }
        return book
    }
}

extension SavingsMilestone {
    /// Every resort can have its own "10 visits", so what's been put away is kept per resort
    func seenKey(at resort: ParkGroup) -> String { "\(resort.rawValue)|\(id)" }
}
