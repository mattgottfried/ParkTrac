import SwiftUI

/// What a filled wait tile is colored: green under 30, gold from 30, red from 60.
/// Keep the limits in sync with `RidePinContent` (map pins), `WaitHue` and `WaitSquare`.
func waitTimeColor(minutes: Int?, isOperating: Bool, status: String?) -> Color {
    if status == "DOWN" { return Color(rgb: 0xB85A12) }
    guard isOperating, let minutes else { return .gray }
    // The same by night: white figures wouldn't read on the lighter night green and red
    if minutes < 30 { return Color(rgb: 0x147D54) }
    return minutes < 60 ? Color(rgb: 0xB07818) : Color(rgb: 0xCC3D3D)
}
