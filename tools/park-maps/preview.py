#!/usr/bin/env python3
"""Render a PNG preview of one park from ParkMaps.json, approximating the app's
IllustratedParkRenderer palette (needs Pillow).

    python3 tools/park-maps/preview.py ParkTrac/ParkMaps.json "Islands of Adventure" out.png [width]
"""
import json, math, sys
from PIL import Image, ImageDraw, ImageFont

C = {  # mirrors IllustratedMapStyle (0–255)
    'ground': (242, 235, 214), 'groundEdge': (189, 168, 133), 'green': (179, 212, 143),
    'trees': (107, 163, 102), 'treesEdge': (84, 135, 82), 'water': (120, 189, 224), 'waterEdge': (189, 227, 245),
    'plaza': (252, 245, 227), 'path': (255, 250, 235), 'pathCasing': (204, 184, 148), 'service': (227, 217, 191),
    'building': (230, 219, 204), 'buildingEdge': (168, 153, 135), 'attraction': (237, 199, 168),
    'attractionEdge': (179, 128, 97), 'shadow': (0, 0, 0, 36), 'track': (158, 51, 46), 'rail': (115, 84, 61),
    'label': (71, 51, 36),
}
CURATED = [('hogsmeade', (204, 199, 230)), ('diagon', (199, 189, 219)), ('ministry', (189, 184, 214)),
           ('harry potter', (199, 191, 224)), ('jurassic', (184, 219, 158)), ('skull island', (189, 204, 168)),
           ('seuss', (252, 199, 214)), ('marvel', (189, 214, 250)), ('toon', (252, 230, 143)),
           ('lost continent', (235, 214, 179)), ('port of entry', (250, 214, 173)), ('nintendo', (252, 194, 179)),
           ('celestial', (199, 209, 250)), ('dark universe', (189, 184, 204)), ('berk', (194, 224, 194)),
           ('springfield', (252, 235, 153)), ('dreamworks', (252, 214, 158)), ('kidzone', (252, 214, 158)),
           ('new york', (219, 214, 209)), ('san francisco', (245, 209, 189)), ('production central', (214, 219, 235)),
           ('hollywood', (250, 219, 204)), ('world expo', (204, 230, 245))]
PALETTE = [(250, 204, 158), (199, 219, 250), (214, 240, 189), (245, 199, 219), (219, 204, 245), (250, 235, 158),
           (184, 235, 230)]


def fnv(s):
    h = 2166136261
    for b in s.encode():
        h = ((h ^ b) * 16777619) & 0xFFFFFFFF
    return h


def land_color(name):
    low = name.lower()
    for k, c in CURATED:
        if k in low:
            return c
    return PALETTE[fnv(name) % len(PALETTE)]


def main(src, park_name, out, width=1600):
    data = json.load(open(src))
    park = next(p for p in data['parks'] if p['name'] == park_name)
    pts = [(f[i], f[i + 1]) for f in park['boundary'] for i in range(0, len(f) - 1, 2)]
    lat0 = sum(p[0] for p in pts) / len(pts) / 1e6
    kx = math.cos(math.radians(lat0))
    xs = [p[1] / 1e6 * kx for p in pts]; ys = [-p[0] / 1e6 for p in pts]
    minx, maxx, miny, maxy = min(xs), max(xs), min(ys), max(ys)
    pad = 0.04 * (maxx - minx)
    minx -= pad; maxx += pad; miny -= pad; maxy += pad
    SS = 2  # supersample
    W = width * SS; scale = W / (maxx - minx); H = int((maxy - miny) * scale)
    m_per_px = (maxx - minx) * 111320 / W

    def P(flat):
        return [(((flat[i + 1] / 1e6) * kx - minx) * scale, ((-flat[i] / 1e6) - miny) * scale)
                for i in range(0, len(flat) - 1, 2)]

    img = Image.new('RGB', (W, H), (236, 233, 226))
    d = ImageDraw.Draw(img, 'RGBA')
    px = lambda screen_pts: max(1, int(screen_pts * SS * 1.4))

    for ring in park['boundary']:
        d.polygon(P(ring), fill=C['ground'])
    feats = park['features']
    for f in feats:
        k = f['k']; rings = [P(g) for g in f['g'] if len(g) >= 4]
        if k == 'land':
            col = land_color(f.get('n', ''))
            for r in rings: d.polygon(r, fill=col + (191,))
        elif k == 'green':
            for r in rings: d.polygon(r, fill=C['green'])
        elif k == 'trees':
            for r in rings: d.polygon(r, fill=C['trees'], outline=C['treesEdge'])
        elif k == 'water':
            for r in rings:
                d.line(r + r[:1], fill=C['waterEdge'], width=px(5), joint='curve')
                d.polygon(r, fill=C['water'])
        elif k == 'stream':
            for r in rings: d.line(r, fill=C['water'], width=max(px(1.5), int(4 / m_per_px)))
        elif k == 'plaza':
            for r in rings: d.polygon(r, fill=C['plaza'], outline=C['pathCasing'])
    for f in feats:
        if f['k'] == 'service':
            for g in f['g']:
                d.line(P(g), fill=C['service'], width=int(max(f.get('w', 5) / m_per_px, 1.2 * SS)), joint='curve')
    paths = [f for f in feats if f['k'] == 'path']
    for casing in (True, False):
        for f in paths:
            w = max(f.get('w', 4) / m_per_px, 1.2 * SS)
            for g in f['g']:
                r = P(g)
                d.line(r, fill=C['pathCasing'] if casing else C['path'],
                       width=int(w + (1.6 * SS * 1.4 if casing else 0)), joint='curve')
    for k in ('building', 'attraction'):
        for f in feats:
            if f['k'] != k: continue
            for g in f['g']:
                r = P(g)
                if len(r) < 3: continue
                sh = [(x + 2 * SS, y + 2 * SS) for x, y in r]
                d.polygon(sh, fill=C['shadow'])
                d.polygon(r, fill=C[k], outline=C[k + 'Edge'])
    for f in feats:
        if f['k'] == 'track':
            for g in f['g']: d.line(P(g), fill=C['track'], width=px(1.6), joint='curve')
        elif f['k'] == 'rail':
            for g in f['g']: d.line(P(g), fill=C['rail'], width=px(1.4))
    mask = Image.new('L', (W, H), 0)
    md = ImageDraw.Draw(mask)
    for ring in park['boundary']:
        md.polygon(P(ring), fill=255)
    bg = Image.new('RGB', (W, H), (236, 233, 226))
    img = Image.composite(img, bg, mask)
    d = ImageDraw.Draw(img, 'RGBA')
    for ring in park['boundary']:
        r = P(ring); d.line(r + r[:1], fill=C['groundEdge'], width=px(2))

    try:
        font = ImageFont.truetype('DejaVuSans-Bold.ttf', 15 * SS)
    except OSError:
        font = ImageFont.load_default()
    for lab in park['labels']:
        x = ((lab['lon'] / 1e6) * kx - minx) * scale; y = ((-lab['lat'] / 1e6) - miny) * scale
        d.text((x, y), lab['t'].upper(), fill=C['label'], font=font, anchor='mm',
               stroke_width=3 * SS, stroke_fill=(255, 255, 255))
    img = img.resize((W // SS, H // SS), Image.LANCZOS)
    img.save(out)
    print(out, img.size)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 1600)
