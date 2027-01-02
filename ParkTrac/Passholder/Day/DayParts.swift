import SwiftUI

// Small pieces shared by My Day, a day's own page and the sheets that add to them.

/// Words the day screens have in common.
enum DayWords {
    /// "Matt, Heather and Chris"
    static func names(_ names: [String]) -> String {
        let clean = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard clean.count > 1, let last = clean.last else { return clean.first ?? "" }
        return clean.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "1 hr 10 min", "45 min"
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "3–5 PM" → "3 to 5 PM"
    static func spelledOut(_ range: String) -> String { range.replacingOccurrences(of: "–", with: " to ") }

    static func longDay(_ day: Date) -> String { day.formatted(.dateTime.weekday(.wide).month(.wide).day()) }

    static func symbol(kind: String) -> String? {
        switch kind {
        case "ride":      return nil
        case "show":      return "theatermasks.fill"
        case "dining":    return "fork.knife"
        case "break":     return "cup.and.saucer.fill"
        case "ll", "aap": return "bolt.fill"
        default:          return "note.text"
        }
    }

    static func name(kind: String) -> String {
        switch kind {
        case "ride":      return "Ride"
        case "show":      return "Show"
        case "dining":    return "Dining"
        case "break":     return "Break"
        case "ll", "aap": return "Return time"
        default:          return "Note"
        }
    }
}

/// Parky's credit link, which must sit on every page with its waits or buses
struct DayCredit: View {
    var body: some View {
        Link(ParkyCredit.text, destination: ParkyCredit.url)
            .type(13.5, .semibold).foregroundStyle(Theme.accentText).buttonStyle(.plain)
    }
}

/// The gold tick for choosing something (the green `TickMark` is for done)
struct DayPickTick: View {
    let isOn: Bool
    var body: some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 24))
            .foregroundStyle(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

/// A ride's wait, or why it has none, on a square
struct DayRideSquare: View {
    let ride: DisplayRide
    var size: CGFloat = 42

    private var word: String {
        switch ride.status {
        case "DOWN":          return "Down"
        case "REFURBISHMENT": return "Refurb"
        case "UNKNOWN":       return "No signal"
        default:              return ride.isUnposted ? "No info" : ride.isOperating ? "Open" : "Closed"
        }
    }

    var body: some View {
        if ride.isOperating, let minutes = ride.waitMinutes {
            WaitSquare(minutes: minutes, size: size)
        } else {
            Text(word)
                .font(.system(size: size * 0.28, weight: .bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                .foregroundStyle(.white)
                .padding(2)
                .frame(width: size, height: size)
                .background(.gray, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        }
    }
}

/// When, what, a line of detail, and something at the far side
struct DayTimeRow<Trailing: View>: View {
    let time: String
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing
    @ScaledMetric(relativeTo: .subheadline) private var timeWidth: CGFloat = 74
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(time).type(15, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.accentText).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: isLarge ? nil : timeWidth, alignment: .leading)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).type(16, .semibold).lineLimit(2)
                    if let detail, !detail.isEmpty { Text(detail).type(13.5).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 4)
                trailing
            }
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .alignmentGuide(.listRowSeparatorLeading) { _ in isLarge ? 0 : timeWidth + 10 }
    }
}

/// The symbol at the far side of a show, a meal or a note
struct DayKindSymbol: View {
    let kind: String
    var body: some View {
        if let symbol = DayWords.symbol(kind: kind) {
            Image(systemName: symbol).type(16, .semibold).foregroundStyle(Theme.accentText).frame(width: 40).accessibilityHidden(true)
        }
    }
}

extension View {
    /// The space around a row in a `cardList` card
    func dayRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
            .listRowBackground(Theme.card)
    }

    /// The first row of a card: its title
    func dayTitleRow() -> some View { dayRow(top: 14, bottom: 2).listRowSeparator(.hidden) }
}
