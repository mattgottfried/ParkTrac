import SwiftUI
import WidgetKit

// Quick Log on the Home Screen, the Lock Screen and in Control Center. These only open the app
// (`thrilltrack://log/…`), so they show no figures: reading savings here would need an App Group,
// which isn't set up (docs/passholder-ux-plan.md).

private enum QuickLogStyle {
    static let navy = LinearGradient(colors: [Color(red: 0.07, green: 0.13, blue: 0.27), Color(red: 0.13, green: 0.22, blue: 0.42)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let gold = Color(red: 0.93, green: 0.76, blue: 0.42)

    static func url(_ form: String? = nil) -> URL { URL(string: "thrilltrack://log" + (form.map { "/\($0)" } ?? ""))! }
}

struct QuickLogWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickLogWidget", provider: QuickLogProvider()) { _ in QuickLogWidgetView() }
            .configurationDisplayName("Quick Log")
            .description("Log a visit, a purchase or parking in one tap.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// Nothing changes, so one entry lasts forever
private struct QuickLogProvider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }

    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

private struct QuickLogWidgetView: View {
    @Environment(\.widgetFamily) private var family

    private let forms: [(path: String, title: String, symbol: String)] = [
        ("visit", "Visit", "ticket.fill"), ("dining", "Dining", "fork.knife"),
        ("merchandise", "Shopping", "bag.fill"), ("parking", "Parking", "parkingsign"),
    ]

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Quick Log", systemImage: "plus.circle.fill").widgetURL(QuickLogStyle.url())
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus").font(.title2.weight(.bold)).widgetAccentable()
            }
            .accessibilityLabel("Quick Log")
            .widgetURL(QuickLogStyle.url())
            .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "ticket.fill").font(.title3).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text("Log Visit").font(.headline)
                    Text("ThrillTrack").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .widgetURL(QuickLogStyle.url("visit"))
            .containerBackground(.clear, for: .widget)
        case .systemMedium:
            VStack(alignment: .leading, spacing: 12) {
                Text("Quick Log").font(.system(.headline, design: .serif)).foregroundStyle(.white)
                HStack(spacing: 8) {
                    ForEach(forms, id: \.path) { form in
                        Link(destination: QuickLogStyle.url(form.path)) {
                            VStack(spacing: 6) {
                                Image(systemName: form.symbol).font(.title3).foregroundStyle(QuickLogStyle.gold).widgetAccentable()
                                Text(form.title).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityLabel("Log \(form.title)")
                    }
                }
            }
            .containerBackground(QuickLogStyle.navy, for: .widget)
        default:
            VStack(alignment: .leading) {
                Image(systemName: "plus.circle.fill").font(.system(size: 38)).foregroundStyle(QuickLogStyle.gold).widgetAccentable()
                Spacer()
                Text("Quick Log").font(.system(.title3, design: .serif, weight: .bold)).foregroundStyle(.white)
                Text("Visit, food, shopping").font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .widgetURL(QuickLogStyle.url())
            .containerBackground(QuickLogStyle.navy, for: .widget)
        }
    }
}

// MARK: - Controls (Control Center, Lock Screen, Action Button)

struct QuickLogControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "QuickLogControl") {
            ControlWidgetButton(action: OpenQuickLogIntent(.menu)) { Label("Quick Log", systemImage: "plus.circle.fill") }
        }
        .displayName("Quick Log")
        .description("Opens ThrillTrack ready to log something.")
    }
}

struct LogVisitControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "LogVisitControl") {
            ControlWidgetButton(action: OpenQuickLogIntent(.visit)) { Label("Log Visit", systemImage: "ticket.fill") }
        }
        .displayName("Log Visit")
        .description("Opens the park visit form with today's suggestion.")
    }
}
