// Shared parking lot layouts: phones whose owner turned on "Help Map This Lot" send anonymous
// "this row is here" samples (lot, section, row, GPS point — nothing about the person). Everyone
// downloads the average position of each row, so the car locator can guess the row for lots it has
// no map for, and which way mapped rows are numbered.
//
// One sample is where one car was parked, so samples never leave the server: a row is published
// only as an average, and only once MIN_SAMPLES_PER_ROW have been sent in the last 90 days.
//
// Storage (Deno KV): ["pk", resortSlug, lot, section, id] → Sample, kept for 90 days, at most
// maxPerRow per row and maxPerSection per section (oldest dropped).

import { RESORTS } from "./history.ts";

export interface Sample {
  lot: string;
  section: string;
  row: string;
  latitude: number;
  longitude: number;
  at: number;
}

/** One published row: the average of its samples */
export interface RowPosition {
  lot: string;
  section: string;
  row: string;
  latitude: number;
  longitude: number;
}

export const PARKING_RETENTION_DAYS = 90;
export const MIN_SAMPLES_PER_ROW = 3;

export const PARKING = {
  /** Per row, so a busy row can't push a quiet one below the minimum */
  maxPerRow: 10,
  maxPerSection: 400,
  retentionSeconds: PARKING_RETENTION_DAYS * 86_400,
  /** Rough boxes around each resort — samples outside are rejected */
  bounds: {
    waltdisneyworldresort: [28.30, -81.65, 28.45, -81.45],
    universalorlando: [28.40, -81.50, 28.50, -81.40],
    seaworldorlandoresort: [28.39, -81.48, 28.43, -81.44],
  } as Record<string, [number, number, number, number]>,
};

const text = (v: unknown, max: number): v is string => typeof v === "string" && v.trim().length > 0 && v.length <= max;

/** App versions that ask before sharing send this. Earlier versions shared by default. */
export const CONSENT_VERSION = 1;

/** True when the phone's owner turned sharing on after being told what it sends. */
export function hasConsent(body: unknown): boolean {
  const consent = (body as { consent?: unknown } | null)?.consent;
  return typeof consent === "number" && consent >= CONSENT_VERSION;
}

/** A clean sample, or an error message. */
export function parseSample(body: unknown, now: number): { slug: string; sample: Sample } | string {
  // deno-lint-ignore no-explicit-any -- untrusted JSON, checked field by field
  const b = body as any;
  if (!b || typeof b !== "object") return "body must be an object";
  if (!RESORTS.some((r) => r.slug === b.resort)) return "bad resort";
  if (!text(b.lot, 40) || typeof b.section !== "string" || b.section.length > 40 || !text(b.row, 10)) {
    return "bad lot/section/row";
  }
  const lat = b.latitude, lon = b.longitude;
  const box = PARKING.bounds[b.resort];
  if (typeof lat !== "number" || typeof lon !== "number" || !box) return "bad location";
  if (lat < box[0] || lat > box[2] || lon < box[1] || lon > box[3]) return "location outside the resort";
  return {
    slug: b.resort,
    sample: { lot: b.lot.trim(), section: b.section.trim(), row: b.row.trim(), latitude: round(lat), longitude: round(lon), at: now },
  };
}

/** About a meter: enough to tell rows apart */
const round = (degrees: number) => Math.round(degrees * 1e5) / 1e5;

/** Samples taken before the 90 days began, including ones stored under the old two-year rule */
const isPastRetention = (sample: Sample, now: number) => now - sample.at >= PARKING.retentionSeconds;

/** The average position of every row with enough samples; rows with fewer are left out. */
export function averageRows(samples: Sample[], minimum = MIN_SAMPLES_PER_ROW): RowPosition[] {
  const rows = new Map<string, Sample[]>();
  for (const s of samples) {
    const key = JSON.stringify([s.lot, s.section, s.row]);
    rows.set(key, [...(rows.get(key) ?? []), s]);
  }
  const mean = (values: number[]) => round(values.reduce((a, b) => a + b, 0) / values.length);
  return [...rows.values()].filter((r) => r.length >= minimum).map((r) => ({
    lot: r[0].lot,
    section: r[0].section,
    row: r[0].row,
    latitude: mean(r.map((s) => s.latitude)),
    longitude: mean(r.map((s) => s.longitude)),
  }));
}

const json = (body: unknown, status = 200, cache = false) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...(cache ? { "cache-control": "public, max-age=3600" } : {}) },
  });

export function createParking(deps: { kv: Deno.Kv; now?: () => number }) {
  const now = deps.now ?? (() => Date.now() / 1000);
  const { kv } = deps;

  async function add(req: Request): Promise<Response> {
    const body = await req.json().catch(() => null);
    const parsed = parseSample(body, now());
    if (typeof parsed === "string") return json({ error: parsed }, 400);
    // An older app version: answer as before, but keep nothing nobody agreed to share
    if (!hasConsent(body)) return json({ ok: true, stored: false });
    const { slug, sample } = parsed;
    const prefix = ["pk", slug, sample.lot, sample.section];
    await kv.set([...prefix, `${Math.round(sample.at)}-${crypto.randomUUID()}`], sample, {
      expireIn: PARKING.retentionSeconds * 1000,
    });
    // Keys sort oldest first: count back from the newest and drop what's over a limit or too old
    const stored: { key: Deno.KvKey; value: Sample }[] = [];
    for await (const e of kv.list<Sample>({ prefix })) stored.push(e);
    const perRow = new Map<string, number>();
    let kept = 0;
    for (const { key, value } of stored.reverse()) {
      const inRow = perRow.get(value.row) ?? 0;
      if (isPastRetention(value, now()) || inRow >= PARKING.maxPerRow || kept >= PARKING.maxPerSection) {
        await kv.delete(key);
      } else {
        perRow.set(value.row, inRow + 1);
        kept++;
      }
    }
    return json({ ok: true, stored: true });
  }

  /** Row averages, never samples. Still under "samples", the name app versions already read. */
  async function list(url: URL): Promise<Response> {
    const slug = url.searchParams.get("resort") ?? "";
    if (!RESORTS.some((r) => r.slug === slug)) return json({ error: "bad resort" }, 400);
    const samples: Sample[] = [];
    for await (const e of kv.list<Sample>({ prefix: ["pk", slug] })) {
      if (!isPastRetention(e.value, now())) samples.push(e.value);
    }
    return json({ samples: averageRows(samples) }, 200, true);
  }

  /** Deletes samples past the 90 days that Deno KV hasn't expired itself. Returns how many. */
  async function prune(): Promise<number> {
    let dropped = 0;
    for await (const e of kv.list<Sample>({ prefix: ["pk"] })) {
      if (!isPastRetention(e.value, now())) continue;
      await kv.delete(e.key);
      dropped++;
    }
    return dropped;
  }

  return { add, list, prune };
}
