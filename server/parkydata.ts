// More Parky data for the app, translated to themeparks.wiki park/ride ids where it names rides:
//   GET /v1/parky/reliability?parkId=   30-day uptime + outages per ride        (cached 1 h)
//   GET /v1/parky/conditions?parkId=    NWS weather, lightning risk, alerts     (cached 2 min)
//   GET /v1/parky/tickets?resort=&date= one-day gate prices per park             (cached 6 h)
//   GET /v1/parky/best-times?parkId=&date=  predicted wait by hour, every ride     (cached 1 h)
// Every response carries Parky's credit (`attribution`) — the app shows it with the data.

import { PARKY_ATTRIBUTION, parkyParkKey, rideNameKey } from "./fastlive.ts";
import type { LiveEntry } from "./logic.ts";

// deno-lint-ignore no-explicit-any -- third-party JSON, read field by field
type Json = any;

export interface ParkyDataDeps {
  /** Parky GET (path incl. query) → parsed JSON, or undefined on failure */
  get: (path: string) => Promise<Json | undefined>;
  /** themeparks.wiki park name + live entries (for ride ids) */
  themeParks: (parkId: string) => Promise<{ name?: string; liveData?: LiveEntry[] } | undefined>;
  now?: () => number;
}

/** themeparks.wiki ride id for each Parky ride name in a park */
export function rideIdsByName(entries: LiveEntry[]): Map<string, string> {
  const out = new Map<string, string>();
  for (const e of entries) {
    if (e.entityType === "ATTRACTION" && typeof e.name === "string") out.set(rideNameKey(e.name), e.id);
  }
  return out;
}

export function shapeReliability(body: Json, ids: Map<string, string>) {
  const rides = (Array.isArray(body?.rides) ? body.rides : []).flatMap((r: Json) => {
    const rideId = typeof r?.name === "string" ? ids.get(rideNameKey(r.name)) : undefined;
    if (!rideId || typeof r.uptime_pct !== "number") return [];
    return [{
      rideId,
      name: r.name,
      uptimePct: r.uptime_pct,
      outagesPerDay: r.outages_per_day ?? 0,
      averageOutageMinutes: r.average_outage_minutes ?? null,
      longestOutageMinutes: r.longest_outage_minutes ?? null,
      daysObserved: r.days_observed ?? 0,
    }];
  });
  return { rides };
}

export function shapeConditions(body: Json) {
  const w = body?.weather;
  if (!w) return { weather: null };
  return {
    weather: {
      summary: typeof w.summary === "string" ? w.summary : null,
      temperatureF: w.temperature_f ?? null,
      feelsLikeF: w.feels_like_f ?? null,
      precipitationChance: w.precipitation_chance_percent ?? null,
      lightningRisk: ["none", "low", "moderate", "high"].includes(w.lightning_risk) ? w.lightning_risk : "none",
      thunderstormAlert: w.thunderstorm_alert === true,
      severeAlert: w.severe_alert === true,
      alerts: (Array.isArray(w.alerts) ? w.alerts : [])
        .map((a: Json) => (typeof a === "string" ? a : a?.event ?? a?.headline))
        .filter((a: unknown) => typeof a === "string"),
    },
  };
}

/** One-day adult gate price per Parky park key (Universal's 1-park ticket covers USF or IOA). */
export function shapeTickets(body: Json) {
  const prices: Record<string, number> = {};
  let parkToPark: number | null = null;
  const wdw: Record<string, string> = {
    mk: "magic-kingdom",
    ep: "epcot",
    hs: "hollywood-studios",
    ak: "animal-kingdom",
  };
  for (const t of Array.isArray(body?.tickets) ? body.tickets : []) {
    if (
      t?.days !== 1 || t.age_group !== "adult" || t.eligibility !== "general" || t.event || typeof t.price !== "number"
    ) {
      continue;
    }
    if (t.family === "base") {
      if (t.parks === "EPIC") prices["epic-universe"] = t.price;
      else if (t.parks === "USF+IOA") {
        prices["universal-studios-florida"] = t.price;
        prices["islands-of-adventure"] = t.price;
      } else if (wdw[t.parks]) prices[wdw[t.parks]] = t.price;
    } else if (t.family === "park_to_park" || t.family === "park_hopper") {
      parkToPark = parkToPark === null ? t.price : Math.min(parkToPark, t.price);
    }
  }
  return { date: body?.date ?? null, prices, parkToPark };
}

/** Parky best-times → hour → expected wait (predictions, else that weekday's typical waits). */
export function shapeBestTimes(
  body: Json,
): { hours: Record<string, number>; bestStart: number | null; bestEnd: number | null } {
  const hours: Record<string, number> = {};
  const predicted = body?.summary?.basis === "predicted";
  if (predicted) {
    for (const h of Array.isArray(body?.predicted_hours) ? body.predicted_hours : []) {
      if (typeof h?.hour === "number" && typeof h.predicted_wait_minutes === "number" && !h.park_closed) {
        hours[String(h.hour)] = Math.round(h.predicted_wait_minutes);
      }
    }
  }
  if (Object.keys(hours).length === 0) {
    for (const h of Array.isArray(body?.typical_hours) ? body.typical_hours : []) {
      if (typeof h?.hour === "number" && typeof h.typical_wait_minutes === "number") {
        hours[String(h.hour)] = Math.round(h.typical_wait_minutes);
      }
    }
  }
  const best = Array.isArray(body?.summary?.best_windows) ? body.summary.best_windows[0] : undefined;
  return { hours, bestStart: best?.start_hour ?? null, bestEnd: best?.end_hour ?? null };
}

/** Run `fn` over items, at most `limit` at a time */
async function mapLimited<T, R>(items: T[], limit: number, fn: (t: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) {
      const i = next++;
      out[i] = await fn(items[i]);
    }
  }));
  return out;
}

/** The app's resort slug → Parky park keys with crowd forecasts */
export const CROWD_PARKS: Record<string, string[]> = {
  waltdisneyworldresort: ["magic-kingdom", "epcot", "hollywood-studios", "animal-kingdom"],
  universalorlando: ["universal-studios-florida", "islands-of-adventure", "epic-universe"],
};

/**
 * Parky's per-park crowd forecasts (levels 1–10) → one resort-wide forecast per date: the
 * parks' average level, the widest low–high range, each park's level and the notes.
 */
export function shapeCrowdForecast(parks: { name: string; body: Json }[]) {
  const byDate = new Map<string, { levels: number[]; lows: number[]; highs: number[]; parks: { name: string; level: number }[]; notes: Set<string> }>();
  for (const { name, body } of parks) {
    for (const d of Array.isArray(body?.days) ? body.days : []) {
      if (typeof d?.date !== "string" || typeof d.crowd_level !== "number") continue;
      const e = byDate.get(d.date) ?? { levels: [], lows: [], highs: [], parks: [], notes: new Set<string>() };
      e.levels.push(d.crowd_level);
      if (typeof d.level_low === "number") e.lows.push(d.level_low);
      if (typeof d.level_high === "number") e.highs.push(d.level_high);
      e.parks.push({ name, level: d.crowd_level });
      for (const n of Array.isArray(d.notes) ? d.notes : []) if (typeof n === "string") e.notes.add(n);
      byDate.set(d.date, e);
    }
  }
  const days: Record<string, unknown> = {};
  for (const [date, e] of byDate) {
    days[date] = {
      level: Math.round((e.levels.reduce((a, b) => a + b, 0) / e.levels.length) * 10) / 10,
      low: e.lows.length ? Math.min(...e.lows) : null,
      high: e.highs.length ? Math.max(...e.highs) : null,
      parks: e.parks,
      notes: [...e.notes].slice(0, 4),
    };
  }
  return Object.keys(days).length ? { days } : undefined;
}

/** Parky event nights → the app's shape (park key, on-sale flag, lowest adult price seen) */
export function shapeEvents(body: Json) {
  const nights = (Array.isArray(body?.nights) ? body.nights : []).flatMap((n: Json) =>
    typeof n?.event === "string" && typeof n.date === "string"
      ? [{
        event: n.event,
        name: String(n.name ?? n.event),
        date: n.date,
        park: typeof n.park_key === "string" ? n.park_key : null,
        status: String(n.status ?? "unknown"),
        available: n.available === true,
        price: typeof n.price === "number" ? n.price : null,
      }]
      : []
  );
  return { nights, dataStatus: String(body?.data_status ?? "unknown") };
}

/** Parky park keys whose return-pass prices the app can ask for */
export const PASS_PRICE_PARKS = new Set([...CROWD_PARKS.waltdisneyworldresort, ...CROWD_PARKS.universalorlando]);

/** Parky /lightning-lane → that day's return-pass products (Multi/Premier Pass, Express) */
export function shapePassPrices(body: Json) {
  const prices = (Array.isArray(body?.prices) ? body.prices : []).flatMap((p: Json) =>
    typeof p?.product === "string" && typeof p.price === "number"
      ? [{ product: p.product, name: String(p.product_name ?? p.product), price: p.price, available: p.available !== false }]
      : []
  );
  return prices.length ? { date: typeof body?.date === "string" ? body.date : null, prices } : undefined;
}

/** Parky bus stops → the Disney resort hotels that have buses (one entry per hotel) */
export function shapeBusHotels(body: Json) {
  const hotels = new Set<string>();
  for (const s of Array.isArray(body?.stops) ? body.stops : []) if (typeof s?.resort === "string") hotels.add(s.resort);
  return hotels.size ? { hotels: [...hotels].sort() } : undefined;
}

/** Parky next buses for a hotel → each stop's routes (departure/arrival as ISO strings) */
export function shapeBuses(body: Json) {
  const stops = (Array.isArray(body?.stops) ? body.stops : []).map((s: Json) => ({
    name: String(s?.name ?? ""),
    routes: (Array.isArray(s?.routes) ? s.routes : []).flatMap((r: Json) =>
      typeof r?.to === "string"
        ? [{
          to: r.to,
          departsAt: typeof r.next_departure_at === "string" ? r.next_departure_at : null,
          arrivesAt: typeof r.arrives_at === "string" ? r.arrives_at : null,
          frequencyMinutes: typeof r.frequency_minutes === "number" ? r.frequency_minutes : null,
        }]
        : []
    ),
  }));
  return { stops };
}

/** Parky hotel availability → per hotel and night: on sale?, lowest rate for two adults */
export function shapeHotels(body: Json) {
  const hotels = (Array.isArray(body?.hotels) ? body.hotels : []).flatMap((h: Json) =>
    typeof h?.name === "string" && typeof h.night === "string"
      ? [{
        name: h.name,
        night: h.night,
        available: h.available === true,
        rate: typeof h.rate === "number" ? h.rate : null,
        roomType: typeof h.room_type === "string" ? h.room_type : null,
        roomsLeft: typeof h.rooms_left === "number" ? h.rooms_left : null,
      }]
      : []
  );
  return hotels.length ? { hotels } : undefined;
}

export function createParkyData(deps: ParkyDataDeps) {
  const now = deps.now ?? (() => Date.now() / 1000);
  const cache = new Map<string, { at: number; value: unknown }>();

  async function cached<T>(key: string, ttl: number, load: () => Promise<T | undefined>): Promise<T | undefined> {
    const hit = cache.get(key);
    if (hit && now() - hit.at < ttl) return hit.value as T;
    const value = await load();
    if (value !== undefined) cache.set(key, { at: now(), value });
    return value ?? (hit?.value as T | undefined);
  }

  /** Parky park key + themeparks.wiki ride ids for a themeparks.wiki park id */
  async function park(parkId: string) {
    const tp = await deps.themeParks(parkId);
    const key = parkyParkKey(tp?.name);
    return key ? { key, ids: rideIdsByName(tp?.liveData ?? []) } : undefined;
  }

  async function reliability(parkId: string) {
    return await cached(`rel:${parkId}`, 3600, async () => {
      const p = await park(parkId);
      const body = p && await deps.get(`/v1/parks/${p.key}/reliability`);
      return body ? shapeReliability(body, p!.ids) : undefined;
    });
  }

  async function conditions(parkId: string) {
    return await cached(`cond:${parkId}`, 120, async () => {
      const p = await park(parkId);
      const body = p && await deps.get(`/v1/parks/${p.key}/conditions`);
      return body ? shapeConditions(body) : undefined;
    });
  }

  async function tickets(resort: string, date: string) {
    return await cached(`tix:${resort}:${date}`, 6 * 3600, async () => {
      const body = await deps.get(`/v1/resorts/${resort}/tickets?date=${date}`);
      return body ? shapeTickets(body) : undefined;
    });
  }

  /** Every ride in a park that Parky reports a wait for, with predicted waits by hour for a date. */
  async function bestTimes(parkId: string, date: string) {
    return await cached(`best:${parkId}:${date}`, 3600, async () => {
      const p = await park(parkId);
      const board = p && await deps.get(`/v1/parks/${p.key}/waits`);
      if (!board) return undefined;
      const rides = (Array.isArray(board.rides) ? board.rides : []).filter((r: Json) =>
        typeof r?.ride_id === "string" && r.type === "ride" && p!.ids.has(rideNameKey(r.name ?? ""))
      );
      const shaped = await mapLimited(rides, 4, async (r: Json) => {
        const body = await deps.get(`/v1/rides/${encodeURIComponent(r.ride_id)}/best-times?date=${date}`);
        return body ? { rideId: p!.ids.get(rideNameKey(r.name))!, ...shapeBestTimes(body) } : undefined;
      });
      const out = shaped.filter((x) => x && Object.keys(x.hours).length > 0);
      return out.length ? { date, rides: out } : undefined;
    });
  }

  /** 30-day crowd forecast for a resort (app slug), cached 3 h */
  async function crowds(slug: string) {
    const keys = CROWD_PARKS[slug];
    if (!keys) return undefined;
    return await cached(`crowds:${slug}`, 3 * 3600, async () => {
      const bodies = await mapLimited(keys, 4, async (k) => {
        const body = await deps.get(`/v1/parks/${k}/crowds?days=30`);
        return body?.data_status === "available" ? { name: String(body.park_name ?? k), body } : undefined;
      });
      return shapeCrowdForecast(bodies.filter((b): b is { name: string; body: Json } => !!b));
    });
  }

  /** Event nights for a Parky resort key, cached 5 min (the alert poll asks every minute) */
  async function events(resortKey: string) {
    return await cached(`events:${resortKey}`, 300, async () => {
      const body = await deps.get(`/v1/resorts/${resortKey}/events`);
      return body ? shapeEvents(body) : undefined;
    });
  }

  /** Return-pass prices for a Parky park key on a date, cached 6 h */
  async function passPrices(park: string, date: string) {
    return await cached(`ll:${park}:${date}`, 6 * 3600, async () => {
      const body = await deps.get(`/v1/parks/${park}/lightning-lane?date=${date}`);
      return body ? shapePassPrices(body) : undefined;
    });
  }

  async function busHotels() {
    return await cached("bus-hotels", 24 * 3600, async () => {
      const body = await deps.get(`/v1/resorts/walt-disney-world/buses/stops`);
      return body ? shapeBusHotels(body) : undefined;
    });
  }

  /** Next buses from a Disney resort hotel (Parky accepts the hotel's name), cached 45 s */
  async function buses(hotel: string) {
    return await cached(`buses:${hotel}`, 45, async () => {
      const body = await deps.get(`/v1/resorts/walt-disney-world/buses?stop=${encodeURIComponent(hotel)}`);
      return body && Array.isArray(body.stops) ? shapeBuses(body) : undefined;
    });
  }

  /** 7 nights of hotel availability from a date, cached 6 h (Parky checks daily) */
  async function hotels(resortKey: string, date: string) {
    return await cached(`hotels:${resortKey}:${date}`, 6 * 3600, async () => {
      const body = await deps.get(`/v1/resorts/${resortKey}/hotel-availability?date=${date}&days=7`);
      return body ? shapeHotels(body) : undefined;
    });
  }

  async function handle(url: URL): Promise<Response> {
    const parkId = url.searchParams.get("parkId") ?? "";
    const validPark = /^[A-Za-z0-9-]{8,80}$/.test(parkId);
    let body: unknown;
    switch (url.pathname) {
      case "/v1/parky/reliability":
        if (!validPark) return json({ error: "bad parkId" }, 400);
        body = await reliability(parkId);
        break;
      case "/v1/parky/conditions":
        if (!validPark) return json({ error: "bad parkId" }, 400);
        body = await conditions(parkId);
        break;
      case "/v1/parky/best-times": {
        const date = url.searchParams.get("date") ?? "";
        if (!validPark || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return json({ error: "bad query" }, 400);
        body = await bestTimes(parkId, date);
        break;
      }
      case "/v1/parky/pass-prices": {
        const park = url.searchParams.get("park") ?? "";
        const date = url.searchParams.get("date") ?? "";
        if (!PASS_PRICE_PARKS.has(park) || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return json({ error: "bad query" }, 400);
        body = await passPrices(park, date);
        break;
      }
      case "/v1/parky/hotels": {
        const resort = url.searchParams.get("resort") ?? "";
        const date = url.searchParams.get("date") ?? "";
        const key = resort === "wdw" ? "walt-disney-world" : resort === "uor" ? "universal-orlando" : undefined;
        if (!key || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return json({ error: "bad query" }, 400);
        body = await hotels(key, date);
        break;
      }
      case "/v1/parky/bus-hotels":
        body = await busHotels();
        break;
      case "/v1/parky/buses": {
        const hotel = url.searchParams.get("hotel") ?? "";
        if (hotel.length < 3 || hotel.length > 120) return json({ error: "bad hotel" }, 400);
        body = await buses(hotel);
        break;
      }
      case "/v1/parky/events": {
        const resort = url.searchParams.get("resort") ?? "";
        const key = resort === "wdw" ? "walt-disney-world" : resort === "uor" ? "universal-orlando" : undefined;
        if (!key) return json({ error: "bad query" }, 400);
        body = await events(key);
        break;
      }
      case "/v1/parky/tickets": {
        const resort = url.searchParams.get("resort") ?? "";
        const date = url.searchParams.get("date") ?? "";
        if (!["wdw", "uor"].includes(resort) || !/^\d{4}-\d{2}-\d{2}$/.test(date)) {
          return json({ error: "bad query" }, 400);
        }
        body = await tickets(resort, date);
        break;
      }
      default:
        return json({ error: "not found" }, 404);
    }
    if (!body) return json({ error: "unavailable" }, 502);
    return json({ ...(body as object), attribution: PARKY_ATTRIBUTION });
  }

  return { handle, reliability, conditions, tickets, bestTimes, crowds, events, passPrices };
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

export async function parkyGet(path: string): Promise<Json | undefined> {
  try {
    const key = Deno.env.get("PARKY_KEY");
    const res = await fetch(`https://api.parkypass.com${path}`, {
      headers: { "user-agent": "ThrillTrack-alerts/1.0", ...(key ? { "X-Parky-Key": key } : {}) },
      signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) {
      await res.body?.cancel();
      return undefined;
    }
    return await res.json();
  } catch {
    return undefined;
  }
}
