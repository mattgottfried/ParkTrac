# Reliability and privacy work: what other branches need to know

For whoever merges the UX refresh on top of `claude/dazzling-fermat-6jzua5`. This branch goes in first.

## Order of release

1. **Alert server first** (`server/`, deploys when it reaches the default branch). It works with the app that's out now.
2. **Privacy policy and App Store privacy answers** (see "To do by hand" in `AppStoreMetadata.md`).
3. **The app.**

| | Server before this work | Server from this branch |
|---|---|---|
| **App before this work** | as today | Alerts work. Its parking samples are answered `200` but not stored, because it never asked. |
| **App from this branch** | Alerts work. Watches count as covered only if the server kept every one; otherwise the phone checks them all. | everything |

No SwiftData model changed, so there is nothing to migrate.

## Saving records (`Services/RecordSaving.swift`)

Don't write `try? context.save()`. Pick one:

| Use | When | If it fails |
|---|---|---|
| `try context.insertAndSave(record)` (or an array) | A form adds something | Takes out only the records it added, then throws. Trying again can't add them twice. Other unsaved changes stay. |
| `context.saveOrReport("Your plan")` | A checkbox, swipe or list action: no form to keep open | Returns `false`. The change stays waiting, and the app-wide banner offers Try Again. |
| `context.saveOrLog("…")` | Work the guest didn't ask for | Logged, and saved with the next save that works. |

A form that adds something:

```swift
@State private var saveFailure: SaveFailure?

Form { … }
    .saveFailureAlert($saveFailure)

private func save() {
    do {
        try modelContext.insertAndSave(newRecord())   // build a new record on each try
        dismiss()                                     // only after it's saved
    } catch {
        saveFailure = SaveFailure("This purchase", error) { save() }   // adds Try Again
    }
}
```

Rules to keep when redesigning a form:
- Dismiss, play the success haptic, start Live Activities and schedule reminders **after** the save.
- Keep what was typed. Don't clear fields before the save works.
- `SaveFailure`'s first argument starts the alert's title ("This purchase wasn't saved").
- `UnsavedChangesBanner` has to stay somewhere visible in `ContentView`. It's the only place `saveOrReport` failures show.

Functions that now throw: `ReturnTimeLogger.log`, `logLightningLaneNow` (takes an optional `purchase:`, saved with the return), `logAccessPassNow`, `markAccessPassUsed`; `RenewPassSheet.onRenew`. `WaitStopwatchSection.onSave` returns whether it was saved.

In tests, make saves fail with `RecordSaving.$simulatedFailure.withValue(error) { … }`.

## Instant alerts (`Services/AlertSyncEngine.swift`, `InstantAlertsService`)

- `InstantAlertsService.shared.covers(id)` is true only for watches the server said it took. Every local check must still ask it, and run when it's false.
- Call `watchesChanged()` after changing a watch, as before. Changes made during a sync are sent right after it.
- For Settings: `statusText`, `isHealthy`, `coverageNote` ("the server is watching 60 of 61…") and `isWaitingToTurnOff`. A redesigned Settings screen has to show all four.
- `syncInBackground()` is for the background refresh.

## Storage (`Services/PersistenceController.swift`)

- `PersistenceController.container` and `.storageMode` are unchanged. `.report` adds what went wrong and how the wait history opened.
- The user configuration stays **unnamed**, and its files are never moved or deleted. Only the Telemetry store (recorded waits) can be set aside, as `Telemetry.store.setaside`.
- Keep Settings → About's note and "Share Storage Details" (shown only after a problem), and `StorageWarningBanner`.
- `WaitTimeRecorder` saves in its own context. To read a downtime it just recorded, use a new `ModelContext`, not `mainContext`.

## Background refresh (`Services/BackgroundRefreshService.swift`)

- Work that needs a resort's waits goes in `check`, anything else in `finish`. Check `Task.isCancelled` before each request.
- `BackgroundRefreshOutcome.last()` is how the last run went.

## Parking sharing (`ParkingSharing` in `Services/ParkingService.swift`)

- Off until turned on, per device. A switch for it must show `ParkingSharing.question` and `.explanation` before `setOn(true)`, and turn off without asking.
- If what's sent or how long it's kept changes: raise `consentVersion` here and `CONSENT_VERSION` in `server/parking.ts`, and update the explanation, `PrivacyInfo.xcprivacy` and the privacy policy.
