# Claude handoff — passholder tools

Built by Claude Code session 3. The original brief is at the end of this file.

## Where it stands

Everything on the list below is built, in `ParkTrac/Pocket/` (25 files). This branch has the shared base merged in up to `00ab33e`, which includes session 1's reliability work. Session 2's branch isn't merged in; `docs/passholder-integration/combine.sh` joins it.

| Asked for | Where it is |
|---|---|
| Contextual logging | `PocketDraft` → `.pocketDraftSheet(item:)`; buttons on restaurants, hotels, reservations, offers, the parking spot, map pins, search results and past purchases. Nothing is saved without the form being shown first |
| Day bar | `PassPocketBar`, above the tabs |
| Calendar and year heatmap | `PocketCalendarView` |
| Discount calculator | `PocketCalculatorView` |
| Pass wallet | `PocketWalletView` |
| Benefits, Discounts Near Me, map filter | `PocketBenefitsView`, `PocketNearbyView`, the tag button on the Wait Times map |
| Search | `PocketSearchView` |
| Records and charts | `PocketRecordsView` |
| Display presets, setup, Hide Amounts, Outdoor Contrast | `PocketPreferences`, `PocketSetupView` |

Opened from Stats, Settings, the day bar, or `thrilltrack://tools` and `thrilltrack://tools/<search|calendar|calculator|wallet|benefits|nearby|records|setup>`.

## What was built and tested

On Jan 1, 2027, on a Mac with Xcode 27.3, in iOS 27.3 simulators. "Joined" is this branch plus session 2's at ebe0adc, put together by `combine.sh` in a throwaway folder.

| Check | Device | Result |
|---|---|---|
| This branch alone: build | Mac | Succeeds |
| This branch alone: unit tests | iPhone 16 Pro Max | 575 run at 6242ed2: 573 passed, 1 skipped, 1 failed (the `StorageTests` timing one below). Only a percentage label and tests changed since |
| `combine.sh` | Mac | Joins cleanly, hooks apply |
| Joined: build, schemes ParkTrac and ParkTracUITests | Mac | Succeeds |
| Joined: unit tests, `PocketScreenTests` included | iPhone 16 Pro Max | 705 of 705 passed |
| Joined: `PocketFlowTests` | iPhone 16 Pro Max | 7 of 8 passed together. `testAccessibilityAudit` stopped because Apple's audit tool lost the app between launches (no crash), and passed on its own right after |
| Joined: `PassholderFlowTests` | iPhone 16 Pro Max | 15 of 15 passed |
| Joined: pictures looked at (light, dark, large text, Hide Amounts, Outdoor Contrast) | iPhone 16 Pro Max | All looked at. Fixed: amounts, percentages and button words that broke over two lines at large text; the tools page named a different favorite restaurant than Records |
| Joined: used by hand with `-demoData typical` and `empty` | iPhone 16 Pro Max | `typical`, by hand: switched resort in the calculator, logged from it, undid it, opened a link while the tools were open. `empty` was covered by `testEverythingOpensWithNothingSaved`, not by hand |
| Updating over an older version, with made-up records in every saved type and photos | iPhone 16 Pro Max | From 7ca9270 (Dec 31) and 7b5adce (Dec 2) to the joined app: every record and photo kept, and the settings stored on the phone. Settings and records synced through iCloud can't be tested in the simulator |

Not checked: an iPad, a real iPhone, and iCloud sync.

**About the two tests that were failing on GitHub**

- `RecordSavingTests.testAStoreThatRefusesWrites`: SwiftData keeps a refused record and writes it with the next save that works, so a retry could add it twice. Fixed in `RecordSaving.save` (418cca3), with a test for the retry.
- The old waits that weren't cleared: this can't be reproduced on iOS 27.3, and a probe run on GitHub didn't confirm the suspected cause. The fix (3aaad86) is in, and clearing is now tested directly, but it hasn't been seen failing and then passing on iOS 26.5.

**Still open, in the reliability tests:** `StorageTests.testYourDataIsNeverTouchedWhenItCantBeOpened` passes or fails by timing. The test lets go of its first store too early; holding it open (`withExtendedLifetime`) passed 25 times out of 25. No data is at risk, and it was left as it is.

## Joining the three branches

Order: reliability (in the base and in session 2's branch already), session 2's `feature/passholder-ux`, then this. The kit fits session 2's branch as of ebe0adc, and needs it: the hooks use its `PlaceDiscounts`.

On a copy of this branch:

```bash
git fetch origin feature/passholder-ux
bash docs/passholder-integration/combine.sh            # merges, settles the conflicts, applies the hooks; no commit, no push
```

It can be undone with `git merge --abort`. If session 2's branch is already in the base by then, pass the base branch as the argument. `.github/workflows/passholder-tools.yml` does this join on every push and compiles it, so a change on either side that breaks it shows up.

What the script does, for doing it by hand:

| File | Result |
|---|---|
| `ContentView`, `PassSavingsView`, `SpendingView`, `LocationPickerView` | Session 2's version |
| `ParkMapView` | Both. Session 2's refresh list (`LiveUpdates`), this branch's discount pins and tag button |
| `DeepLinkRouter`, `SettingsView`, `CLAUDE.md` | Both sides' changes |
| `Pocket/PocketForms.swift`, `Pocket/PocketRows.swift`, `PocketFormTests.swift` | Replaced by the ones in `docs/passholder-integration/` |
| `hooks.patch` | The small edits below |

The hooks, all in `hooks.patch`:

- `ContentView`: `PassPocketBar(resort:)` above the tabs, `.pocketHost(appState:viewModel:)`, `case .tools`, and links that close the tools first. Its Quick Log sheet stays closed while the tools are open, because they show Quick Log over themselves.
- `AppRoute.tools(PocketTool?)`, and a Passholder Tools row at the bottom of Savings.
- `DeepLinkRouter`: session 2's links and `tools` side by side.
- `LogPrefill.method`: lets a form open with the price before the discount. Without it, the calculator's figures could land a cent off, or a typed percentage would count as confirmed.
- `PocketCatalog`: `isEligible`, `offer` and `basis` ask `DiscountRules` and `PlaceDiscounts`, so there's one list of rules, and the calculator, Discounts Near Me and the forms show the same discount for a place.

Afterwards `PocketCatalog.outdoorCart`, `docs/passholder-integration/` and `.github/workflows/passholder-tools.yml` can go.

### How this maps to session 2's routes

| Here | There, once joined |
|---|---|
| `PocketDraft.purchase`, `.visit` | `LogForm(action:prefill:)` with a `LogPrefill`. The calculator's tax, tip and full-price items go in their own fields |
| `PocketDraft.again` | `EntryActions.repeating` |
| `PocketDraft.editPurchase`, `.editVisit` | `PurchaseLogView`, `ParkingLogView`, `SavingLogView` or `VisitLogView` with `editing:` |
| Saved message, Undo, haptics | `LogCenter.didSave`, `SavedToast` |
| A purchase's discount, estimated or confirmed | `SavingsStore.shared.book.discount(of:)` |
| Renew, Upgrade or Compare | `AppRoute.pass(_:holder:)`, `.passes` |
| Display presets | The same choice also sets `PassholderPrefs.shared.home` |
| Park names | `PassPark.named` |

### Left as they are

- Session 2's `MilestonesView` (pass milestones) and Records here (personal bests, charts) are different screens. Both stay.
- Wallet recovery counts from the last renewal on record. Session 2's pass pages work by pass year, so the two can differ for someone who never logged a renewal.

## Needs you

- **iPad**: not checked, here or on session 2's branch. Put aside on Jan 1, 2027: iPhone only for now.
- **CloudKit**: session 2 adds saved fields. Deploy the schema to Production before the next TestFlight build, or records using them won't sync. This branch adds none.
- **Offers list**: `APOffersData` was read against the parks' own pages and corrected on session 2's branch, along with a discount for each restaurant and shop (`PlaceDiscounts`). Parking, PhotoPass and Early Theme Park Entry were settled the same way: every Disney pass includes standard parking, PhotoPass downloads are a $109 add-on, and Early Entry is for hotel guests, so it's off the list. One entry rests on search excerpts of Universal's pass page, which wouldn't load here: Platinum's one Halloween Horror Nights admission.

---

# The original brief

Branch codex/passholder-tools, based on 7ca9270. Preserve both Claude branches. Integrate reliability first, then the main UX navigation, then these tools. When wiring the UI, add one PassPocketBar(resort: appState.selectedResort) inside the AppState and WaitTimesViewModel environments, above the tab content or in Home. Keep PocketLedger.swift and any new Pocket files in the app target if project.pbxproj conflicts. The tests target is folder synced.

The selected resort defines the activity and history scope. Use Orlando local dates. Visit totals cover all credited holders and parking once. Wallet recovery is personal, since the last pass renewal, estimated using current tier rates. Purchases in the original PurchaseLog store post-discount spend. If Claude adds explicit historical discount fields, replace the estimate with the shared calculator. Never record a custom rate as an eligible standard-rate purchase.

The user prioritizes fast logging and accurate savings. Keep the current data model and avoid parallel persistence. Reuse Claude's logging routes where available. Avoid duplicate controls for equivalent features.

Validation requires Xcode on a Mac. Follow CLAUDE.md. Test the three-branch combination on iPhone and iPad with existing and empty stores. Check deep links, sheets, tab state, guest passes, duplicate transactions, purchase prefill, renewal boundaries and Dynamic Type. Keep pricing estimates labeled. No deployment authorized.

## Instructions for Claude Code session 3

You own the additional passholder UI tools. Read CLAUDE.md, inspect git status and check the other sessions' latest work. Work in your own worktree on codex/passholder-tools. Plan your own splits, implement and test autonomously, commit logically and keep this document updated. Preserve other sessions' work. Do not merge into the shared base or deploy. Session 1 owns reliability, persistence, privacy and server. Session 2 owns navigation, Home, central Quick Log, savings dashboard, core forms, timeline and financial rules. Avoid competing replacements. Use small integration hooks and provide a mapping to session 2's routes. If an equivalent feature exists, extend or reuse it.

### Starting point

Codex stopped at the user's request. Only the Swift helper in ParkTrac/Views/Settings/PocketLedger.swift, its Xcode target membership and the LocationPickerView directory adapter exist on this branch. No user-facing views or entry points are connected yet. The helper is a draft, not a new source of financial truth. Verify against the real branch and replace redundant code. The Stats location adapter currently constructs pickers to reuse rules. Extract pure shared inventory and eligibility functions if practical. Xcode has not run. The earlier local reliability work is intentionally excluded.

### Deliver all of the following

- Contextual logging. Reuse AddVisitSavingSheet, AddPurchaseView, RideDetailSheet and session 2 routes. Prefill restaurant, store, ride, reservation, hotel, parking, map, redeemed offer and repeat purchase details as appropriate. Pass context through a small shared draft adapter. Keep review/edit before save, cancellation, retry and undo. Never write duplicate records. Target two taps for suggested visits and five seconds for frequent purchases.
- Expandable active-day bar with elapsed time when known, selected park, visit value, spending, ride count, parking, reservations and quick actions. Show only during a current visit. Provide a discoverable tools entry even when inactive. Respect timers, banners, tab state and deep links.
- Interactive month calendar with resort markers, legend, monthly totals, year activity heatmap and selectable daily detail. Include purchases and rides even without a visit. Filter by holder/resort, preserve selection and let users correct past entries.
- Discount calculator with eligible subtotal, 10/15/20 percent presets, tier suggestion and custom percent. Use Decimal and localized input. $79.99 at 20% saves $16.00 and costs $63.99 before tax. Log via one prefilled purchase review. Keep tax, tips and excluded items separate. Never invent eligibility.
- Swipeable pass wallet with resort styling, optional colors, holder, tier, expiry countdown, cost recovery and tap-through benefits and restrictions. Reuse pass management, renewal and upgrade flows. Distinguish estimated and confirmed value.
- Benefits directory and Discounts Near Me map filter. Reuse APOffersView, allAPOffers, blockout data and existing location rules. Cover dining, stores, hotels, parking, promotions, events and lounges where data supports them. Show sources, eligibility, exclusions and verification dates when available. Flag unknowns. Use real coordinates only, existing permissions and a searchable offline list.
- Universal search for rides, restaurants, shops, purchases, visits, reservations, benefits and settings. Open the correct destination and offer contextual logging. Keep search local, responsive and accessible.
- Personal records, milestones and year-over-year comparisons. Include most visited park, top ride, favorite restaurant when supported, highest spending and savings days, average spend, logged hours, monthly streak, lifetime benefits and most valuable pass. Explain missing data. Use Swift Charts for tappable cumulative value vs cost, monthly spend, categories, visit activity and renewal progress. Drill into contributing records.
- Passholder, In the Park, Planning, Minimal and Custom display presets. Default to Passholder for pass owners. Integrate with session 2's persisted dashboard preferences. Provide skippable setup for resorts, passes, prices, expirations, party and goals through existing settings. Respect existing users and avoid duplicate onboarding.
- Interaction polish including accessible repeat/edit/delete with undo, long-press alternatives, refresh for live sources, loading and empty states, subtle haptics and animated totals after successful saves, collapsible sections, remembered filters and scroll position. Add optional outdoor contrast and discreet financial display including VoiceOver. Support Dynamic Type, dark mode, Reduce Motion, iPad and one-handed use. Use semantic midnight blue, teal, emerald and gold accents with resort variants.

Test rounding, locale, invalid inputs, eligibility, renewals, guests, park hopping, shared parking, day and year boundaries, offline use, edits, hidden/deleted items and empty data. Check compatibility with the two other branches in a disposable integration worktree when available. Report what was actually built and tested, screenshots when possible, exact remaining merge hooks and any blockers.
