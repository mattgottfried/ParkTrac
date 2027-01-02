import SwiftUI

struct StarRatingView: View {
    let label: String
    @Binding var rating: Int
    /// The saved rating when it can have a half, which a tap replaces
    var exact: Double?

    private var shown: Double { exact ?? Double(rating) }

    var body: some View {
        // Side by side normally; the name goes above the stars when text is too large to fit
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(label).type(17).lineLimit(1)
                Spacer(minLength: 0)
                stars
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label).type(17)
                stars
            }
        }
        .sensoryFeedback(.selection, trigger: rating)
        // VoiceOver: one adjustable control — swipe up/down to change the rating
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(shown == 0 ? "Not rated" : String(format: "%g of 5 stars", shown))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rating = min(5, rating + 1)
            case .decrement: rating = max(0, rating - 1)
            @unknown default: break
            }
        }
    }

    private var stars: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                let isEmpty = Double(star) - 0.5 > shown
                Image(systemName: StarDisplayView.symbol(star, rating: shown))
                    .font(.system(size: 25))
                    .foregroundStyle(isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                    .frame(width: 35, height: 40)
                    .contentShape(Rectangle())
                    .onTapGesture { rating = star }
            }
        }
        .padding(.trailing, -3)
    }
}

struct StarDisplayView: View {
    let rating: Double

    static func symbol(_ star: Int, rating: Double) -> String {
        if Double(star) <= rating { return "star.fill" }
        return Double(star) - 0.5 <= rating ? "star.leadinghalf.filled" : "star"
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: Self.symbol(star, rating: rating))
                    .foregroundStyle(Theme.accent)
                    .font(.caption)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "%g of 5 stars", rating))
    }
}
