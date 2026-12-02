#!/usr/bin/env python3
"""OpenStreetMap export → ParkTrac/ParkMaps.json (the illustrated park map layer).

    python3 tools/park-maps/genmaps.py fetch universal  > /tmp/universal.osm.json   # Overpass download
    python3 tools/park-maps/genmaps.py build /tmp/universal.osm.json ParkTrac/ParkMaps.json

`build` reads one or more Overpass JSON exports (`out geom`) and writes every park found in
them, replacing parks of the same name already in the output file (so resorts can be added
one at a time). Coordinates are stored as integer micro-degrees in flat [lat, lon, lat, lon…]
arrays, simplified to ~0.7 m. Map data © OpenStreetMap contributors, ODbL.
"""
import json, math, os, sys, urllib.parse, urllib.request

RESORTS = {
    # resort → ([bbox (south, west, north, east), …], ParkGroup rawValue)
    'universal': ([(28.455, -81.485, 28.485, -81.430),     # Studios, Islands, Volcano Bay
                   (28.432, -81.455, 28.455, -81.435)],    # Epic Universe
                  'Universal Orlando'),
}

# Parks to draw, by their OSM name (keeps out the resort-wide outline and neighbours like Fun Spot)
PARKS = {
    'Universal Orlando': {'Universal Studios Florida', 'Universal Islands of Adventure',
                          'Universal Volcano Bay', 'Universal Epic Universe'},
}

QUERY = """[out:json][timeout:180];
(way["tourism"~"^(theme_park|water_park)$"]({bb}); relation["tourism"~"^(theme_park|water_park)$"]({bb}););
out geom;
(way["tourism"~"^(theme_park|water_park)$"]({bb}); relation["tourism"~"^(theme_park|water_park)$"]({bb});)->.p;
.p map_to_area->.a;
(
  way(area.a)["highway"];
  nwr(area.a)["building"];
  nwr(area.a)["natural"];
  nwr(area.a)["landuse"];
  nwr(area.a)["leisure"];
  nwr(area.a)["water"];
  way(area.a)["waterway"];
  way(area.a)["roller_coaster"];
  nwr(area.a)["attraction"];
  nwr(area.a)["place"];
  way(area.a)["railway"];
  way(area.a)["barrier"="hedge"];
  nwr(area.a)["area:highway"];
  nwr(area.a)["tourism"="attraction"];
  nwr(area.a)["theme_park"];
);
out geom;
"""

# Kinds, in draw order (the app draws them in this order too).
KINDS = ['land', 'green', 'trees', 'water', 'plaza', 'service', 'path', 'building', 'attraction', 'track', 'rail']
PATH_WIDTH = {  # metres — guest walkways
    'pedestrian': 9, 'footway': 4, 'path': 3, 'steps': 3, 'living_street': 6, 'cycleway': 3, 'corridor': 3,
}
SERVICE_WIDTH = {  # metres — backstage roads, drawn muted
    'service': 5, 'track': 4, 'unclassified': 6, 'residential': 6, 'tertiary': 8,
}


def fetch(resort):
    boxes, _ = RESORTS[resort]
    s = min(b[0] for b in boxes); w = min(b[1] for b in boxes)
    n = max(b[2] for b in boxes); e = max(b[3] for b in boxes)
    q = QUERY.replace('{bb}', f'{s},{w},{n},{e}')
    req = urllib.request.Request('https://overpass-api.de/api/interpreter',
                                 data=urllib.parse.urlencode({'data': q}).encode(),
                                 headers={'User-Agent': 'park-map-generator'})
    with urllib.request.urlopen(req, timeout=240) as r:
        sys.stdout.write(r.read().decode())


def fetch_api(resort, step=0.008, only_box=None):
    """Fallback when Overpass refuses the network: the main OSM API's /map call, tile by
    tile (it caps area and node count), merged into Overpass-style JSON with geometry."""
    import time
    import xml.etree.ElementTree as ET
    boxes, _ = RESORTS[resort]
    if only_box is not None:
        boxes = [boxes[only_box]]
    nodes, ways, rels = {}, {}, {}
    tiles = []
    for s, w, n, e in boxes:
        lat = s
        while lat < n:
            lon = w
            while lon < e:
                tiles.append((lat, lon, min(lat + step, n), min(lon + step, e)))
                lon += step
            lat += step
    for lat, lon, top, right in tiles:
        url = (f'https://api.openstreetmap.org/api/0.6/map?bbox='
               f'{lon:.5f},{lat:.5f},{right:.5f},{top:.5f}')
        req = urllib.request.Request(url, headers={'User-Agent': 'park-map-generator'})
        with urllib.request.urlopen(req, timeout=120) as r:
            root = ET.fromstring(r.read())
        for el in root:
            tags = {t.get('k'): t.get('v') for t in el.findall('tag')}
            if el.tag == 'node':
                nodes[el.get('id')] = (float(el.get('lat')), float(el.get('lon')))
            elif el.tag == 'way':
                ways[el.get('id')] = ([nd.get('ref') for nd in el.findall('nd')], tags)
            elif el.tag == 'relation':
                rels[el.get('id')] = ([(m.get('type'), m.get('ref'), m.get('role'))
                                       for m in el.findall('member')], tags)
        print(f'tile {lat:.3f},{lon:.3f}: {len(nodes)} nodes {len(ways)} ways', file=sys.stderr)
        time.sleep(1)  # be gentle with the shared API

    def geom(refs):
        return [{'lat': nodes[r][0], 'lon': nodes[r][1]} for r in refs if r in nodes]

    elements = [{'type': 'way', 'id': int(i), 'tags': t, 'geometry': geom(refs)} for i, (refs, t) in ways.items()]
    for i, (members, t) in rels.items():
        mem = [{'type': 'way', 'ref': int(ref), 'role': role, 'geometry': geom(ways[ref][0])}
               for typ, ref, role in members if typ == 'way' and ref in ways]
        elements.append({'type': 'relation', 'id': int(i), 'tags': t, 'members': mem})
    json.dump({'elements': elements}, sys.stdout)


# ---------- geometry ----------

def ring_of(way):
    return [(p['lat'], p['lon']) for p in way.get('geometry', []) if p]


def is_closed(pts):
    return len(pts) >= 4 and pts[0] == pts[-1]


def stitch(segments):
    """Join relation member ways end-to-end into closed rings."""
    segs = [list(s) for s in segments if len(s) >= 2]
    rings = []
    while segs:
        cur = segs.pop(0)
        changed = True
        while not (len(cur) >= 4 and cur[0] == cur[-1]) and changed:
            changed = False
            for i, s in enumerate(segs):
                if s[0] == cur[-1]: cur += s[1:]
                elif s[-1] == cur[-1]: cur += s[::-1][1:]
                elif s[-1] == cur[0]: cur = s + cur[1:]
                elif s[0] == cur[0]: cur = s[::-1] + cur[1:]
                else: continue
                segs.pop(i); changed = True; break
        if len(cur) >= 4 and cur[0] == cur[-1]:
            rings.append(cur)
    return rings


def polygons_of(el):
    """→ list of rings (outer + inner, drawn even-odd) or [] if not an area."""
    if el['type'] == 'way':
        pts = ring_of(el)
        return [pts] if is_closed(pts) else []
    if el['type'] == 'relation':
        outers = [ring_of(m) for m in el.get('members', []) if m.get('type') == 'way' and m.get('role') != 'inner']
        inners = [ring_of(m) for m in el.get('members', []) if m.get('type') == 'way' and m.get('role') == 'inner']
        return stitch(outers) + stitch(inners)
    return []


def simplify(pts, tol_m=0.7):
    if len(pts) < 3:
        return pts
    lat0 = pts[0][0]
    kx, ky = math.cos(math.radians(lat0)) * 111320, 110540
    xy = [(p[1] * kx, p[0] * ky) for p in pts]
    keep = [False] * len(pts); keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        a, b = stack.pop()
        (x1, y1), (x2, y2) = xy[a], xy[b]
        dx, dy = x2 - x1, y2 - y1
        L = math.hypot(dx, dy) or 1e-9
        best, bi = 0, None
        for i in range(a + 1, b):
            x, y = xy[i]
            d = abs(dy * x - dx * y + x2 * y1 - y2 * x1) / L if L > 1e-6 else math.hypot(x - x1, y - y1)
            if d > best: best, bi = d, i
        if bi is not None and best > tol_m:
            keep[bi] = True; stack += [(a, bi), (bi, b)]
    return [p for p, k in zip(pts, keep) if k]


def flat(pts):
    out = []
    for lat, lon in pts:
        out += [round(lat * 1e6), round(lon * 1e6)]
    return out


def point_in(pt, ring):
    y, x = pt; c = False
    for i in range(len(ring)):
        y1, x1 = ring[i]; y2, x2 = ring[i - 1]
        if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
            c = not c
    return c


def centroid(ring):
    a = cx = cy = 0
    for i in range(len(ring) - 1):
        y0, x0 = ring[i]; y1, x1 = ring[i + 1]
        f = x0 * y1 - x1 * y0
        a += f; cx += (x0 + x1) * f; cy += (y0 + y1) * f
    if abs(a) < 1e-14:
        return ring[0]
    return (cy / (3 * a), cx / (3 * a))


def area_m2(ring):
    lat0 = ring[0][0]
    kx, ky = math.cos(math.radians(lat0)) * 111320, 110540
    s = 0
    for i in range(len(ring) - 1):
        s += ring[i][1] * kx * ring[i + 1][0] * ky - ring[i + 1][1] * kx * ring[i][0] * ky
    return abs(s) / 2


# ---------- classification ----------

def classify(t):
    """OSM tags → (kind, extra) or None."""
    if t.get('roller_coaster') == 'track' or t.get('railway') == 'roller_coaster' \
            or t.get('attraction') == 'water_slide':
        return 'track', None
    if t.get('railway') in ('narrow_gauge', 'monorail', 'miniature', 'funicular'):  # park railways, not freight
        return 'rail', None
    if 'building' in t or t.get('man_made') == 'building':
        if t.get('attraction') or t.get('tourism') == 'attraction' or t.get('roller_coaster') == 'building':
            return 'attraction', None
        return 'building', None
    if t.get('natural') == 'water' or 'water' in t or t.get('landuse') in ('reservoir', 'basin') \
            or t.get('leisure') in ('swimming_pool', 'water_park') and t.get('tourism') != 'water_park':
        return 'water', None
    if t.get('waterway') in ('river', 'stream', 'canal'):
        return 'water', None
    if t.get('natural') in ('wood', 'tree_row', 'scrub') or t.get('landuse') == 'forest' or t.get('barrier') == 'hedge':
        return 'trees', None
    if t.get('landuse') in ('grass', 'meadow', 'village_green', 'flowerbed') or t.get('leisure') in ('park', 'garden') \
            or t.get('natural') in ('grassland', 'heath'):
        return 'green', None
    if t.get('area:highway') or (t.get('highway') in ('pedestrian', 'footway') and t.get('area') == 'yes') \
            or t.get('place') == 'square' or t.get('natural') in ('sand', 'beach'):
        return 'plaza', None
    hw = t.get('highway')
    if hw in PATH_WIDTH:
        return 'path', PATH_WIDTH[hw]
    if hw in SERVICE_WIDTH:
        return 'service', SERVICE_WIDTH[hw]
    if t.get('attraction') and not hw:
        return 'attraction', None
    return None


def is_land(t):
    """Themed lands: OSM maps them variously; all carry a name."""
    if not t.get('name'):
        return False
    return (t.get('theme_park') in ('area', 'land', 'zone')
            or t.get('place') in ('neighbourhood', 'quarter', 'locality')
            or t.get('tourism') == 'theme_park' and t.get('theme_park:type') == 'land'
            or t.get('landuse') in ('recreation_ground', 'leisure') and t.get('name')
            or t.get('attraction') == 'area')


LABEL_PREFIXES = ('The Wizarding World of Harry Potter: ', 'The Wizarding World of Harry Potter - ',
                  'Wizarding World - ', 'How To Train Your Dragon: ', 'How to Train Your Dragon - ')


def short_label(name):
    """Map label text: drop franchise prefixes so the land's own name fits."""
    for pre in LABEL_PREFIXES:
        if name.startswith(pre):
            return name[len(pre):]
    return name


# ---------- build ----------

def build(inputs, out_path, resort_raw):
    elements = []
    for p in inputs:
        elements += json.load(open(p))['elements']
    seen = set(); uniq = []
    for e in elements:
        k = (e['type'], e['id'])
        if k not in seen:
            seen.add(k); uniq.append(e)

    parks = []
    for e in uniq:
        t = e.get('tags', {})
        if t.get('tourism') in ('theme_park', 'water_park') and t.get('name') in PARKS.get(resort_raw, ()):
            rings = polygons_of(e)
            if rings:
                parks.append({'name': t['name'], 'rings': rings, 'features': [], 'labels': [],
                              'area': area_m2(rings[0])})
    if not parks:
        sys.exit('no park boundaries found')

    def owner(pt):
        for p in parks:
            if any(point_in(pt, r) for r in p['rings'][:1]):
                return p
        return None

    census = {}
    for e in uniq:
        t = e.get('tags', {})
        if t.get('tourism') in ('theme_park', 'water_park') and 'theme_park' not in t:
            continue
        land = is_land(t)
        c = None if land else classify(t)
        if not land and not c:
            continue
        kind, width = ('land', None) if land else c
        census[kind] = census.get(kind, 0) + 1
        if kind in ('path', 'service', 'track', 'rail') or (kind == 'water' and t.get('waterway')):
            line = ring_of(e) if e['type'] == 'way' else []
            if len(line) < 2:
                continue
            p = owner(line[len(line) // 2])
            if not p:
                continue
            f = {'k': kind if kind != 'water' else 'stream', 'g': [flat(simplify(line))]}
            if width: f['w'] = width
            p['features'].append(f)
            continue
        rings = polygons_of(e)
        if not rings:
            continue
        p = owner(centroid(rings[0]))
        if not p:
            continue
        if kind == 'land' and area_m2(rings[0]) > 0.6 * p['area']:
            continue  # a district or census area that happens to centre on the park
        f = {'k': kind, 'g': [flat(simplify(r)) for r in rings]}
        if kind == 'land':
            f['n'] = t['name']
            c0 = centroid(rings[0])
            p['labels'].append({'t': short_label(t['name']), 'lat': round(c0[0] * 1e6), 'lon': round(c0[1] * 1e6), 'kind': 'land'})
        p['features'].append(f)

    order = {k: i for i, k in enumerate(KINDS + ['stream'])}
    for p in parks:
        p['features'].sort(key=lambda f: order.get(f['k'], 99))

    existing = {'v': 1, 'attribution': '© OpenStreetMap contributors', 'parks': []}
    if os.path.exists(out_path):
        existing = json.load(open(out_path))
    names = {p['name'] for p in parks}
    out_parks = [p for p in existing['parks'] if p['name'] not in names]
    for p in parks:
        out_parks.append({'name': p['name'], 'resort': resort_raw,
                          'boundary': [flat(simplify(r)) for r in p['rings'][:1]],
                          'features': p['features'], 'labels': p['labels']})
    existing['parks'] = sorted(out_parks, key=lambda p: (p['resort'], p['name']))
    with open(out_path, 'w') as fh:
        json.dump(existing, fh, separators=(',', ':'))
    print('census', census, file=sys.stderr)
    for p in parks:
        kinds = {}
        for f in p['features']: kinds[f['k']] = kinds.get(f['k'], 0) + 1
        print(f"{p['name']}: {kinds} labels={[l['t'] for l in p['labels']]}", file=sys.stderr)
    print(f'{out_path}: {os.path.getsize(out_path) // 1024} KB', file=sys.stderr)


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] == 'fetch':
        fetch(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == 'fetch-api':
        fetch_api(sys.argv[2], only_box=int(sys.argv[3]) if len(sys.argv) > 3 else None)
    elif len(sys.argv) >= 4 and sys.argv[1] == 'build':
        resort = os.environ.get('RESORT', 'Universal Orlando')
        build(sys.argv[2:-1], sys.argv[-1], resort)
    else:
        sys.exit(__doc__)
