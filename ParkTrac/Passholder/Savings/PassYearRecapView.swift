import SwiftUI
import SwiftData

/// A pass year in numbers, to look back on or share.
struct PassYearRecap: Equatable {
    var title = ""
    var dates = ""
    var visits = 0
    var parks: [(name: String, days: Int)] = []
    var rides = 0
    var topRide: String?
    var favoritePlace: String?
    var summary = SavingsSummary()

    static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.dates == b.dates && a.visits == b.visits && a.rides == b.rides && a.topRide == b.topRide
            && a.favoritePlace == b.favoritePlace && a.summary == b.summary && a.parks.map(\.name) == b.parks.map(\.name)
            && a.parks.map(\.days) == b.parks.map(\.days)
    }

    init() {}

    init(result: PassYearResult, holderName: String, book: SavingsBook, rides logs: [(name: String, date: Date)], now: Date = .now) {
        let pass = result.pass
        title = "\(ParkGroup(rawValue: pass.resort)?.shortName ?? pass.resort) \(pass.tierName)"
        let month = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        dates = [holderName, pass.start.map { start in
            "\(start.formatted(month)) – \(pass.end.map { $0 > now ? "today" : $0.formatted(month) } ?? "today")"
        } ?? pass.end.map { $0 > now ? "This pass year" : "Through \($0.formatted(month))" } ?? "This pass year"].joined(separator: " · ")
        summary = result.summary
        visits = result.summary.visits

        func covers(_ date: Date) -> Bool {
            (pass.start.map { date >= $0 } ?? true) && (pass.end.map { date < $0 || pass.isCurrent } ?? true)
        }
        let mine = book.visits.filter { $0.resort == pass.resort && $0.holders.contains(pass.holder) && covers($0.date) }
        // Days, not entries: two visits to one park in a day is one day there
        let days = Dictionary(grouping: mine.filter { !$0.park.isEmpty }, by: \.park)
            .mapValues { Set($0.map { book.calendar.startOfDay(for: $0.date) }).count }
        parks = days.map { (name: $0.key, days: $0.value) }.sorted { ($1.days, $0.name) < ($0.days, $1.name) }

        let ridden = logs.filter { covers($0.date) }
        rides = ridden.count
        topRide = MostRiddenRide.pick(counts: Dictionary(ridden.map { ($0.name, 1) }, uniquingKeysWith: +)).map { "\($0.name) × \($0.count)" }

        let places = book.purchases.filter {
            $0.resort == pass.resort && $0.holder == pass.holder && covers($0.date) && !$0.title.isEmpty && $0.title != $0.category && $0.paid > 0
        }
        favoritePlace = MostRiddenRide.pick(counts: Dictionary(places.map { ($0.title, 1) }, uniquingKeysWith: +))
            .flatMap { $0.count > 1 ? $0.name : nil }
    }

    func text(includesMoney: Bool) -> String {
        var lines = ["My \(title) pass year", "\(visits) visit\(visits == 1 ? "" : "s"), \(rides) ride\(rides == 1 ? "" : "s")"]
        if let park = parks.first { lines.append("Most visited: \(park.name) (\(park.days) day\(park.days == 1 ? "" : "s"))") }
        if let topRide { lines.append("Most ridden: \(topRide)") }
        if includesMoney {
            lines.append("Pass value: \(Money.text(summary.totalValue))")
            if let net = summary.netValue { lines.append(net >= 0 ? "Paid for itself, \(Money.text(net)) ahead" : "\(Money.text(-net)) from paying for itself") }
        }
        lines.append("Logged with ThrillTrack")
        return lines.joined(separator: "\n")
    }
}

struct PassYearRecapView: View {
    let passId: String
    @Query(sort: \RideLog.riddenAt) private var logs: [RideLog]
    @AppStorage("recapIncludesMoney") private var includesMoney = true
    @State private var recap: PassYearRecap?
    @State private var image: Image?
    private let store = SavingsStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let recap {
                    PassYearCard(recap: recap, includesMoney: includesMoney)
                    Toggle("Include Money", isOn: $includesMoney).cardStyle()
                    HStack(spacing: 10) {
                        if let image {
                            ShareLink(item: image, preview: SharePreview(recap.title, image: image)) {
                                Label("Share Card", systemImage: "photo").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Theme.accentInk)
                        }
                        ShareLink(item: recap.text(includesMoney: includesMoney)) {
                            Label("Share Text", systemImage: "text.alignleft").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                } else {
                    ContentUnavailableView("Pass Year Not Found", systemImage: "wallet.pass")
                }
            }
            .padding(Theme.Space.gutter)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle("Pass Year Recap")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.book, initial: true) { _, book in build(book) }
        .onChange(of: includesMoney) { _, _ in render() }
    }

    private func build(_ book: SavingsBook) {
        guard let result = book.passYears(SavingsQuery()).first(where: { $0.pass.id == passId }) else { recap = nil; return }
        recap = PassYearRecap(result: result, holderName: store.name(for: result.pass.holder), book: book,
                              rides: logs.filter { $0.resort == result.pass.resort }.map { ($0.rideName, $0.riddenAt) })
        render()
    }

    private func render() {
        guard let recap else { return }
        let renderer = ImageRenderer(content: PassYearCard(recap: recap, includesMoney: includesMoney).frame(width: 360))
        renderer.scale = 3
        image = renderer.uiImage.map(Image.init(uiImage:))
    }
}

private struct PassYearCard: View {
    let recap: PassYearRecap
    let includesMoney: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("PASS YEAR").font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(Theme.gold)
                Text(recap.title).displayFont(28, relativeTo: .title)
                Text(recap.dates).font(.subheadline).opacity(0.78)
            }
            HStack(alignment: .top) {
                figure("\(recap.visits)", recap.visits == 1 ? "Visit" : "Visits")
                figure("\(recap.parks.count)", recap.parks.count == 1 ? "Park" : "Parks")
                figure("\(recap.rides)", recap.rides == 1 ? "Ride" : "Rides")
            }
            if includesMoney {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Money.headline(recap.summary.totalValue)).figureFont(40, relativeTo: .largeTitle).monospacedDigit()
                    Text(money).font(.subheadline).opacity(0.78)
                    if let recovered = recap.summary.recovered { RecoveryBar(recovered: recovered, track: .white.opacity(0.16), fill: Theme.gold) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                if let park = recap.parks.first { line("star.fill", "Most visited: \(park.name)") }
                if let ride = recap.topRide { line("sparkles", "Most ridden: \(ride)") }
                if let place = recap.favoritePlace { line("heart.fill", "Favorite stop: \(place)") }
            }
            Text("ThrillTrack").font(.caption.weight(.bold)).opacity(0.6).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { HeroBackground() }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var money: String {
        guard let net = recap.summary.netValue else { return "in pass value" }
        return net >= 0 ? "in pass value, \(Money.headline(net)) more than it cost" : "in pass value, \(Money.headline(-net)) to go"
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).figureFont(28, relativeTo: .title).monospacedDigit()
            Text(label).font(.caption).opacity(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.weight(.medium))
    }
}
