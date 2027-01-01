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

CHECKS

## Joining the three branches

Order: reliability (in the base already), session 2's `feature/passholder-ux`, then this.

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
| `DeepLinkRouter`, `SettingsView`, `PersistenceController`, `RenewPassSheet`, `CLAUDE.md` | Both sides' changes |
| `Pocket/PocketForms.swift`, `Pocket/PocketRows.swift`, `PocketFormTests.swift` | Replaced by the ones in `docs/passholder-integration/` |
| `hooks.patch` | The small edits below |

The hooks, all in `hooks.patch`:

- `ContentView`: `UnsavedChangesBanner()` (session 1), `PassPocketBar(resort:)` above the tabs, `.pocketHost(appState:viewModel:)`, `case .tools`, and links that close the tools first. Its Quick Log sheet stays closed while the tools are open, because they show Quick Log over themselves.
- `AppRoute.tools(PocketTool?)`, and a Passholder Tools row at the bottom of Savings.
- `DeepLinkRouter`: session 2's links and `tools` side by side.
- `SettingsView`: session 2's Done button, which the merge drops.
- `PersistenceController`: session 2's demo-data check, moved ahead of session 1's `StorageOpener().open()`.
- `LogPrefill.method`: lets a form open with the price before the discount. Without it, the calculator's figures could land a cent off, or a typed percentage would count as confirmed.
- `PocketCatalog.isEligible` asks `DiscountRules.isEligible`, so there's one list of rules.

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

- **CloudKit**: session 2 adds saved fields. Deploy the schema to Production before the next TestFlight build, or records using them won't sync. This branch adds none.
- **Offers list**: a few entries in `APOffersData` don't match what the parks' pages say. See the list at the end of this section. They weren't changed here.

| Offer in the app | What search excerpts of the parks' pages said (Jan 1, 2027) |
|---|---|
| `disney_dining_15`: 15% dining | Generally 10% ([dining discounts](https://disneyworld.disney.go.com/passholder-program/passholder-benefits-and-discounts/dining-discounts/)) |
| `disney_merch_15`: 15% merchandise | Up to 20% ([discounts](https://disneyworld.disney.go.com/passholder-program/passholder-benefits-and-discounts/)) |
| `disney_photopass`: included with Incredi-Pass | A paid add-on for any pass ([passes](https://disneyworld.disney.go.com/passes/)) |
| `disney_parking`: Sorcerer and up | Standard parking comes with an Annual Pass ([parking](https://disneyworld.disney.go.com/guest-services/parking/)) |
| `disney_early_entry`: Pirate and up | Nothing found that says passholders get it |
| `universal_hhn`: discounted tickets | One admission with Platinum ([offers](https://www.universalorlando.com/web/en/us/tickets-packages/annual-passes/hhn-offers)) |

The parks' sites can't be opened from where this was written, so these come from search results, not the pages themselves. Check them before changing the list. The Benefits screen labels each entry as checked or not.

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
