import SwiftUI

/// A ride's whole day as a line: what's gone in gray, what's coming in blue, and a marker you can
/// slide to read any hour.
struct WaitCurve: View {
    let hours: [RideAdvice.Hour]
    let now: Int
    let best: Int?
    /// nil = now
    @Binding var picked: Int?
    @Environment(\.waits) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 104, base: CGFloat = 92

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { space in
                let points = Self.points(hours, width: space.size.width)
                let nowIndex = hours.lastIndex { $0.hour <= now } ?? 0
                let past = Self.line(Array(points.prefix(nowIndex + 1))), rest = Self.line(Array(points.suffix(from: nowIndex)))
                let index = picked.flatMap { hour in hours.firstIndex { $0.hour == hour } } ?? nowIndex
                ZStack(alignment: .topLeading) {
                    Path { $0.move(to: CGPoint(x: 0, y: Self.base)); $0.addLine(to: CGPoint(x: space.size.width, y: Self.base)) }.stroke(palette.line, lineWidth: 1)
                    Self.area(rest, from: points[nowIndex].x, to: points[points.count - 1].x).fill(palette.bar.opacity(0.2))
                    past.stroke(palette.track, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    rest.stroke(palette.bar, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    if let best, best != hours[index].hour, let at = hours.firstIndex(where: { $0.hour == best }) {
                        Circle().strokeBorder(WaitsPalette.gold, lineWidth: 2.5).background(Circle().fill(palette.card)).frame(width: 13, height: 13).position(points[at])
                    }
                    Path { $0.move(to: points[index]); $0.addLine(to: CGPoint(x: points[index].x, y: Self.base)) }
                        .stroke(WaitsPalette.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    Circle().fill(WaitsPalette.gold).strokeBorder(palette.card, lineWidth: 3).frame(width: 20, height: 20).position(points[index])
                }
                .contentShape(Rectangle())
                .onTapGesture { at in pick(at.x, points) }
                // Beside the page's own scrolling, and only for sideways moves
                .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { move in
                    if abs(move.translation.width) > abs(move.translation.height) { pick(move.location.x, points) }
                })
                .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: index)
            }
            .frame(height: Self.height)
            GeometryReader { space in
                let points = Self.points(hours, width: space.size.width)
                ForEach(Array(hours.enumerated()).filter { $0.element.hour % 3 == 0 }, id: \.offset) { index, hour in
                    Text(RideAdvice.clock(hour.hour)).type(12.5).foregroundStyle(WaitsPalette.soft).fixedSize()
                        .position(x: min(max(points[index].x, 20), space.size.width - 20), y: 9)
                }
            }
            .frame(height: 18)
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .sensoryFeedback(.selection, trigger: picked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Waits today")
        .accessibilityValue(Self.reading(hours, picked: picked, now: now, current: nil))
        .accessibilityAdjustableAction { direction in
            let index = hours.firstIndex { $0.hour == picked ?? now } ?? 0
            let next = direction == .increment ? index + 1 : index - 1
            if hours.indices.contains(next) { picked = hours[next].hour }
        }
        .accessibilityIdentifier("waitCurve")
    }

    private func pick(_ x: CGFloat, _ points: [CGPoint]) {
        guard let nearest = points.indices.min(by: { abs(points[$0].x - x) < abs(points[$1].x - x) }) else { return }
        let hour = hours[nearest].hour
        picked = hour == now ? nil : hour
    }

    /// "Now: 25 min", "8 PM: about 45 min" (pure)
    static func reading(_ hours: [RideAdvice.Hour], picked: Int?, now: Int, current: Int?) -> String {
        if let picked, picked != now, let hour = hours.first(where: { $0.hour == picked }) { return "\(RideAdvice.clock(picked)): about \(RideAdvice.about(hour.wait)) min" }
        if let current { return "Now: \(current) min" }
        return hours.first { $0.hour == now }.map { "Now: about \(RideAdvice.about($0.wait)) min" } ?? ""
    }

    static func points(_ hours: [RideAdvice.Hour], width: CGFloat) -> [CGPoint] {
        let top = CGFloat(max(30, hours.map(\.wait).max() ?? 0)), inset: CGFloat = 10
        let step = hours.count > 1 ? (width - inset * 2) / CGFloat(hours.count - 1) : 0
        return hours.enumerated().map { CGPoint(x: inset + CGFloat($0) * step, y: base - 6 - CGFloat($1.wait) / top * (base - 18)) }
    }

    /// Smooth, without rising above or dipping below the hours themselves
    private static func line(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
        }
    }

    private static func area(_ line: Path, from: CGFloat, to: CGFloat) -> Path {
        var path = line
        path.addLine(to: CGPoint(x: to, y: base))
        path.addLine(to: CGPoint(x: from, y: base))
        path.closeSubpath()
        return path
    }
}
