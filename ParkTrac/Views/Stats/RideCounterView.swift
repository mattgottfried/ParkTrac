import SwiftUI
import SwiftData

struct RideCounterView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(sort: \RideLog.riddenAt, order: .reverse) private var allLogs: [RideLog]

    @State private var sortByCount = true

    private struct Group {
        let name: String
        let park: String
        var count: Int
        var lastRidden: Date
    }

    /// One entry per ride, whatever it was called when you rode it, by count or by when it was last ridden
    private func groups(_ logs: [RideLog]) -> [Group] {
        var byName: [String: Group] = [:]
        for log in logs {
            let name = log.officialName, riddenAt = log.riddenAt
            if var group = byName[name] {
                group.count += 1
                group.lastRidden = max(group.lastRidden, riddenAt)
                byName[name] = group
            } else {
                byName[name] = Group(name: name, park: log.parkName, count: 1, lastRidden: riddenAt)
            }
        }
        return byName.values.sorted {
            sortByCount && $0.count != $1.count ? $0.count > $1.count : $0.lastRidden > $1.lastRidden
        }
    }

    var body: some View {
        let resort = appState.selectedResort.rawValue
        let logs = allLogs.filter { $0.resort == resort && !UndoDeleteCenter.shared.isHidden($0) }
        let groups = groups(logs)
        List {
            if logs.isEmpty {
                LookBackEmpty(symbol: "ticket", title: "No rides logged yet", detail: "Tap Rode It on any ride to start counting.",
                              button: "Open the Map") { DeepLinkRouter.shared.open(.waitTimes) }
                    .onPage()
            } else {
                Section { hero(logs, groups: groups).onPage() }
                Section {
                    CapsulePicker(choices: [(value: true, title: "Most Ridden"), (value: false, title: "Most Recent")], selection: $sortByCount.animation())
                        .onPage()
                }
                Section {
                    ForEach(groups, id: \.name) { group in
                        RideCountRow(name: group.name, park: group.park, count: group.count, lastRidden: group.lastRidden)
                            .swipeActions {
                                Button("Delete All", role: .destructive) { deleteAll(named: group.name, from: logs) }
                            }
                    }
                }
            }
        }
        .cardList()
        .pageTitle("Ride Counter")
    }

    private func hero(_ logs: [RideLog], groups: [Group]) -> some View {
        let startOfYear = Calendar.current.dateInterval(of: .year, for: .now)?.start ?? .now
        let thisYear = logs.filter { $0.riddenAt >= startOfYear }.count
        let top = MostRiddenRide.pick(counts: Dictionary(groups.map { ($0.name, $0.count) }, uniquingKeysWith: +))
        return HeroPanel {
            if let top {
                LookBackEyebrow("Your top ride")
                Text(top.name).type(27, .bold, .serif).fixedSize(horizontal: false, vertical: true)
                LookBackCount(value: "\(top.count)", word: top.count == 1 ? "time" : "times", size: 34)
            }
            HStack {
                HeroStat("\(logs.count)", "All rides")
                HeroStat("\(thisYear)", "This year")
                HeroStat("\(groups.count)", "Different rides")
            }
            .padding(.top, 2)
        }
    }

    private func deleteAll(named rideName: String, from logs: [RideLog]) {
        let doomed = logs.filter { $0.officialName == rideName }
        UndoDeleteCenter.shared.delete(doomed, message: "Deleted \(doomed.count) \(rideName) ride\(doomed.count == 1 ? "" : "s")", in: context)
    }
}

private struct RideCountRow: View {
    let name: String
    let park: String
    let count: Int
    let lastRidden: Date
    @ScaledMetric(relativeTo: .title2) private var countWidth: CGFloat = 38

    private var lastText: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastRidden), to: calendar.startOfDay(for: .now)).day ?? 0
        if days <= 0 { return "last ridden today" }
        return days == 1 ? "last ridden yesterday" : "last ridden \(days) days ago"
    }

    var body: some View {
        HStack(spacing: 14) {
            Text("\(count)").type(22, .bold, .rounded).monospacedDigit().foregroundStyle(Theme.accentText)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: countWidth, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).type(16.5, .semibold).lineLimit(2)
                Text("\(park), \(lastText)").type(13.5).foregroundStyle(.secondary).lineLimit(2)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }
}
