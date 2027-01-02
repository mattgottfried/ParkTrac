import ActivityKit
import AppIntents
import WidgetKit
import SwiftUI

// MARK: - Colors

/// The Dynamic Island's accent, from the resort (`ThrillTrackActivityAttributes.resortRaw`, the app's
/// `ParkGroup.rawValue`). Unknown / missing → white.
private struct ResortPalette {
    let accent: Color

    init(_ resortRaw: String?) {
        switch resortRaw {
        case "Walt Disney World": accent = Color(red: 1.0, green: 0.82, blue: 0.35)
        case "Universal Orlando": accent = Color(red: 0.72, green: 0.95, blue: 0.30)
        case "SeaWorld Orlando":  accent = Color(red: 1.0, green: 0.62, blue: 0.45)
        default:                  accent = .white
        }
    }
}

/// Glyph and tap target per activity type. The tap targets mirror `DeepLink` in the app
/// (ParkTrac/Services/DeepLinkRouter.swift), which the widget doesn't compile.
private struct ActivityKind {
    let glyph: String
    let url: URL?

    init(_ attributes: ThrillTrackActivityAttributes) {
        switch attributes.mode {
        case .returnTime:
            glyph = ["DAS", "AAP", "RAP"].contains(attributes.label) ? "figure.roll" : "bolt.fill"
            url = URL(string: "thrilltrack://plan")
        case .waitTimer:
            glyph = "stopwatch.fill"
            url = URL(string: "thrilltrack://timer")
        case .dining:
            glyph = "fork.knife"
            url = URL(string: "thrilltrack://dining")
        case .ropeDrop:
            glyph = "sunrise.fill"
            url = URL(string: "thrilltrack://waittimes")
        case .nextBooking:
            glyph = "clock.badge.checkmark.fill"
            url = URL(string: "thrilltrack://plan")
        case .parkDay:
            glyph = "sparkles"
            url = URL(string: "thrilltrack://plan")
        }
    }
}

/// Same thresholds as the app's `waitTimeColor` (WaitTimeColor.swift)
private func waitColor(_ minutes: Int) -> Color {
    if minutes < 30 { return .green }
    if minutes < 60 { return Color(red: 1, green: 0.75, blue: 0) }
    return .red
}

private func timeText(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

private func isAccessPass(_ a: ThrillTrackActivityAttributes) -> Bool {
    a.mode == .returnTime && ["DAS", "AAP", "RAP"].contains(a.label)
}

// MARK: - Widget

struct TrillTrackWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ThrillTrackActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(LockLook.follow { $0.page })
                .activitySystemActionForegroundColor(LockLook.follow { $0.goldText })
                .widgetURL(ActivityKind(context.attributes).url)
        } dynamicIsland: { context in
            let palette = ResortPalette(context.attributes.resortRaw)
            let kind = ActivityKind(context.attributes)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if context.attributes.mode == .parkDay, let wait = context.state.stopWait {
                        WaitBadge(wait: wait, size: 46)
                    } else {
                        Image(systemName: kind.glyph)
                            .font(.title3)
                            .foregroundStyle(palette.accent)
                            .frame(width: 46, height: 46)
                            .background(palette.accent.opacity(0.18), in: Circle())
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.attributes.mode != .parkDay {
                        BigTime(context: context, size: 26)
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: 110, alignment: .trailing)
                    } else if let progress = context.state.progressText {
                        Text(progress)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.mode == .parkDay
                             ? (context.state.stopTitle ?? context.attributes.title)
                             : context.attributes.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(ActivityText.caption(context))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if context.attributes.mode == .parkDay {
                            ThenRow(stops: Array((context.state.upcoming ?? []).dropFirst()))
                        } else {
                            ProgressBar(context: context, tint: palette.accent)
                        }
                        ActionButtons(context: context, tint: palette.accent)
                    }
                }
            } compactLeading: {
                if context.attributes.mode == .parkDay, let wait = context.state.stopWait {
                    Text("\(wait)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(waitColor(wait))
                } else {
                    Image(systemName: kind.glyph).foregroundStyle(palette.accent)
                }
            } compactTrailing: {
                if context.attributes.mode == .parkDay {
                    Image(systemName: "sparkles").foregroundStyle(palette.accent)
                } else {
                    BigTime(context: context, size: 13)
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: 52)
                }
            } minimal: {
                Image(systemName: kind.glyph).foregroundStyle(palette.accent)
            }
            .widgetURL(kind.url)
            .keylineTint(palette.accent)
        }
    }
}

// MARK: - Text

private enum ActivityText {
    /// One line under the big number
    static func caption(_ context: ActivityViewContext<ThrillTrackActivityAttributes>) -> String {
        let a = context.attributes
        let s = context.state
        switch a.mode {
        case .parkDay:
            return s.stopDetail ?? a.title
        case .waitTimer:
            if let posted = s.postedMinutes, posted > 0 { return "in line · posted \(posted) min" }
            return "in line"
        case .returnTime:
            if isAccessPass(a) {
                guard let end = s.countdownEnd else { return "valid until park close" }
                return end > .now ? "until you can return · \(timeText(end))" : "ride any time"
            }
            guard let end = s.countdownEnd else { return a.label }
            if let start = s.windowStart, start > .now {
                return "until your window closes · opens \(timeText(start))"
            }
            return end > .now ? "until your window closes · \(timeText(end))" : "window closed"
        case .dining:
            return s.countdownEnd.map { $0 > .now ? "until your reservation · \(timeText($0))" : "reservation time" } ?? ""
        case .ropeDrop:
            return s.countdownEnd.map { $0 > .now ? "until the park opens · \(timeText($0))" : "the park is open" } ?? ""
        case .nextBooking:
            return s.countdownEnd.map { $0 > .now ? "until you can book again · \(timeText($0))" : "you can book now" } ?? ""
        }
    }

    /// Big text once a countdown has run out
    static func done(_ a: ThrillTrackActivityAttributes) -> String {
        if isAccessPass(a) { return "Ready" }
        switch a.mode {
        case .dining: return "Now"
        case .ropeDrop: return "Open!"
        case .nextBooking: return "Book now"
        default: return "Closed"
        }
    }
}

// MARK: - Lock Screen

/// The app's light look and its dark one. The widget doesn't compile `Theme`, so these repeat it.
private struct LockLook {
    let page, button, ink, soft, track, goldText, star, green, red: Color
    static let gold = Color(red: 0.961, green: 0.761, blue: 0.380)
    static let onGold = Color(red: 0.220, green: 0.141, blue: 0.039)

    static let light = LockLook(page: Color(red: 0.953, green: 0.949, blue: 0.933), button: .white, ink: .black,
                                soft: .black.opacity(0.58), track: .black.opacity(0.1),
                                goldText: Color(red: 0.60, green: 0.39, blue: 0.07), star: Color(red: 0.76, green: 0.52, blue: 0.12),
                                green: Color(red: 0.08, green: 0.49, blue: 0.33), red: Color(red: 0.72, green: 0.22, blue: 0.19))
    static let dark = LockLook(page: Color(red: 0.035, green: 0.045, blue: 0.07), button: Color(red: 0.16, green: 0.18, blue: 0.24), ink: .white,
                               soft: .white.opacity(0.65), track: .white.opacity(0.18),
                               goldText: Color(red: 0.95, green: 0.73, blue: 0.33), star: Color(red: 0.95, green: 0.73, blue: 0.33),
                               green: Color(red: 0.36, green: 0.86, blue: 0.60), red: Color(red: 1.00, green: 0.47, blue: 0.45))

    /// Same thresholds as the app's wait squares
    func wait(_ minutes: Int) -> Color { minutes < 30 ? green : minutes < 60 ? goldText : red }

    /// For what sits behind the card, where there's no view to ask about light or dark
    static func follow(_ pick: @escaping (LockLook) -> Color) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(pick(.dark)) : UIColor(pick(.light)) })
    }
}

/// One line under the name on the Lock Screen
private enum LockText {
    /// "11:20": the day's half is clear from the countdown beside it
    private static func short(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    private static func booking(_ resortRaw: String?) -> String {
        switch resortRaw {
        case "Walt Disney World": return "Disney's app"
        case "Universal Orlando": return "Universal's app"
        case "SeaWorld Orlando":  return "SeaWorld's app"
        default:                  return "the official app"
        }
    }

    static func line(_ a: ThrillTrackActivityAttributes, _ s: ThrillTrackActivityAttributes.ContentState) -> String {
        let end = s.countdownEnd
        let isOver = end.map { $0 <= .now } ?? false
        switch a.mode {
        case .parkDay:
            return s.stopDetail.map(plain) ?? ""
        case .waitTimer:
            if let posted = s.postedMinutes, posted > 0 { return "In line, posted \(posted) min" }
            return "In line"
        case .returnTime:
            guard let end else { return isAccessPass(a) ? "\(a.label), good until the park closes" : a.label }
            if isAccessPass(a) { return isOver ? "\(a.label), ride any time" : "\(a.label), return at \(short(end))" }
            if isOver { return "\(a.label), window closed" }
            if let start = s.windowStart, start > .now { return "\(a.label), \(short(start)) to \(short(end))" }
            return "\(a.label), use by \(short(end))"
        case .dining:
            return end.map { "Reservation at \(timeText($0))" } ?? "Reservation"
        case .ropeDrop:
            if isOver { return "The park is open" }
            return end.map { "Opens at \(timeText($0))" } ?? ""
        case .nextBooking:
            if isOver { return "Check \(booking(a.resortRaw))" }
            return end.map { "About \(short($0)), check \(booking(a.resortRaw))" } ?? ""
        }
    }

    /// "Get in line ~10:44 AM · 9 min walk" → "Get in line at 10:44 AM, 9 min walk"
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "~", with: "at ").replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: "–", with: " to ")
    }
}

/// One card, at most 160 points high: that's all an iPhone allows.
private struct LockScreenView: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = scheme == .dark ? LockLook.dark : LockLook.light
        Group {
            if context.attributes.mode == .parkDay {
                NextStopsCard(context: context, look: look)
            } else {
                CountdownCard(context: context, look: look)
            }
        }
        .foregroundStyle(look.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.page)
    }
}

/// What it is on the left, the time on the right, then a bar and the button.
private struct CountdownCard: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let look: LockLook

    var body: some View {
        let a = context.attributes
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                Image(systemName: ActivityKind(a).glyph)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(look.goldText)
                    .frame(width: 38, height: 38)
                    .background(look.goldText.opacity(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.title).font(.system(size: 18, weight: .bold, design: .serif)).minimumScaleFactor(0.75)
                    Text(LockText.line(a, context.state)).font(.system(size: 14)).foregroundStyle(look.soft).minimumScaleFactor(0.8)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                LockTime(context: context)
            }
            LockBar(context: context, look: look)
            LockButtons(context: context, look: look)
        }
    }
}

/// The ticking time, or the word for when it's done. A ticking text takes all the width it's
/// offered, so it gets a set one.
private struct LockTime: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>

    private var figure: Font { .system(size: 32, weight: .bold, design: .rounded).monospacedDigit() }

    var body: some View {
        let s = context.state
        if context.attributes.mode == .waitTimer {
            if let start = s.startedAt {
                let isLong = Date.now.timeIntervalSince(start) >= 3600
                ticking(Text(start, style: .timer), width: isLong ? 128 : 96)
            }
        } else if let end = s.countdownEnd {
            if end > .now {
                ticking(Text(timerInterval: Date.now...end, countsDown: true), width: end.timeIntervalSinceNow >= 3600 ? 128 : 96)
            } else {
                Text(ActivityText.done(context.attributes)).font(.system(size: 24, weight: .bold, design: .rounded)).lineLimit(1).fixedSize()
            }
        } else {
            Image(systemName: "infinity").font(.system(size: 26, weight: .bold)).accessibilityLabel("No end time")
        }
    }

    private func ticking(_ text: Text, width: CGFloat) -> some View {
        text.font(figure).multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6).frame(width: width, alignment: .trailing)
    }
}

/// Timed returns fill across their window; the stopwatch fills toward the posted wait.
private struct LockBar: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let look: LockLook

    private var span: ClosedRange<Date>? {
        let s = context.state, a = context.attributes
        if a.mode == .returnTime, !isAccessPass(a), let start = s.windowStart, let end = s.countdownEnd, end > start, end > .now {
            return start...end
        }
        if a.mode == .waitTimer, let start = s.startedAt, let posted = s.postedMinutes, posted > 0 {
            return start...start.addingTimeInterval(Double(posted) * 60)
        }
        return nil
    }

    var body: some View {
        if let span {
            ProgressView(timerInterval: span, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(look.star)
                .background(look.track, in: Capsule())
                .scaleEffect(y: 1.5)
                .frame(height: 7)
                .accessibilityHidden(true)
        }
    }
}

/// Park Day: when to go, the next three stops on a line, and Done or Skip.
private struct NextStopsCard: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let look: LockLook

    var body: some View {
        let s = context.state
        let stops = s.upcoming ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                // Rain takes the walk line's place: there's only room for one
                if let rain = s.rainText {
                    Image(systemName: "cloud.rain.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(look.goldText).accessibilityHidden(true)
                    heading(LockText.plain(rain))
                } else {
                    heading(s.stopDetail.map(LockText.plain) ?? context.attributes.title)
                }
                Spacer(minLength: 4)
                if let progress = s.progressText {
                    Text(progress).font(.system(size: 13, weight: .semibold)).foregroundStyle(look.soft).fixedSize()
                }
            }
            if stops.isEmpty {
                // Older payload without the timeline
                Text(s.stopTitle ?? "").font(.system(size: 17, weight: .bold)).lineLimit(1)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                        StopColumn(stop: stop, isNext: index == 0, isLast: index == stops.count - 1, look: look)
                    }
                }
            }
            LockButtons(context: context, look: look)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 17, weight: .bold, design: .serif)).lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct StopColumn: View {
    let stop: ThrillTrackActivityAttributes.UpcomingStop
    let isNext: Bool
    let isLast: Bool
    let look: LockLook

    private var symbol: String {
        switch stop.kind {
        case "dining": return "fork.knife"
        case "show":   return "theatermasks.fill"
        default:       return "cup.and.saucer.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                Circle()
                    .fill(isNext ? look.star : Color.clear)
                    .overlay(Circle().strokeBorder(look.star, lineWidth: 2))
                    .frame(width: 11, height: 11)
                Rectangle().fill(isLast ? Color.clear : look.star.opacity(0.5)).frame(height: 2)
            }
            .accessibilityHidden(true)
            HStack(spacing: 5) {
                Text(stop.time.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                if let wait = stop.wait {
                    Text("\(wait) min").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(look.wait(wait))
                } else {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(look.soft).accessibilityHidden(true)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Text(stop.title).font(.system(size: 13.5, weight: isNext ? .bold : .regular)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The same buttons as the Dynamic Island's, in the app's capsules
private struct LockButtons: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let look: LockLook

    var body: some View {
        let a = context.attributes
        let s = context.state
        switch a.mode {
        case .parkDay:
            if let rideId = s.stopRideId {
                HStack(spacing: 8) {
                    Button(intent: ParkDayDoneIntent(rideId: rideId)) { label("Done") }
                    Button(intent: ParkDaySkipIntent(rideId: rideId)) { label("Skip", isGold: false) }
                }
                .buttonStyle(.plain)
            }
        case .waitTimer:
            if s.startedAt != nil {
                Button(intent: FinishWaitTimerIntent()) { label("I'm On, Log It") }.buttonStyle(.plain)
            }
        case .returnTime:
            if let rideId = a.rideId {
                Button(intent: UsedReturnIntent(rideId: rideId)) { label("Used It") }.buttonStyle(.plain)
            }
        default:
            EmptyView()
        }
    }

    private func label(_ text: String, isGold: Bool = true) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(isGold ? LockLook.onGold : look.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(isGold ? LockLook.gold : look.button, in: Capsule())
            .contentShape(Capsule())
    }
}

/// "Then: Peter Pan 2:55 · Fireworks 3:40" in the expanded island
private struct ThenRow: View {
    let stops: [ThrillTrackActivityAttributes.UpcomingStop]

    var body: some View {
        if !stops.isEmpty {
            Text("Then: " + stops.map { "\($0.title) \(timeText($0.time))" }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Pieces

/// The ticking number: countdown, stopwatch, or the wait for Park Day
private struct BigTime: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let size: CGFloat

    private var font: Font { .system(size: size, weight: .bold, design: .rounded).monospacedDigit() }

    var body: some View {
        let s = context.state
        switch context.attributes.mode {
        case .waitTimer:
            if let start = s.startedAt {
                Text(start, style: .timer).font(font).multilineTextAlignment(.leading)
            }
        case .parkDay:
            if let wait = s.stopWait { Text("\(wait) min").font(font) }
        default:
            if let end = s.countdownEnd, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true).font(font)
            } else if s.countdownEnd == nil {
                Image(systemName: "infinity").font(.system(size: size * 0.8, weight: .bold))
            } else {
                Text(ActivityText.done(context.attributes)).font(font)
            }
        }
    }
}

/// Timed returns fill across their window; the stopwatch fills toward the posted wait.
private struct ProgressBar: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let tint: Color

    var body: some View {
        let s = context.state
        let a = context.attributes
        if a.mode == .returnTime, !isAccessPass(a), let start = s.windowStart, let end = s.countdownEnd,
           end > start, end > Date.now {
            ProgressView(timerInterval: start...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(tint)
        } else if a.mode == .waitTimer, let start = s.startedAt, let posted = s.postedMinutes, posted > 0 {
            ProgressView(timerInterval: start...start.addingTimeInterval(Double(posted) * 60), countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .tint(tint)
        }
    }
}

/// Buttons that act without opening the app (iOS 17 `LiveActivityIntent`s, run by the app)
private struct ActionButtons: View {
    let context: ActivityViewContext<ThrillTrackActivityAttributes>
    let tint: Color

    var body: some View {
        let a = context.attributes
        let s = context.state
        switch a.mode {
        case .parkDay:
            if let rideId = s.stopRideId {
                HStack(spacing: 8) {
                    Button(intent: ParkDayDoneIntent(rideId: rideId)) {
                        Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }
                    Button(intent: ParkDaySkipIntent(rideId: rideId)) {
                        Label("Skip", systemImage: "forward.fill").frame(maxWidth: .infinity)
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(tint)
            }
        case .waitTimer:
            if s.startedAt != nil {
                Button(intent: FinishWaitTimerIntent()) {
                    Label("I'm On — Log It", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(tint)
            }
        case .returnTime:
            if let rideId = a.rideId {
                Button(intent: UsedReturnIntent(rideId: rideId)) {
                    Label("Used It", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(tint)
            }
        default:
            EmptyView()
        }
    }
}

/// Colored wait square (matches the app's ride cards)
private struct WaitBadge: View {
    let wait: Int
    let size: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Text("\(wait)")
                .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
            Text("min").font(.system(size: size * 0.18, weight: .semibold))
        }
        .lineLimit(1)
        .foregroundStyle(waitColor(wait))
        .frame(width: size, height: size)
        .background(waitColor(wait).opacity(0.2), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}
