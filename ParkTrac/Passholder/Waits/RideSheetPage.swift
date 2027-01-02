import SwiftUI

/// A sheet over a ride's page, as tall as what's in it. Pull it up for more room.
struct RideSheetPage<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @State private var contentHeight: CGFloat = 300
    @State private var footerHeight: CGFloat = 52
    /// The title, the line under it and the space around them
    @ScaledMetric private var titleHeight: CGFloat = 94

    private var height: CGFloat { (contentHeight + footerHeight + titleHeight + 44).rounded(.up) }

    var body: some View {
        SheetPage(title: title, subtitle: subtitle, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { contentHeight = $0 }
        } footer: {
            VStack(spacing: 10) { footer }
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { footerHeight = $0 }
        }
        .presentationDetents([.height(height), .large])
    }
}

/// A line in one of these sheets' cards: what it is, a word about it, and its value or control
struct RideSheetRow<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        SideBySide {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).type(17)
                if let detail { Text(detail).type(13.5).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            trailing
        }
        .padding(.vertical, 4)
        .frame(minHeight: 52)
    }
}

extension RideSheetRow where Trailing == Text {
    /// A line with a figure that can't be changed
    init(title: String, value: String) {
        self.init(title: title) { Text(value).font(.system(.body, design: .rounded).weight(.bold)).monospacedDigit() }
    }
}

extension View {
    /// The white card around `RideSheetRow`s
    func rideSheetCard() -> some View { padding(.horizontal, 16).padding(.vertical, 4).cardStyle(padding: nil) }
}
