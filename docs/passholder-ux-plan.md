# Passholder UX refresh — plan and progress

Branch `feature/passholder-ux`, worktree-isolated, based on `7ca9270`. Another session owns
reliability, privacy, persistence and the alerts server; this branch owns navigation, visual
design, logging, savings math and their tests.

**Resume here:** see "Progress" below. Everything new lives in `ParkTrac/Passholder/` (a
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
| Ledger math | `swift test` in a Linux container (`ParkTrac/Passholder/Ledger` is pure Foundation) | 70 tests pass |
| Every file parses | `swiftc -parse`, same container | passes |
| Mac build, unit tests | `.github/workflows/ios.yml` | CHECK_BUILD |
| UI tests, screenshots, accessibility audit | `.github/workflows/ux.yml`, on commits with `[ui]` in the message | CHECK_UI |

UI tests launch with made-up records: `-demoData empty|typical|large`. They live in memory, only in
debug builds on a simulator (`Passholder/Services/DemoData.swift`). The real store isn't opened.

Before this branch the unit tests didn't compile (`CommunityHistoryTests` called main-actor code), so
there is no passing baseline to compare with. Four older tests were also wrong; their fixes are copied
from the default branch (f26267e), so they merge cleanly.

## Merging with the other branches

Order: reliability (`claude/dazzling-fermat-6jzua5`), then this branch, then the passholder tools
(`codex/passholder-tools`).

**Reliability.** It reached the default branch on Jan 1, 2027 (00ab33e), after this branch started.
This branch hasn't taken it in yet. Eight files conflict in a trial merge (`git merge-tree`), none of
them in `Passholder/`:

| File | Do this |
|---|---|
| `ContentView.swift` | Keep this branch's. Add `UnsavedChangesBanner()` under `StorageWarningBanner()` |
| `Views/Settings/PassSavingsView.swift` | Keep this branch's. The screen it fixes is gone; `Passholder/Passes/` replaces it |
| `Views/Settings/RenewPassSheet.swift` | Keep reliability's. `onRenew` throws in both; check that `PassDetailView` still passes a throwing closure |
| `Views/Settings/SettingsView.swift` | Keep both: this branch's Resort and Look sections and Done button, and reliability's alert status, storage details and parking-sharing question |
| `Views/Stats/SpendingView.swift` | Keep this branch's. Saving and its errors are in `PurchaseLogView` now |
| `Services/PersistenceController.swift` | Keep reliability's. Move the demo-data check (debug builds on a simulator only) into `opened`, ahead of `StorageOpener().open()` |
| `CLAUDE.md` | One line, the list of what the tests cover: join the two |
| `TestFlight/WhatToTest.en-US.txt` | Keep this branch's ending and add reliability's checks above it; 4,000 characters at most |

Afterwards:

- `ActivityLogger.insert` can call reliability's `insertAndSave`. Until then it saves, and removes the
  record again if that fails, on its own.
- `ReturnTimeLogger.log` and friends throw there. This branch doesn't call them from new code.
- `LiveUpdates` (this branch) runs everything that used to follow a refresh in `ParkMapView`.
  A change to that list belongs in `LiveUpdates.afterRefresh()` now.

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
