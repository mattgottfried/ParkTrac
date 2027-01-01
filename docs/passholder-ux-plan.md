# Passholder UX refresh — plan and progress

Branch `feature/passholder-ux`, worktree-isolated, based on `7ca9270`. Another session owns
reliability, privacy, persistence and the alerts server; this branch owns navigation, visual
design, logging, savings math and their tests.

**Resume here:** see "Still open" below. Everything new lives in `ParkTrac/Passholder/` (a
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
| 9 | Mac build, unit and UI tests, screenshots, accessibility, final review | done on iPhone; iPad put aside |

"Done" means written. See "Checks" for what has actually been run.

## Checks

Run on Jan 1, 2027 on a Mac with Xcode 27.3, in iOS 27.3 simulators.

| Check | Where | Result |
|---|---|---|
| Ledger math alone | `swift test` in a Linux container | 71 passed. The same tests are in the unit tests below |
| Build, schemes ParkTrac and ParkTracUITests | Mac | Succeeds |
| Unit tests | iPhone 16 Pro Max | 624 run, 622 passed, 2 failed: see below |
| `PassholderFlowTests` | iPhone 17 | 15 of 15 passed |
| `ScreenshotTests`: light, dark, largest text, nothing logged | iPhone 16 Pro Max | 4 of 4 passed at 43e08ec. All 39 pictures looked at |
| The same, before the last fixes | iPhone SE, 17, 18 Pro Max | 4 of 4 passed on each. All pictures looked at |
| `AccessibilityAuditTests` | iPhone 16 Pro Max | Passes; it lists findings rather than failing. What's left on the list are false readings: white on the navy gradient, text partly under the tab bar or Save bar, and headings it expects to be cut off that the pictures show whole |
| VoiceOver labels and order, by hand | iPhone 17 | Home, Savings, Log, the dining form and the place list read in order, with estimated and confirmed spoken |
| Large history: 400 visits, 2,400 purchases | iPhone 16 Pro Max | Activity opens in about 5 s and Savings in 13 s on a busy Mac, including the test's own waiting. On the iPhone 17, Savings took 6 s |

Taps, counted by the tests: a visit takes 1 from Home and 2 from any other tab; merchandise 3 plus the
amount; dining with a discount 4 plus the amount.

Not checked: an iPad, a real iPhone, iCloud sync between two phones, and `ux.yml` on GitHub.

**The two failing unit tests** are both in the reliability work, and neither loses data:

- `RecordSavingTests.testAStoreThatRefusesWrites`: after a refused save, the retry could add a record
  twice. Fixed on `codex/passholder-tools` (418cca3), so it passes once that branch is joined.
- `StorageTests.testYourDataIsNeverTouchedWhenItCantBeOpened`: the test lets go of the first store too
  early, so it passes or fails by timing. Holding the store open (`withExtendedLifetime`) passed 25
  times out of 25. Left for the reliability owner.

UI tests launch with made-up records: `-demoData empty|typical|large`. They live in memory, only in
debug builds on a simulator (`Passholder/Services/DemoData.swift`). The real store isn't opened.

On a Mac:

```bash
xcodebuild test -project ParkTrac.xcodeproj -scheme ParkTrac -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max'
xcodebuild test -project ParkTrac.xcodeproj -scheme ParkTracUITests -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max'
```

Before this branch the unit tests didn't compile (`CommunityHistoryTests` called main-actor code), so
there is no passing baseline to compare with. Four older tests were also wrong; the reliability work
fixed those.

## Fixed since the first screenshots

The fifteen things found in the first pictures, and what a second read of the whole diff turned up.

| Item | Now |
|---|---|
| 1. One-tap visit card missing | Fixed. An empty `Group` never runs `onAppear`; both it and `HomeMilestone` sit in a real container. A UI test checks the card at launch |
| 2. New visit missing from Activity | It was the test: opening a link relaunched the app and rebuilt the made-up records. The test now gets there by tapping |
| 3. "On Pace For" too low | Worked out per pass from its own start, then added up. Needs 30 days of every pass with value |
| 4–5. Largest text | Amounts stay on one line, rows stack, the hero fits. Checked again at the largest size (AX5) |
| 6. Resort menu in the toolbar | In the page |
| 8. Gold buttons | One label color, `Theme.onAccent`. Small gold text is `Theme.accentText`, since `Theme.accent` was 3.2:1 on white; Cancel, the resort menu and the form menus too |
| 9. System backgrounds | `.canvasBackground()` everywhere, and behind the banners |
| 10. Blocked-out notices | One line with the names |
| 11. Cancel in a pushed form | Added |
| 12. "No park information right now" | Shown only after the park list has loaded |
| 13–15. Tests and `ux.yml` | Fixed. `ux.yml` itself hasn't been run since |
| Discounts | The suggestion is the one that restaurant or shop really gives: `PlaceDiscounts`, from Disney's and Universal's own lists |
| Suggested park | Follows the last ride or visit logged today when location doesn't say. It ignored rides |
| Pass perks (`APOffersData`) | Read against the parks' pages. Every Disney pass includes standard parking, PhotoPass is a $109 add-on, and Early Theme Park Entry is for hotel guests, so it's off the list. Platinum's one Halloween Horror Nights admission comes from search excerpts of Universal's page, which wouldn't load |
| Save after choosing a place | The keypad came back over the Save button. It's put away first now, with a UI test |
| Small buttons | Edit, Undo, See All and the like take a tap over a full 44 points (`TextButtonStyle`) |
| Largest text | The greeting gives way so savings show first, and Log Visit and Edit stack |
| VoiceOver | Money fields no longer say their caption twice |
| Activity with years of records | The spreadsheets are written when shared, not each time the screen draws |
| Edit and Delete | Edit is at the top of every entry, and the saved message no longer covers Delete |
| Estimates | An estimate stays one when it's edited, refunded, or the pass changes |

## Still open

- **iPad (item 7)**: Savings and Activity toolbar buttons fall into "…", a gap above Activity's Day /
  Trip / Park control, and the form's bottom bar looks wider than its sheet. Put aside on Jan 1, 2027:
  iPhone only for now. Nothing has been checked on an iPad since the fixes.
- **The Parks panel at the largest text size** cuts off names ("Walt Di…"). It's the older ride panel,
  and the map is about to be redesigned.
- **Places the parks' lists don't settle** (21 Disney shops, and some restaurants at the Swan, Dolphin,
  Four Seasons and Universal's hotels): the form says it isn't sure. Fill them in from a receipt or
  the sign at the register.
- **Possibly closed**, by fan sites only, and still in the app's lists: Mama Melrose's, PizzeRizzo,
  Restaurantosaurus, the 4 Rivers food truck.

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
