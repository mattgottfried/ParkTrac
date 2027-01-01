import AppIntents

struct GetRideWaitTimeIntent: AppIntent {
    static var title: LocalizedStringResource = "Ride Wait Time"
    static var description = IntentDescription("Check the current wait time for a ride at any ThrillTrack resort.")

    @Parameter(title: "Ride Name")
    var rideName: String

    static var parameterSummary: some ParameterSummary {
        Summary("What's the wait for \(\.$rideName)?")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let match = await RideLookupService.findRide(named: rideName) else {
            return .result(dialog: "I couldn't find a ride called \"\(rideName)\". Try the exact ride name, like Space Mountain.")
        }
        if match.isOperating, let minutes = match.waitMinutes {
            return .result(dialog: "\(match.name) at \(match.parkName) is posting a \(minutes) minute wait.")
        } else if match.status == "DOWN" {
            return .result(dialog: "\(match.name) is temporarily down right now.")
        } else {
            return .result(dialog: "\(match.name) is closed right now.")
        }
    }
}

struct ParkTracShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetRideWaitTimeIntent(),
            phrases: [
                "Check a ride wait time in \(.applicationName)",
                "What's the wait for a ride in \(.applicationName)"
            ],
            shortTitle: "Ride Wait Time",
            systemImageName: "clock.fill"
        )
        AppShortcut(
            intent: WhatToRideNextIntent(),
            phrases: [
                "What should I ride next in \(.applicationName)",
                "What should I ride with \(.applicationName)",
                "Find a short wait in \(.applicationName)"
            ],
            shortTitle: "Ride Next",
            systemImageName: "figure.walk"
        )
        AppShortcut(
            intent: PlanMyDayIntent(),
            phrases: [
                "Plan my day in \(.applicationName)",
                "Plan my park day with \(.applicationName)"
            ],
            shortTitle: "Plan My Day",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: NextBusIntent(),
            phrases: [
                "When's the next bus in \(.applicationName)",
                "Next bus in \(.applicationName)"
            ],
            shortTitle: "Next Bus",
            systemImageName: "bus.fill"
        )
        AppShortcut(
            intent: WhereDidIParkIntent(),
            phrases: [
                "Where did I park in \(.applicationName)",
                "Find my car in \(.applicationName)"
            ],
            shortTitle: "Where Did I Park?",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: SaveParkingSpotIntent(),
            phrases: [
                "Save my parking spot in \(.applicationName)",
                "Remember where I parked with \(.applicationName)"
            ],
            shortTitle: "Save Parking Spot",
            systemImageName: "car"
        )
        AppShortcut(
            intent: LogEpicReservationIntent(),
            phrases: [
                "Log an Epic Universe reservation in \(.applicationName)",
                "Add an Epic Universe day to \(.applicationName)"
            ],
            shortTitle: "Log Epic Reservation",
            systemImageName: "ticket"
        )
        AppShortcut(
            intent: NextEpicReservationIntent(),
            phrases: [
                "When is our next Epic Universe day in \(.applicationName)",
                "Next Epic Universe reservation in \(.applicationName)"
            ],
            shortTitle: "Next Epic Visit",
            systemImageName: "calendar"
        )
        // An app can have ten of these, and this is the tenth. `PassSavingsIntent` and
        // `OpenQuickLogIntent` are in the Shortcuts app instead.
        AppShortcut(
            intent: LogVisitIntent(),
            phrases: [
                "Log my visit to \(\.$park) in \(.applicationName)",
                "Log a visit to \(\.$park) in \(.applicationName)",
                "Log a park visit in \(.applicationName)"
            ],
            shortTitle: "Log Visit",
            systemImageName: "ticket.fill"
        )
        AppShortcut(
            intent: LogPurchaseIntent(),
            phrases: [
                "Log a \(\.$kind) purchase in \(.applicationName)",
                "Log a purchase in \(.applicationName)"
            ],
            shortTitle: "Log Purchase",
            systemImageName: "creditcard.fill"
        )
    }
}
