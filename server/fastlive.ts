// Faster live waits: themeparks.wiki's /live for a park (the app's ride IDs, names, shows),
// with each ride's status, standby wait and Lightning Lane return swapped for Parky's
// (api.parkypass.com — Disney's and Universal's own feeds, typically ~1 minute ahead) when the
// park is one of Parky's 10 US parks and the ride matches by name. Anything Parky doesn't have
// (SeaWorld, water parks, unmatched rides, Parky down) passes through unchanged.
//
// Parky's terms: free with a visible "Live data from parkypass.com" link wherever the data shows
// (the app adds it when `parky` is in the response), cache ≥ Cache-Control (5 s), no reselling.
// PARKY_KEY (env) raises the limits.

import type { LiveEntry } from "./logic.ts";

/** themeparks.wiki park name → Parky park key */
export function parkyParkKey(themeparksName: string | undefined): string | undefined {
  const n = (themeparksName ?? "").toLowerCase();
  if (n.includes("magic kingdom")) return "magic-kingdom";
  if (n.includes("epcot")) return "epcot";
  if (n.includes("hollywood studios")) return "hollywood-studios";
  if (n.includes("animal kingdom")) return "animal-kingdom";
  if (n.includes("california adventure")) return "disney-california-adventure";
  if (n.startsWith("disneyland park")) return "disneyland-park";
  if (n.includes("islands of adventure")) return "islands-of-adventure";
  if (n.includes("epic universe")) return "epic-universe";
  if (n.includes("universal studios florida")) return "universal-studios-florida";
  if (n.includes("universal studios hollywood")) return "universal-studios-hollywood";
  return undefined;
}

/** "Harry Potter and the Forbidden Journey™" and "Harry Potter and the Forbidden Journey" match. */
export function rideNameKey(name: string): string {
  return name
    .replace(/[™®©]/g, "")
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9 ]/g, "")
    .trim()
    .replace(/^the /, "")
    .replace(/ /g, "");
}

export interface ParkyRide {
  name: string;
  status?: string;
  wait_minutes?: number | null;
  single_rider_available?: boolean | null;
  single_rider_wait_minutes?: number | null;
  lightning_lane?: {
    type?: string;
    state?: string | null;
    return_start?: string | null;
    return_end?: string | null;
  } | null;
}

const PARK_STATUSES = new Set(["OPERATING", "DOWN", "CLOSED", "REFURBISHMENT"]);

/**
 * Overlay Parky onto themeparks.wiki entries. Returns the merged entries and how many rides
 * Parky supplied. Parky's "UNKNOWN"/"unavailable" never overrides themeparks.wiki.
 */
export function mergeLive(entries: LiveEntry[], parky: ParkyRide[]): { entries: LiveEntry[]; matched: number } {
  const byName = new Map<string, ParkyRide>();
  for (const r of parky) if (typeof r?.name === "string") byName.set(rideNameKey(r.name), r);
  let matched = 0;
  const merged = entries.map((e) => {
    if (e.entityType !== "ATTRACTION" || typeof e.name !== "string") return e;
    const p = byName.get(rideNameKey(e.name));
    if (!p || !p.status || !PARK_STATUSES.has(p.status)) return e;
    matched++;
    // deno-lint-ignore no-explicit-any -- themeparks.wiki queue keys pass through untouched
    const queue: any = { ...(e.queue ?? {}) };
    queue.STANDBY = { ...(queue.STANDBY ?? {}), waitTime: p.status === "OPERATING" ? (p.wait_minutes ?? null) : null };
    // Single rider line (Universal): its own wait, when the park is running it
    if (p.status === "OPERATING" && p.single_rider_available === true) {
      queue.SINGLE_RIDER = { waitTime: p.single_rider_wait_minutes ?? null };
    }
    const ll = p.lightning_lane;
    if (ll) {
      const key = ll.type === "single_pass" ? "PAID_RETURN_TIME" : "RETURN_TIME";
      queue[key] = {
        ...(queue[key] ?? {}),
        state: ll.state ?? null,
        returnStart: ll.return_start ?? null,
        returnEnd: ll.return_end ?? null,
      };
    }
    return { ...e, status: p.status, queue };
  });
  return { entries: merged, matched };
}

export const PARKY_ATTRIBUTION = { text: "Live data from parkypass.com", url: "https://parkypass.com/" };

export interface FastLiveDeps {
  /** themeparks.wiki GET /entity/{parkId}/live body ({ name, liveData }) */
  fetchThemeParks: (parkId: string) => Promise<{ name?: string; liveData?: LiveEntry[] } | undefined>;
  /** Parky GET /v1/parks/{key}/waits → rides */
  fetchParkyWaits: (parkKey: string) => Promise<ParkyRide[] | undefined>;
  now?: () => number;
}

/** Per-isolate caches: Parky every 10 s, themeparks.wiki every 30 s (both phones share them). */
export function createFastLive(deps: FastLiveDeps) {
  const now = deps.now ?? (() => Date.now() / 1000);
  const tpCache = new Map<string, { at: number; body: { name?: string; liveData?: LiveEntry[] } }>();
  const parkyCache = new Map<string, { at: number; rides: ParkyRide[] }>();

  async function themeParks(parkId: string) {
    const hit = tpCache.get(parkId);
    if (hit && now() - hit.at < 30) return hit.body;
    const body = await deps.fetchThemeParks(parkId);
    if (body) tpCache.set(parkId, { at: now(), body });
    return body ?? hit?.body;
  }

  async function parkyWaits(key: string) {
    const hit = parkyCache.get(key);
    if (hit && now() - hit.at < 10) return hit.rides;
    const rides = await deps.fetchParkyWaits(key);
    if (rides) parkyCache.set(key, { at: now(), rides });
    return rides;
  }

  /** Merged live entries for a themeparks.wiki park id, or undefined when themeparks.wiki fails. */
  async function live(parkId: string): Promise<{ name?: string; liveData: LiveEntry[]; parky: number } | undefined> {
    const tp = await themeParks(parkId);
    if (!tp?.liveData) return undefined;
    const key = parkyParkKey(tp.name);
    const rides = key ? await parkyWaits(key) : undefined;
    if (!rides) return { name: tp.name, liveData: tp.liveData, parky: 0 };
    const { entries, matched } = mergeLive(tp.liveData, rides);
    return { name: tp.name, liveData: entries, parky: matched };
  }

  /** GET /v1/live?parkId= — same shape as themeparks.wiki's /live, plus Parky's credit when used. */
  async function handle(url: URL): Promise<Response> {
    const parkId = url.searchParams.get("parkId") ?? "";
    if (!/^[A-Za-z0-9-]{8,80}$/.test(parkId)) return json({ error: "bad parkId" }, 400);
    const result = await live(parkId);
    if (!result) return json({ error: "live data unavailable" }, 502);
    return json({
      id: parkId,
      name: result.name,
      liveData: result.liveData,
      parkyRides: result.parky,
      ...(result.parky > 0 ? { attribution: PARKY_ATTRIBUTION } : {}),
    });
  }

  return { live, handle };
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "public, max-age=5" },
  });

export async function fetchThemeParksBody(parkId: string) {
  try {
    const res = await fetch(`https://api.themeparks.wiki/v1/entity/${encodeURIComponent(parkId)}/live`, {
      headers: { "user-agent": "ThrillTrack-alerts/1.0" },
      signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) {
      await res.body?.cancel();
      return undefined;
    }
    const body = await res.json();
    return Array.isArray(body?.liveData) ? { name: body.name, liveData: body.liveData as LiveEntry[] } : undefined;
  } catch {
    return undefined;
  }
}

/** Whether PARKY_KEY is set and whether Parky rejected it (GET /v1/parky/status). */
export const parkyKeyState = { rejected: false };

export function parkyKeyStatus() {
  return { keyConfigured: !!(Deno.env.get("PARKY_KEY") ?? "").trim(), keyRejected: parkyKeyState.rejected };
}

/**
 * Every Parky request goes through here. With PARKY_KEY set it sends the key; if Parky rejects
 * it (401/403 — revoked or mistyped key) it retries without one and stops sending the key for
 * the rest of this isolate, so a bad key falls back to Parky's keyless limits instead of
 * switching all Parky data off.
 */
export async function parkyFetch(url: string, timeoutMs = 15_000, fetcher: typeof fetch = fetch): Promise<Response> {
  const key = (Deno.env.get("PARKY_KEY") ?? "").trim();
  const base = { "user-agent": "ThrillTrack-alerts/1.0" };
  if (key && !parkyKeyState.rejected) {
    const res = await fetcher(url, { headers: { ...base, "X-Parky-Key": key }, signal: AbortSignal.timeout(timeoutMs) });
    if (res.status !== 401 && res.status !== 403) return res;
    await res.body?.cancel();
    parkyKeyState.rejected = true;
    console.warn("Parky rejected PARKY_KEY — using keyless requests. Update the key in Deno Deploy.");
  }
  return await fetcher(url, { headers: base, signal: AbortSignal.timeout(timeoutMs) });
}

export async function fetchParkyWaitsLive(parkKey: string): Promise<ParkyRide[] | undefined> {
  try {
    const res = await parkyFetch(`https://api.parkypass.com/v1/parks/${encodeURIComponent(parkKey)}/waits`, 10_000);
    if (!res.ok) {
      await res.body?.cancel();
      return undefined;
    }
    const body = await res.json();
    return body?.data_status === "live" && Array.isArray(body.rides) ? body.rides : undefined;
  } catch {
    return undefined;
  }
}
