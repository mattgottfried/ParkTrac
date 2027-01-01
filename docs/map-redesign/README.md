# Map redesign: brief

Nothing here is built yet. The UX refresh comes first, then new mockups, then the code.

## Order of work

1. **Wait for both branches.** `feature/passholder-ux` and `codex/passholder-tools` each change
   `ParkMapView.swift`. Start from the default branch once both are merged (order and script:
   `docs/codex-passholder-handoff.md` on the tools branch).
2. **Get the tests running.** At 00ab33e the GitHub run stopped before any test: the compiler gave
   up on a long expression at `ParkMapView.swift:587`. The UX branch splits that expression. Run the unit
   tests on the merged code and fix what fails before changing the map.
3. **Make new mockups** from screenshots of the refreshed app, and show them to the owner. Write no
   map code until they've picked. The refresh has new tabs (Home, Parks, Log, Savings, My Trips) and
   the tools branch adds discount pins and a tag button to the map, so the controls need a new look.
4. **Build what was picked**, on its own branch.

## What the owner has chosen

| Decision | Choice |
|---|---|
| Base map | Apple Maps (MapKit). No Mapbox or Google, and no drawn map of our own (illustrated maps were added and removed in December) |
| Park view | `recommended.png`: liked |
| Zoomed in | `zoomed-in.png`: the same pins. **No ride names beside pins, no show or food pins** |
| Process | Mockup first, then build |

`recommended.html` and `zoomed-in.html` open in a browser and can be edited into new mockups. The
map art is drawn from OpenStreetMap (© OpenStreetMap contributors, ODbL) to look like Apple Maps; it
isn't a screenshot. Waits are real, from 2:37 PM on Jan 1 2027; the plan and Must-Dos are samples.

## The design

- **Framing.** Picking a park fits its rides into the space above the list and below the controls,
  instead of centering on the park's own coordinate. Outside the park is dimmed.
- **Three sizes of pin**, so they don't pile up:
  - Full: Must-Dos and plan stops. Navy circle, white number, a partial ring whose length and color
    both show the wait. Gold for the next stop, a number on plan stops, a star on other Must-Dos,
    "Down" when it's down.
  - Chip: other rides. White capsule with a colored border.
  - Dot: a ride whose chip would overlap another pin. It becomes a chip when you zoom in.
- **Colors** by wait: under 30 green, 30–59 yellow, 60 and up red. Numbers are never white on yellow
  (today's pins are, at about 1.7:1 contrast).
- **Switch**: Wait now / vs usual / Walk changes what every pin shows.
- **Plan**: the walk to the next stop in gold, later legs dotted.
- **Land names** in the display serif, and one control group instead of loose circle buttons.
- Tapping a pin opens the ride sheet, as it does now. VoiceOver must read the ride's name and wait,
  since the name isn't on the map.

## Why: today's pins when a park is picked

iPhone-size map, list at its collapsed height. Worked out from ride coordinates, not measured on a phone.

| Park | Pins | Overlapping | Hidden behind the list |
|---|---|---|---|
| Magic Kingdom | 30 | 29 | 0 |
| EPCOT | 16 | 13 | 12 |
| Islands of Adventure | 16 | 16 | 2 |
| Hollywood Studios | 12 | 10 | 7 |
| Animal Kingdom | 10 | 8 | 0 |
| Universal Studios Florida | 12 | 12 | 3 |
| Epic Universe | 12 | 9 | 4 |
| SeaWorld | 14 | 12 | 8 |

## Building it

- Keep `StyledMapUIView` and its rules in CLAUDE.md ("Keeping the app smooth"): a pin redraws only
  when its `RidePinContent` changes, pins have a `shadowPath`, lookups go through the indexes.
- Put pin sizing and overlap, park framing, ring length and the three switch values in pure
  functions with unit tests. Recompute pin sizes when the zoom settles, not on every frame.
- Usual waits: `GoodTimeService.usuals`. Walking times: `WalkEstimate`. Plan: `ItineraryService.live`.
- `MapFocus.decide` ties the park filter to the zoom span. Fitting a park changes the span, so check
  that every park, large ones included, still counts as "in focus".
- **Unproven:** whether `MKDirections` has walking routes inside the parks. Test several ride pairs at
  each resort first. If not, draw straight legs or leave the line out; don't show a made-up path.
- **Unproven:** how land names get their positions. No source in the app has them today.
- Check every park, light and dark, large text, Reduce Motion, and a small iPhone.
- Update CLAUDE.md and `TestFlight/WhatToTest.en-US.txt`. Merges get `[ci skip]` unless the owner asks
  for a build. A push to the default branch also redeploys the live alert server.

## Before the next TestFlight build

The UX branch adds synced fields. Deploy the CloudKit schema to Production first, or those records
won't sync between phones (`docs/passholder-ux-plan.md` on that branch).
