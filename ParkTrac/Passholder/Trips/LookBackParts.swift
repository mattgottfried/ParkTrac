import SwiftUI

// Small parts shared by the looking-back pages: My Dining, Visit History, Ride Counter, Badges,
// Recaps, Stats and the Crowd Calendar.

/// A page of cards that scrolls, under its title row
struct LookBackPage<Content: View>: View {
    let title: String
    var spacing: CGFloat = 14
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.section)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .pageTitle(title)
    }
}

/// One fact: a small symbol and a plain sentence
struct LookBackFact: View {
    let symbol: String
    let text: String
    var tint: Color = Theme.accentText

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).type(14, .semibold).foregroundStyle(tint).frame(width: 20).accessibilityHidden(true)
            Text(text).type(15).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A figure over its label, for a row of them on a white card
struct LookBackFigure: View {
    let value: String
    let label: String
    var symbol: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).type(20).foregroundStyle(Theme.accent).accessibilityHidden(true) }
                Text(value).type(25, .bold, .rounded).monospacedDigit()
            }
            Text(label).type(13.5).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The gold line at the top of a navy card
struct LookBackEyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).type(15, .semibold).foregroundStyle(Theme.gold) }
}

/// "12 times": a large figure with its word beside it
struct LookBackCount: View {
    let value: String
    let word: String
    var size: CGFloat = 38
    var wordSize: CGFloat = 17

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(value).type(size, .bold, .rounded).monospacedDigit()
            Text(word).type(wordSize).opacity(0.85)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A park day that opens: the day, its parks, and how many rides
struct LookBackDayRow: View {
    let title: String
    let parks: String
    let count: String

    var body: some View {
        CardRow(title: title, detail: parks) {
            HStack(spacing: 8) {
                Text(count).type(15).foregroundStyle(.secondary).lineLimit(1)
                RowChevron()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Nothing here yet, and what to do about it
struct LookBackEmpty: View {
    let symbol: String
    let title: String
    let detail: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardRow(symbol: symbol, title: title) { EmptyView() }
            Text(detail).type(15).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let button { Button(button, action: action).buttonStyle(.wideGold) }
        }
        .cardStyle()
    }
}

/// Parky's credit, wherever its data shows
struct LookBackCredit: View {
    var body: some View {
        Link(destination: ParkyCredit.url) {
            Text(ParkyCredit.text).type(13.5, .semibold).foregroundStyle(Theme.accentText)
                .padding(.vertical, 12).contentShape(Rectangle()).padding(.vertical, -12)
        }
    }
}

/// Days and counts in words
enum LookBackWords {
    /// "Today", "Yesterday", "Friday, January 1", with the year once it's about a year ago
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return "Tomorrow" }
        if abs(now.timeIntervalSince(date)) > 300 * 86_400 { return date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()) }
        return long(date)
    }

    /// "Friday, January 1"
    static func long(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide).month(.wide).day()) }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "1 ride", "6 rides"
    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }
}
