import AppIntents

/// Opens Quick Log from the Action Button, Control Center, the Lock Screen or Shortcuts.
///
/// Compiled into BOTH the app and the widget extension, like `LiveActivityIntents.swift`: a
/// control's intent has to exist in the two. It always runs in the app, where
/// `QuickLogLaunch.handler` (set in `ParkTracApp.init`) opens the form.
enum QuickLogTarget: String, AppEnum {
    case menu, visit, dining, merchandise, parking

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Form")
    static let caseDisplayRepresentations: [QuickLogTarget: DisplayRepresentation] = [
        .menu: "Quick Log", .visit: "Park Visit", .dining: "Dining", .merchandise: "Merchandise", .parking: "Parking",
    ]
}

enum QuickLogLaunch {
    nonisolated(unsafe) static var handler: (@MainActor (QuickLogTarget) -> Void)?
}

struct OpenQuickLogIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Quick Log"
    static let description = IntentDescription("Opens ThrillTrack ready to log a visit, a purchase or parking.")
    static let openAppWhenRun = true

    @Parameter(title: "Form", default: .menu) var target: QuickLogTarget

    init() {}
    init(_ target: QuickLogTarget) { self.target = target }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickLogLaunch.handler?(target)
        return .result()
    }
}
