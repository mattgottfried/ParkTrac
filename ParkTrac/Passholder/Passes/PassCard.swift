import SwiftUI

/// A pass drawn like one in Wallet: whose it is, what it is, and how far it's come.
struct PassCard: View {
    let pass: LedgerPass
    let summary: SavingsSummary
    let holderName: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private var resort: ParkGroup { ParkGroup(rawValue: pass.resort) ?? .disney }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SideBySide(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(resort.shortName, systemImage: resort.systemImage).font(.caption.weight(.bold)).foregroundStyle(Theme.gold)
                    Text(pass.tierName).displayFont(23, relativeTo: .title2).foregroundStyle(.white)
                    Text(holderName).font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
            } trailing: {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(answer).figureFont(26, relativeTo: .title).foregroundStyle(.white).monospacedDigit().oneLineFigure()
                    Text(answerLabel).font(.caption).foregroundStyle(.white.opacity(0.75))
                }
            }
            if let recovered = summary.recovered {
                RecoveryBar(recovered: recovered, track: .white.opacity(0.18), fill: Theme.gold, height: 8)
            }
            SideBySide {
                Text(status).font(.caption.weight(.semibold))
            } trailing: {
                Text(renewal).font(.caption)
            }
            .foregroundStyle(.white.opacity(0.85))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            LinearGradient(colors: [Self.top(resort), Theme.deepNavy], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    /// Dark enough for white text on all three
    private static func top(_ resort: ParkGroup) -> Color {
        switch resort {
        case .disney:    return Color(red: 0.13, green: 0.24, blue: 0.48)
        case .universal: return Color(red: 0.30, green: 0.18, blue: 0.42)
        case .seaworld:  return Color(red: 0.05, green: 0.33, blue: 0.42)
        }
    }

    private var answer: String {
        guard let net = summary.netValue else { return Money.headline(summary.totalValue) }
        return Money.headline(abs(net))
    }
    private var answerLabel: String {
        guard let net = summary.netValue else { return "gotten back" }
        return net >= 0 ? "ahead" : "to go"
    }

    private var status: String {
        guard let cost = summary.passCost else { return "Add what it cost" }
        return "\(Money.headline(summary.passValue)) back of \(Money.headline(cost))"
    }

    private var renewal: String { PassRenewal.text(expiry: pass.expiry) }
}

enum PassRenewal {
    static func text(expiry: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let expiry else { return "No expiry set" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiry)).day ?? 0
        switch days {
        case ..<0:    return "Expired \(expiry.formatted(.dateTime.month(.abbreviated).day()))"
        case 0:       return "Expires today"
        case 1...60:  return "\(days) day\(days == 1 ? "" : "s") left"
        default:      return "Until \(expiry.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
    }
}
