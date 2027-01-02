import SwiftUI

/// The colored wait square in Add to My Day's ride picker: the wait (colored by length), or
/// Down / Closed / Open when there's no number.
struct WaitTile: View {
    let ride: DisplayRide
    var size: CGFloat = 58
    var numberSize: CGFloat = 24

    private var isDown: Bool { ride.status == "DOWN" }

    private var isUnknown: Bool { ride.status == "UNKNOWN" }

    var color: Color {
        if isDown { return .orange }
        if isUnknown || ride.isUnposted { return .gray }
        if !ride.isOperating { return .red }
        guard ride.waitMinutes != nil else { return .gray }
        return waitTimeColor(minutes: ride.waitMinutes, isOperating: ride.isOperating, status: ride.status)
    }

    var body: some View {
        VStack(spacing: 0) {
            if ride.isOperating, let minutes = ride.waitMinutes {
                Text("\(minutes)")
                    .font(.system(size: numberSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                Text("min")
                    .font(.caption2.weight(.semibold))
                    .opacity(0.8)
            } else if isDown {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: numberSize * 0.8))
                Text("Down")
                    .font(.caption2.weight(.bold))
            } else if isUnknown {
                Image(systemName: "wifi.slash")
                    .font(.system(size: numberSize * 0.8))
                Text("No Signal")
                    .font(.caption2.weight(.bold))
            } else if ride.isUnposted {
                Image(systemName: "clock.badge.questionmark")
                    .font(.system(size: numberSize * 0.8))
                Text("No Info")
                    .font(.caption2.weight(.bold))
            } else if !ride.isOperating {
                Image(systemName: "xmark")
                    .font(.system(size: numberSize * 0.8, weight: .bold))
                Text(ride.status == "REFURBISHMENT" ? "Refurb" : "Closed")
                    .font(.caption2.weight(.bold))
            } else {
                Text("Open")
                    .font(.subheadline.weight(.bold))
            }
        }
        .lineLimit(1)
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.21, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Rising/falling since the last refresh — momentum only, no history required (contrast
/// `GoodTimeToRide.Usual`, which compares to a longer-run typical wait).
enum WaitTrend {
    case rising, falling

    /// nil with no prior reading, or a change under `threshold` (refresh noise, not a real trend).
    static func compute(previous: Int?, current: Int, threshold: Int = 5) -> WaitTrend? {
        guard let previous else { return nil }
        let delta = current - previous
        if delta >= threshold { return .rising }
        if delta <= -threshold { return .falling }
        return nil
    }
}
