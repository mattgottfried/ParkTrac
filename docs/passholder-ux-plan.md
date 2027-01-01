# Passholder UX refresh — plan and progress

Branch `feature/passholder-ux`, worktree-isolated, based on `7ca9270`. Another session owns
reliability, privacy, persistence and the alerts server; this branch owns navigation, visual
design, logging, savings math and their tests.

**Resume here:** see "To fix next" below. Everything new lives in `ParkTrac/Passholder/` (a
folder-synced group: new files there need no project-file edits).

## Goals

1. Log a park visit in two taps when the suggestion is right.
2. Log a typical purchase in under five seconds.
3. See pass savings as soon as the app opens.
4. Every transaction easy to find and correct.
5. Clear when each pass has paid for itself.
6. History that later price, rate or tier changes can't rewrite.
7. Nothing removed — see [navigation-map.md](navigation-map.md).

## Design decisions

- **One ledger.** `SavingsBook` (pure, `Decimal`, `Passholder/Ledger/`) turns visits, purchases
  and passes into *value lines*. Every total is a sum of lines, so any figure opens up to the
  transactions behind it and nothing counts twice.
- **Definitions.** Confirmed discounts = discounts on purchases that came from a receipt or that you
  confirmed. Estimated benefits = admission + parking + discounts worked out from the usual rate.
  Total value = both. Net = total − pass price. Recovered = total ÷ pass price.
- **Pass price only applies to whole pass years** (this year, past years, lifetime). Today, a trip
  and a custom range show value with no net figure. If any pass in view has no price, net is hidden
  and the missing one is named, since a partial price would overstate the savings.
- **History is a snapshot.** A visit stores the admission value it was logged with; a purchase
  stores its discount, rate and tier. Older purchases have no saved discount, so it's worked out
  from the tier held *on that date* and shown as estimated.
- **A visit is a day at a resort.** Two parks in one day, or two people together, is one visit.
  A second park the same day adds no admission unless you say so.
- **Household totals** credit admission to each person, and parking and purchases once.
- **No made-up prices.** Unknown ticket price = 0 and "price unknown", to fill in later.
- **Success only after the save succeeds.** A failed save keeps the form as typed and removes the
  unsaved record; a retry carries the same `entryId`, so it can't make a second one.

## Saved-data changes (additive, defaulted — no migration)

| Model | New fields |
|---|---|
| `PurchaseLog` | `park`, `memo`, `listAmount`, `discountAmount`, `discountRate`, `discountBasis`, `taxAmount`, `tipAmount`, `ineligibleAmount`, `passTierRaw`, `isRefund`, `receiptData` (external storage), `entryId` |
| `VisitSaving` | `park`, `admissionMethod`, `publishedPrice`, `entryId`; `parkingHolder` may list several people (one per car) |

`PurchaseLog.amount` is still what was paid, so every existing reader keeps working. Refunds are
negative amounts.

> **Before the next TestFlight build:** TestFlight uses CloudKit's *Production* schema. New fields
> must be deployed there (CloudKit Console → Deploy Schema Changes, after running a debug build once
> signed in to iCloud), or records using them won't sync between phones.

## Phases

| # | Phase | State |
|---|---|---|
| 0 | Audit, worktree, baseline | done |
| 1 | Ledger engine + tests | done |
| 2 | Saved-data fields, safe saving, undo | done |
| 3 | Quick Log: visit, purchase, parking, ride, hotel, experience, other | done |
| 4 | Navigation: Home / Parks / Log / Savings / My Trips, profile button | done |
| 5 | Home, Savings, passes | done |
| 6 | Activity: filters, edit, duplicate, delete with undo, export | done |
| 7 | Recaps and milestones | done |
| 8 | Siri, Shortcuts, Quick Log widgets and controls, receipt scanning | done; savings widgets need an App Group (below) |
| 9 | Mac build, unit and UI tests, screenshots, accessibility, final review | in progress |

"Done" means written. See "Checks" for what has actually been run.

## Checks

| Check | How | Last result |
|---|---|---|
| Ledger math | `swift test` in a Linux container (`ParkTrac/Passholder/Ledger` is pure Foundation) | 71 tests pass |
| Every file parses | `swiftc -parse`, same container | passes |
| Mac build, unit tests | `.github/workflows/ios.yml` | At ff3dca7 (before the merge) the full build passed and one test failed: `testRenewalKeepsTheOldYearAndItsRates`. 623cef9 has the fix. The merged code hasn't been built or tested on a Mac yet |
| UI tests, screenshots, accessibility audit | `.github/workflows/ux.yml`, on commits with `[ui]` in the message | Before the merge, `ScreenshotTests` ran on a small iPhone and an iPad; they led to the list below. `PassholderFlowTests`, `AccessibilityAuditTests` and the largest iPhone have never run |

UI tests launch with made-up records: `-demoData empty|typical|large`. They live in memory, only in
debug builds on a simulator (`Passholder/Services/DemoData.swift`). The real store isn't opened.

On a Mac:

```bash
xcodebuild test -project ParkTrac.xcodeproj -scheme ParkTrac -destination 'platform=iOS Simulator,name=iPhone 17'
xcodebuild test -project ParkTrac.xcodeproj -scheme ParkTracUITests -destination 'platform=iOS Simulator,name=iPhone 17'
```

Before this branch the unit tests didn't compile (`CommunityHistoryTests` called main-actor code), so
there is no passing baseline to compare with. Four older tests were also wrong; the reliability work
fixed those.

## To fix next

Found in the first screenshots. None of these is started. Causes marked "likely" come from reading
the code and aren't proven.

**Wrong behavior**

1. The one-tap visit card (`VisitQuickCard` in `Log/QuickLogSheet.swift`) is missing from Home and
   Quick Log until something is logged. Likely cause: its body is a `Group` with nothing in it until
   `onAppear` fills in `draft`, and `onAppear` doesn't run on an empty `Group`. Put it in a real
   container such as `VStack(spacing: 0)`. `HomeMilestone` has the same shape. Add a UI test that
   `quickLogVisit` is on Home at launch.
2. Activity didn't list a visit logged a moment earlier, though Home's Today card did. Likely only the
   test: opening a link may relaunch the app, which rebuilds the made-up records. Log a visit, go to
   Activity by tapping, and expect "Today". If it's missing there, the fault is in `ActivitySource` or
   `ActivityView`.
3. "On Pace For" is far too low for a household ($3,784 projected with $3,680 already earned).
   `projection()` in `SavingsLedger.swift` divides everyone's value by the days since the *earliest*
   pass started. Work it out per pass (its own start and value), then add them up. Show nothing if a
   pass with value has under 30 days. Add a test.

**Looks**

4. At the largest text sizes amounts wrap ("$53.5 / 1") in "What It's Made Of", activity rows and pass
   cards. Keep amounts on one line and stack the rows. The hero's small heading is cut off too.
5. `TodayBlockOutBanner` has no limit on its text size.
6. `ResortMenu` in the toolbar gets a second capsule on iOS 26, squeezes the title, and falls into the
   "…" menu on iPad. Move it into the page on Home, My Trips, Quick Log and the ride form.
7. iPad: Savings and Activity toolbar buttons also fall into "…". Activity has a gap above the Day /
   Trip / Park control. The form's bottom button bar looks wider than its sheet.
8. Gold buttons: "Add a Pass" is brown on dark gold in light mode, and "Log Visit" is white on light
   gold in dark mode. Use one label color: white in light mode, `Theme.accentInk` in dark.
9. Activity and the other new lists and forms use the system background. Add `.canvasBackground()`,
   and `Theme.canvas` behind `ContentView`'s stack, where a lavender strip shows under the banner.
10. The visit form shows a separate blocked-out notice for each person. Make it one line with the names.
11. A form opened from Quick Log has Back but no Cancel.
12. Home on iPad once said "No park information right now". Check whether it happens again.

**Tests**

13. `ScreenshotTests.walk` taps `cancelLog` on a pushed form, where it doesn't exist, so the pictures
    after it are wrong. Check `PassholderFlowTests` for the same assumption.
14. The location question covers the screen. Have `AppDriver` answer it.
15. `ux.yml`: an attachment name with quotes in it breaks the upload, and the first launch on a cold
    simulator can time out.

**Then:** look at every main screen on a small, standard and large iPhone and an iPad, in light and
dark, at the largest text size, with VoiceOver, and with empty, typical and large records. Finish
reading the diff of `DayRecapView`, `LocationPickerView`, `SpendingView`, `StatsView`, `ParkMapView`,
the widget and the project file. Update the table above with real results.

## Merging with the other branches

Order: reliability, then this branch, then the passholder tools (`codex/passholder-tools`).

**Reliability.** Taken into this branch on Jan 1, 2027 (the default branch at 00ab33e). Eight files
conflicted, none in `Passholder/`:

| File | Kept |
|---|---|
| `ContentView.swift` | This branch's layout, with `UnsavedChangesBanner()` under `StorageWarningBanner()` |
| `Views/Settings/PassSavingsView.swift` | This branch's. The screen reliability fixed is replaced by `Passholder/Passes/`, which has the same behavior |
| `Views/Settings/RenewPassSheet.swift` | Reliability's alert. The sheet stays open if the old pass year can't be saved |
| `Views/Settings/SettingsView.swift` | Both: Resort, Look and Done from here; alert status, storage details and save failures from there |
| `Views/Stats/SpendingView.swift` | This branch's. Saving and its errors are in `PurchaseLogView` |
| `Services/PersistenceController.swift` | Reliability's, with the demo-data check (debug builds on a simulator only) ahead of `StorageOpener().open()` |
| `CLAUDE.md`, `TestFlight/WhatToTest.en-US.txt` | Joined. Build 00ab33e is already on TestFlight, so its notes aren't repeated |

Then the new screens were moved onto reliability's way of saving (`docs/reliability-integration.md`):

- Everything in `Passholder/` saves with `RecordSaving.save`. `ActivityLogger.SaveError` carries the
  original error, so a full iPhone gets its own advice.
- Undo, and a change to someone's pass, have no form left open. They report to `SaveFailureCenter`,
  which shows the banner with Try Again.
- Siri says so, and logs nothing, when the real data couldn't be opened.
- `LiveUpdates.afterRefresh()` runs everything that used to follow a refresh in `ParkMapView`.
  Changes to that list belong there.

**Passholder tools.** Use these instead of building a second version:

| Need | Use |
|---|---|
| Open a form with things filled in | `LogCenter.shared.open(_:prefill:)` with `LogPrefill` |
| The old sheets by name | `AddVisitSavingSheet`, `AddPurchaseView(resort:prefillNote:)` (now wrappers) |
| Any total, by day, pass, person or resort | `SavingsStore.shared.book`: `summary`, `day`, `months`, `cumulative`, `passYears` |
| Price before/after a discount | `DiscountMath.breakdown` |
| The usual discount for a pass and place | `DiscountRules.suggestion` |
| Pass cards, renewing, upgrading | `AppRoute.passes`, `.pass(_:holder:)`, `PassEditor` |
| Dashboard layout | `HomeLayout` in `PassholderPrefs.shared.home` |
| Milestones | `SavingsBook.milestones`, `MilestonesView` |

Its discount calculator, month calendar, benefits directory, search, display presets and discreet
mode aren't built here.

## Needs your account or a decision

- **Savings widgets** (pass savings, today's savings). A widget can't read the app's data without an
  App Group, which means adding the capability to both App IDs in the developer portal and new
  provisioning. Once it's on, the app would write a small summary to the shared container after each
  ledger update. Nothing has been added to the entitlements.
- **CloudKit schema**: see the note above.
- **Apple Watch**: worth doing later as a small app with one screen, Log Visit, and today's savings.
  It needs a new target, App ID and provisioning, and the same App Group or a phone connection.
  The ledger code is plain Foundation, so it would run there as it is.
- **Arrival and departure reminders**: not built. They need "Always" location, which the app doesn't
  ask for, and a region for each park (iOS allows 20 per app). The visit card on Home already has the
  park you're in when the app is open.
