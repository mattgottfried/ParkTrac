# Illustrated park maps

These scripts draw the maps in `ParkTrac/Passholder/Map/Illustrated/*.parkart` and the landmarks in
`Assets.xcassets/Landmarks`. They need Python 3 only (`look.py` also needs Node and Google Chrome).

**Credit is required.** The shapes come from OpenStreetMap: wherever these maps show, the app must show
"© OpenStreetMap contributors" (openstreetmap.org/copyright). The landmarks are our own simple drawings:
no logos, no characters.

## Redraw a park

Run these in this folder. `KEY` is one of `mk epcot dhs dak typhoon blizzard universal epic seaworld`,
or a backdrop: `disney-back universal-back seaworld-back`.

```bash
mkdir -p osm art
python3 osmget.py KEY        # current shapes from OpenStreetMap -> osm/
python3 restrooms.py         # restrooms of every park -> osm/restrooms.json
python3 appart.py KEY ../../ParkTrac/Passholder/Map/Illustrated
python3 landmarks.py ../../ParkTrac/Assets.xcassets/Landmarks
python3 check.py ../../ParkTrac/Passholder/Map/Illustrated/*.parkart
```

A backdrop also needs `osm/` for each park on it (see `parks=` in `parks.py`).

## What is where

| File | What it holds |
|---|---|
| `parks.py` | Each park's place, size, land colors, names and landmarks. **Edit this when a land opens, closes or is renamed.** |
| `parkart.py` | Draws a park, day or night |
| `backart.py` | Draws a resort's backdrop: same colors, no trees, footpaths or lamps |
| `appart.py` | Packs day and night into one `.parkart` file |
| `landmarks.py` | Writes the landmarks as day/night images |
| `check.py` | Reads the packed files back |
| `look.py`, `shots.mjs` | Pictures of parks on their backdrop, with names and landmarks (`look.py` explains the input) |

`universal` covers Universal Studios Florida, Islands of Adventure, CityWalk and Volcano Bay; `seaworld` covers
SeaWorld, Aquatica and Discovery Cove. `ioa` in `parks.py` only lends its lands to `universal`.

## Names

Use the official land names from the operator's own site, without ™ or ®. `\n` marks where a long name breaks
onto a second line.
