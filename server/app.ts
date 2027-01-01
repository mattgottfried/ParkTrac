// HTTP API + the every-minute poll, with storage/network injected so tests can fake them.

import { parkyFetch } from "./fastlive.ts";
import {
  epicCombined,
  type EpicTable,
  evaluate,
  evaluateEpic,
  evaluateEvent,
  type Evaluation,
  lightningPush,
  type Limits,
  LIMITS,
  type LiveEntry,
  localDay,
  PARKY,
  parkyWindows,
  parseParkyAvailability,
  parseSync,
  type Push,
  registrationExpired,
  type Watch,
  type WatchState,
} from "./logic.ts";
import type { SendResult } from "./apns.ts";

export interface Device {
  token: string;
  environment: "sandbox" | "production";
  timeZone: string;
  watches: Watch[];
  updatedAt: number;
  /** Last delivery problem, shown in the app's Settings */
  lastError?: string;
  lastPushAt?: number;
}

export interface Deps {
  kv: Deno.Kv;
  send: (token: string, environment: "sandbox" | "production", push: Push) => Promise<SendResult>;
  fetchLive: (parkId: string) => Promise<LiveEntry[] | undefined>;
  /** Parky park-availability for Universal Orlando, Epic Universe only (optional — no Epic watches without it) */
  fetchEpic?: (start: string, days: number) => Promise<EpicTable | undefined>;
  /** Parky event nights for a resort key → "event|date" → tickets on sale (optional) */
  fetchEvents?: (resortKey: string) => Promise<Map<string, boolean> | undefined>;
  /** Parky lightning risk now for a themeparks.wiki park id ("none" | "low" | "moderate" | "high") */
  lightningRisk?: (parkId: string) => Promise<string | undefined>;
  /** Capacity (default LIMITS; main.ts reads it from the environment) */
  limits?: Limits;
  now?: () => number;
}

const deviceKey = (id: string) => ["device", id];
const stateKey = (id: string, watchId: string) => ["state", id, watchId];

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

export async function fetchLiveFromThemeParks(parkId: string): Promise<LiveEntry[] | undefined> {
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
    return Array.isArray(body?.liveData) ? body.liveData : undefined;
  } catch {
    return undefined;
  }
}

/** Parky's copy of Universal's Pass Member calendar. Free; PARKY_KEY (optional) raises the limits. */
export async function fetchParkyAvailability(start: string, days: number): Promise<EpicTable | undefined> {
  try {
    const url = `${PARKY.endpoint}?date=${encodeURIComponent(start)}&days=${days}`;
    const res = await parkyFetch(url);
    if (!res.ok) {
      await res.body?.cancel();
      return undefined;
    }
    return parseParkyAvailability(await res.json());
  } catch {
    return undefined;
  }
}

/** Tries for a read-check-write before giving up (each loss means something else just wrote) */
const WRITE_ATTEMPTS = 10;
const STATE_GRACE_MS = 30 * 86_400_000;

const sameState = (a: WatchState, b: WatchState) =>
  a.lastNotifiedStart === b.lastNotifiedStart && !a.fired === !b.fired && !a.isDown === !b.isDown &&
  !a.epicOpen === !b.epicOpen && !a.eventOpen === !b.eventOpen;

const epicCacheKey = ["parky", "universal-orlando"];

export function createApp(deps: Deps) {
  const now = deps.now ?? (() => Date.now() / 1000);
  const limits = deps.limits ?? LIMITS;
  const { kv } = deps;

  async function statesFor(deviceId: string, watches: Watch[]): Promise<Record<string, WatchState>> {
    const out: Record<string, WatchState> = {};
    for (const w of watches) {
      const entry = await kv.get<WatchState>(stateKey(deviceId, w.id));
      if (entry.value) out[w.id] = entry.value;
    }
    return out;
  }

  async function stateKeys(deviceId: string): Promise<Deno.KvKey[]> {
    const keys: Deno.KvKey[] = [];
    for await (const e of kv.list({ prefix: ["state", deviceId] })) keys.push(e.key);
    return keys;
  }

  /**
   * Reads the device, decides, writes — and starts over if anything else wrote it in between, so a
   * sync and the poll can't undo each other. `change` returns the new value, "delete" (the device
   * and its watch states), or undefined to leave it alone. True when something was written.
   */
  async function updateDevice(
    deviceId: string,
    change: (device: Device) => Device | "delete" | undefined,
  ): Promise<boolean> {
    for (let attempt = 0; attempt < WRITE_ATTEMPTS; attempt++) {
      const entry = await kv.get<Device>(deviceKey(deviceId));
      if (!entry.value) return false;
      const next = change(entry.value);
      if (next === undefined) return false;
      const op = kv.atomic().check(entry);
      if (next === "delete") {
        op.delete(deviceKey(deviceId));
        for (const key of await stateKeys(deviceId)) op.delete(key);
      } else {
        op.set(deviceKey(deviceId), next);
      }
      if ((await op.commit()).ok) return true;
    }
    return false;
  }

  /** Remembers what was alerted, unless the watch was removed while the poll was running. */
  async function saveState(deviceId: string, watch: Watch, state: WatchState, t: number): Promise<void> {
    for (let attempt = 0; attempt < WRITE_ATTEMPTS; attempt++) {
      const entry = await kv.get<Device>(deviceKey(deviceId));
      const current = entry.value?.watches.find((w) => w.id === watch.id);
      if (!current) return;
      // Normally deleted with its watch or device; the expiry only clears up what a crash left behind
      const expireIn = Math.max(0, current.expiresAt - t) * 1000 + STATE_GRACE_MS;
      const saved = await kv.atomic().check(entry).set(stateKey(deviceId, watch.id), state, { expireIn }).commit();
      if (saved.ok) return;
    }
  }

  async function deviceCount(): Promise<number> {
    let count = 0;
    for await (const _ of kv.list({ prefix: ["device"] })) count++;
    return count;
  }

  /** Drops phones that stopped syncing a month ago and have nothing left to watch. */
  async function dropExpiredDevices(t: number): Promise<number> {
    const expired: string[] = [];
    for await (const e of kv.list<Device>({ prefix: ["device"] })) {
      if (registrationExpired(e.value, t)) expired.push(e.key[1] as string);
    }
    let dropped = 0;
    for (const id of expired) {
      if (await updateDevice(id, (d) => registrationExpired(d, t) ? "delete" : undefined)) dropped++;
    }
    return dropped;
  }

  async function hasRoomForNewDevice(t: number): Promise<boolean> {
    if (await deviceCount() < limits.devices) return true;
    await dropExpiredDevices(t);
    return await deviceCount() < limits.devices;
  }

  async function handleSync(req: Request): Promise<Response> {
    let body: unknown;
    try {
      body = await req.json();
    } catch {
      return json({ error: "invalid JSON" }, 400);
    }
    const t = now();
    const parsed = parseSync(body, t, limits);
    if (typeof parsed === "string") return json({ error: parsed }, 400);
    const acceptedIds = parsed.watches.map((w) => w.id);
    const keep = new Set(acceptedIds);

    for (let attempt = 0; attempt < WRITE_ATTEMPTS; attempt++) {
      const existing = await kv.get<Device>(deviceKey(parsed.deviceId));
      if (!existing.value && !(await hasRoomForNewDevice(t))) return json({ error: "server full" }, 503);

      const device: Device = {
        token: parsed.token,
        environment: parsed.environment,
        timeZone: parsed.timeZone,
        watches: parsed.watches,
        updatedAt: t,
        // A new token clears an old delivery error
        lastError: existing.value?.token === parsed.token ? existing.value?.lastError : undefined,
        lastPushAt: existing.value?.lastPushAt,
      };
      const op = kv.atomic().check(existing).set(deviceKey(parsed.deviceId), device);
      // Forget state for watches the app no longer has
      for (const key of await stateKeys(parsed.deviceId)) {
        if (!keep.has(key[2] as string)) op.delete(key);
      }
      // Written since we read it (the poll, or another sync): read it again
      if (!(await op.commit()).ok) continue;

      return json({
        ok: true,
        watching: acceptedIds.length,
        // What the server will really check. The app keeps checking everything else itself.
        acceptedIds,
        maxWatches: limits.watchesPerDevice,
        states: await statesFor(parsed.deviceId, parsed.watches),
        lastError: device.lastError ?? null,
        lastPushAt: device.lastPushAt ?? null,
        serverTime: t,
      });
    }
    return json({ error: "busy, try again" }, 503);
  }

  async function handleUnregister(req: Request): Promise<Response> {
    const body = await req.json().catch(() => null) as { deviceId?: unknown } | null;
    if (typeof body?.deviceId !== "string" || !/^[A-Za-z0-9-]{1,80}$/.test(body.deviceId)) {
      return json({ error: "bad deviceId" }, 400);
    }
    const { deviceId } = body as { deviceId: string };
    await updateDevice(deviceId, () => "delete");
    if ((await kv.get(deviceKey(deviceId))).value) return json({ error: "busy, try again" }, 503);
    return json({ ok: true });
  }

  async function handler(req: Request): Promise<Response> {
    const url = new URL(req.url);
    if (req.method === "POST" && url.pathname === "/v1/sync") return handleSync(req);
    if (req.method === "POST" && url.pathname === "/v1/unregister") return handleUnregister(req);
    if (req.method === "GET" && (url.pathname === "/" || url.pathname === "/health")) {
      return json({
        ok: true,
        service: "ThrillTrack alerts",
        devices: await deviceCount(),
        maxDevices: limits.devices,
      });
    }
    return json({ error: "not found" }, 404);
  }

  /**
   * Parky's calendar for the watched days, fetched at most every 5 minutes (its Cache-Control) and
   * kept in KV so every device and every isolate shares one copy. A failed fetch keeps the old copy.
   */
  async function epicAvailability(days: string[], t: number): Promise<EpicTable | undefined> {
    if (!deps.fetchEpic) return undefined;
    const cached = (await kv.get<{ fetchedAt: number; days: string[]; table: EpicTable }>(epicCacheKey)).value;
    const wanted = [...new Set(days)].sort();
    const covers = cached && wanted.every((d) => cached.days.includes(d));
    if (cached && covers && t - cached.fetchedAt < PARKY.minIntervalSeconds) return cached.table;
    const table: EpicTable = {};
    let any = false;
    for (const w of parkyWindows(wanted)) {
      const part = await deps.fetchEpic(w.start, w.count);
      if (part) {
        any = true;
        Object.assign(table, part);
      }
    }
    if (!any) return cached?.table;
    await kv.set(epicCacheKey, { fetchedAt: t, days: wanted, table });
    return table;
  }

  /** One pass: fetch each watched park once, evaluate every watch, push, save state. */
  async function poll(): Promise<{ parks: number; pushes: number }> {
    const t = now();
    const devices: { id: string; device: Device }[] = [];
    for await (const e of kv.list<Device>({ prefix: ["device"] })) {
      devices.push({ id: e.key[1] as string, device: e.value });
    }

    const parkIds = new Set<string>();
    const epicDays: string[] = [];
    const eventResorts = new Set<string>();
    for (const { device } of devices) {
      for (const w of device.watches) {
        if (w.expiresAt <= t) continue;
        if (w.kind === "epic") epicDays.push(w.day);
        else if (w.kind === "event") eventResorts.add(w.resortKey);
        else parkIds.add(w.parkId);
      }
    }
    const epicTable = epicDays.length ? await epicAvailability(epicDays, t) : undefined;
    const events = new Map<string, Map<string, boolean>>();
    if (deps.fetchEvents) {
      for (const r of eventResorts) {
        const m = await deps.fetchEvents(r).catch(() => undefined);
        if (m) events.set(r, m);
      }
    }
    const live = new Map<string, Map<string, LiveEntry>>();
    await Promise.all([...parkIds].map(async (parkId) => {
      const entries = await deps.fetchLive(parkId).catch(() => undefined);
      if (entries) live.set(parkId, new Map(entries.map((e) => [e.id, e])));
    }));

    let pushes = 0;
    for (const { id, device } of devices) {
      // One phone's problem must not cost the phones after it their alerts
      try {
        pushes += await checkDevice(id, device, t, { epicTable, events, live });
      } catch (err) {
        console.error("poll: a device failed", err);
      }
    }
    return { parks: live.size, pushes };
  }

  /** What one poll fetched, shared by every device */
  interface Fetched {
    epicTable?: EpicTable;
    events: Map<string, Map<string, boolean>>;
    live: Map<string, Map<string, LiveEntry>>;
  }

  /** undefined = no data for this watch right now, so nothing changes */
  function evaluateWatch(
    watch: Watch,
    state: WatchState,
    t: number,
    timeZone: string,
    data: Fetched,
  ): Evaluation | undefined {
    if (watch.kind === "epic") {
      return data.epicTable && evaluateEpic(watch, epicCombined(watch.day, watch.segments, data.epicTable), state);
    }
    if (watch.kind === "event") {
      const table = data.events.get(watch.resortKey);
      return table && evaluateEvent(watch, table.get(`${watch.event}|${watch.day}`), state);
    }
    const entry = data.live.get(watch.parkId)?.get(watch.rideId);
    return entry && evaluate(watch, entry, state, t, timeZone);
  }

  /** Evaluates one phone's watches and pushes. Returns how many pushes went out. */
  async function checkDevice(id: string, device: Device, t: number, data: Fetched): Promise<number> {
    if (registrationExpired(device, t)) {
      await updateDevice(id, (d) => registrationExpired(d, t) ? "delete" : undefined);
      return 0;
    }
    const active = device.watches.filter((w) => w.expiresAt > t);
    let pushes = 0;
    let lastError = device.lastError;
    let lastPushAt = device.lastPushAt;
    let unregistered = false;

    for (const watch of active) {
      const state = (await kv.get<WatchState>(stateKey(id, watch.id))).value ?? {};
      const result = evaluateWatch(watch, state, t, device.timeZone, data);
      if (!result) continue;
      if (!result.push) {
        // Quiet changes count too: a day that filled again, a ride that closed for the night while down
        if (!sameState(state, result.state)) await saveState(id, watch, result.state, t);
        continue;
      }

      const sent = await deps.send(device.token, device.environment, result.push);
      if (sent === "sent") {
        await saveState(id, watch, result.state, t);
        pushes++;
        lastPushAt = t;
        lastError = undefined;
      } else if (sent === "unregistered") {
        unregistered = true;
        break;
      } else {
        // Leave state alone so the next poll retries
        lastError = sent === "badToken"
          ? "Apple rejected this phone's push token (build/environment mismatch). Reopen ThrillTrack to re-register."
          : "Couldn't reach Apple's push service — will retry.";
      }
    }

    // Lightning heads-up: once per park per day while this phone watches something there
    if (!unregistered && deps.lightningRisk) {
      const parks = new Map<string, string>();
      for (const w of active) if (w.kind !== "epic" && w.kind !== "event") parks.set(w.parkId, w.parkName);
      for (const [parkId, parkName] of parks) {
        if ((await deps.lightningRisk(parkId).catch(() => undefined)) !== "high") continue;
        const key = ["lightning", id, parkId, localDay(t, device.timeZone)];
        if ((await kv.get(key)).value) continue;
        const sent = await deps.send(device.token, device.environment, lightningPush(parkName, parkId));
        if (sent === "sent") {
          await kv.set(key, true, { expireIn: 36 * 3600 * 1000 });
          pushes++;
          lastPushAt = t;
        } else if (sent === "unregistered") {
          unregistered = true;
        }
      }
    }

    if (unregistered) {
      // Unless the phone registered again, with a new token, while this was running
      await updateDevice(id, (d) => d.token === device.token ? "delete" : undefined);
    } else if (
      active.length !== device.watches.length || lastError !== device.lastError || lastPushAt !== device.lastPushAt
    ) {
      // Onto whatever is stored now: a sync may have landed since the poll started
      await updateDevice(id, (d) => ({
        ...d,
        watches: d.watches.filter((w) => w.expiresAt > t),
        lastError: d.token === device.token ? lastError : d.lastError,
        lastPushAt,
      }));
    }
    return pushes;
  }

  return { handler, poll };
}
