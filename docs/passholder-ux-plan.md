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
| 2 | Saved-data fields, safe saving, undo | in progress |
| 3 | Quick Log: visit, purchase, ride, hotel, other | |
| 4 | Navigation: Home / Parks / Log / Savings / My Trips, profile button | |
| 5 | Home dashboard, Savings dashboard, passes | |
| 6 | Activity history: filters, edit, duplicate, delete with undo, export | |
| 7 | Recaps and milestones | |
| 8 | Siri, Shortcuts, widgets, receipt scanning | |
| 9 | UI tests, screenshots, accessibility, docs, final review | |
