// Pure alert rules — mirror the app's Swift logic so a push says exactly what a local alert would.
// No I/O here; everything is unit tested in logic_test.ts.

export type Resort = "Walt Disney World" | "Universal Orlando" | "SeaWorld Orlando";

interface WatchBase {
  id: string;
  rideId: string;
  rideName: string;
  parkId: string;
  parkName: string;
  resort: string;
  /** Epoch seconds — the server drops the watch after this */
  expiresAt: number;
}

/** Lightning Lane Multi Pass / Priority Pass: a return opens inside the window. */
export interface LLWatch extends WatchBase {
  kind: "ll";
  passLabel: string;
  bookingAppName: string;
  windowStart: number;
  windowEnd: number;
}

/** Disney DAS, Universal AAP, SeaWorld RAP */
export type AccessPassKind = "DAS" | "AAP" | "RAP";

/** Posted standby wait drops to the threshold (one-shot). DAS/AAP holders get booking buttons. */
export interface WaitWatch extends WatchBase {
  kind: "wait";
  threshold: number;
  accessPass?: AccessPassKind | null;
}

/** A ride that's down / closed starts operating again (one-shot). */
export interface ReopenWatch extends WatchBase {
  kind: "reopen";
}

/** A Must-Do ride: alert when it goes down, and again when it's back up (repeats all day). */
export interface DownWatch extends WatchBase {
  kind: "down";
}

/**
 * Epic Universe Pass Member reservations open on a watched day for everyone going. Checked against
 * Parky's copy of Universal's calendar (api.parkypass.com), not themeparks.wiki — the poll handles
 * it separately. rideId/parkId are fixed placeholders so the shared fields still validate.
 */
export interface EpicWatch extends WatchBase {
  kind: "epic";
  /** "YYYY-MM-DD", Orlando */
  day: string;
  /** Parky segments ("ap_silver_pass_usf_ioa_epic"); the day counts as open only when all are */
  segments: string[];
  /** "Matt & Heather" */
  names: string;
}

/**
 * A sold-out separately ticketed event night (party, Halloween Horror Nights…): alert when Parky
 * sees tickets on sale again. rideName is the event's name; parkId is "parky:<resortKey>".
 */
export interface EventWatch extends WatchBase {
  kind: "event";
  /** Parky event key, "mickeys-very-merry-christmas-party" */
  event: string;
  /** "YYYY-MM-DD", park-local */
  day: string;
  resortKey: "walt-disney-world" | "universal-orlando";
}

export type Watch = LLWatch | WaitWatch | ReopenWatch | DownWatch | EpicWatch | EventWatch;

/** What the server remembers per watch between polls (returned to the app on sync). */
export interface WatchState {
  /** LL: earliest return already alerted about — only an earlier one alerts again */
  lastNotifiedStart?: number;
  /** wait / reopen: fired, the app should deactivate it */
  fired?: boolean;
  /** down: the ride is down and we've said so — the next "operating" sends "back up" */
  isDown?: boolean;
  /** epic: the day was open at the last check (alert again only after it fills and reopens) */
  epicOpen?: boolean;
  /** event: tickets were on sale at the last check */
  eventOpen?: boolean;
}

/** One ride from themeparks.wiki GET /entity/{parkId}/live */
export interface LiveEntry {
  id: string;
  name?: string;
  entityType?: string;
  status?: string | null;
  queue?: {
    STANDBY?: { waitTime?: number | null } | null;
    RETURN_TIME?: { state?: string | null; returnStart?: string | null; returnEnd?: string | null } | null;
  } | null;
}

export interface Push {
  title: string;
  body: string;
  category?: string;
  threadId: string;
  collapseId: string;
  /** Top-level custom keys — the app's NotificationDelegate reads these from userInfo */
  info: Record<string, string | number>;
}

export interface Evaluation {
  push?: Push;
  state: WatchState;
}

// Keys shared with NotificationKeys / DeepLink in the app — don't rename.
export const KEYS = {
  deepLink: "deepLink",
  rideId: "rideId",
  rideName: "rideName",
  parkName: "parkName",
  resort: "resort",
  postedWait: "postedWait",
  returnStart: "returnStart",
  returnEnd: "returnEnd",
  passLabel: "passLabel",
} as const;

export const CATEGORIES = {
  aapWait: "WAIT_DROP_AAP",
  dasWait: "WAIT_DROP_DAS",
  rapWait: "WAIT_DROP_RAP",
  llWatch: "LL_WATCH_OPENING",
} as const;

const rideLink = (rideId: string) => `thrilltrack://ride/${encodeURIComponent(rideId)}`;

export function parseDate(s: string | null | undefined): number | undefined {
  if (!s) return undefined;
  const ms = Date.parse(s);
  return Number.isNaN(ms) ? undefined : ms / 1000;
}

/** "2:35 PM" in the phone's time zone (what the app's .formatted(time: .shortened) shows). */
export function formatTime(epochSeconds: number, timeZone: string): string {
  try {
    return new Intl.DateTimeFormat("en-US", { hour: "numeric", minute: "2-digit", timeZone })
      .format(new Date(epochSeconds * 1000));
  } catch {
    return new Intl.DateTimeFormat("en-US", { hour: "numeric", minute: "2-digit", timeZone: "UTC" })
      .format(new Date(epochSeconds * 1000));
  }
}

/** Same as AccessPass.returnDelayMinutes: AAP < 30 → 0, else wait − 15; DAS and RAP = wait. */
export function accessReturnDelay(pass: AccessPassKind, postedWait: number): number {
  const wait = Math.max(0, postedWait);
  if (pass === "AAP") return wait < 30 ? 0 : wait - 15;
  return wait;
}

export function isOperating(entry: LiveEntry): boolean {
  return entry.status === "OPERATING";
}

/** Same rule as LightningLaneWatchService.alertStart. */
export function llAlertStart(watch: LLWatch, entry: LiveEntry, state: WatchState): number | undefined {
  const q = entry.queue?.RETURN_TIME;
  if (!q || q.state !== "AVAILABLE") return undefined;
  const start = parseDate(q.returnStart);
  if (start === undefined) return undefined;
  if (start < watch.windowStart || start > watch.windowEnd) return undefined;
  if (state.lastNotifiedStart !== undefined && start >= state.lastNotifiedStart) return undefined;
  return start;
}

export function evaluate(
  watch: Watch,
  entry: LiveEntry | undefined,
  state: WatchState,
  now: number,
  timeZone: string,
): Evaluation {
  if (!entry) return { state };

  switch (watch.kind) {
    case "epic":
    case "event":
      return { state }; // evaluated against Parky (evaluateEpic / evaluateEvent)
    case "ll": {
      const start = llAlertStart(watch, entry, state);
      if (start === undefined) return { state };
      const end = parseDate(entry.queue?.RETURN_TIME?.returnEnd);
      const time = formatTime(start, timeZone);
      const previous = state.lastNotifiedStart;
      const window = `${formatTime(watch.windowStart, timeZone)}–${formatTime(watch.windowEnd, timeZone)}`;
      const info: Record<string, string | number> = {
        [KEYS.deepLink]: rideLink(watch.rideId),
        [KEYS.rideId]: watch.rideId,
        [KEYS.rideName]: watch.rideName,
        [KEYS.parkName]: watch.parkName,
        [KEYS.resort]: watch.resort,
        [KEYS.passLabel]: watch.passLabel,
        [KEYS.returnStart]: start,
      };
      if (end !== undefined) info[KEYS.returnEnd] = end;
      return {
        state: { ...state, lastNotifiedStart: start },
        push: {
          title: previous !== undefined
            ? `⚡ Earlier ${watch.passLabel}: ${watch.rideName}`
            : `⚡ ${watch.passLabel} open: ${watch.rideName}`,
          body: previous !== undefined
            ? `Return at ${time} is open now (earlier than ${
              formatTime(previous, timeZone)
            }). Book it in the ${watch.bookingAppName}.`
            : `Return at ${time} is open now, inside your ${window} window. Book it in the ${watch.bookingAppName}.`,
          category: CATEGORIES.llWatch,
          threadId: `ll-watch-${watch.rideId}`,
          collapseId: `llwatch-${watch.rideId}-${start}`,
          info,
        },
      };
    }

    case "wait": {
      if (state.fired) return { state };
      const wait = entry.queue?.STANDBY?.waitTime;
      if (!isOperating(entry) || typeof wait !== "number" || wait > watch.threshold) return { state };
      let body = `${watch.rideName} is now ${wait} min — under your ${watch.threshold} min alert.`;
      let category: string | undefined;
      if (watch.accessPass) {
        const delay = accessReturnDelay(watch.accessPass, wait);
        const phrase = delay === 0 ? "right away" : `around ${formatTime(now + delay * 60, timeZone)}`;
        // Same as AccessPass.alertSentence: RAP times come from the ride entrance, not an app
        body += watch.accessPass === "RAP"
          ? ` Take your RAP sheet to the ride entrance now to return ${phrase}.`
          : ` Book your ${watch.accessPass} now to return ${phrase}.`;
        category = { AAP: CATEGORIES.aapWait, DAS: CATEGORIES.dasWait, RAP: CATEGORIES.rapWait }[watch.accessPass];
      }
      return {
        state: { ...state, fired: true },
        push: {
          title: "⏱ Wait time dropped!",
          body,
          category,
          threadId: `wait-${watch.rideId}`,
          collapseId: `alert-${watch.rideId}`,
          info: {
            [KEYS.deepLink]: rideLink(watch.rideId),
            [KEYS.rideId]: watch.rideId,
            [KEYS.rideName]: watch.rideName,
            [KEYS.parkName]: watch.parkName,
            [KEYS.resort]: watch.resort,
            [KEYS.postedWait]: wait,
          },
        },
      };
    }

    case "down":
      return evaluateDown(watch, entry, state);

    case "reopen": {
      if (state.fired || !isOperating(entry)) return { state };
      const wait = entry.queue?.STANDBY?.waitTime;
      return {
        state: { ...state, fired: true },
        push: {
          title: `✅ ${watch.rideName} is back up`,
          body: typeof wait === "number" ? `It's operating again — posted wait ${wait} min.` : "It's operating again.",
          threadId: `reopen-${watch.rideId}`,
          collapseId: `reopen-${watch.rideId}`,
          info: {
            [KEYS.deepLink]: rideLink(watch.rideId),
            [KEYS.rideId]: watch.rideId,
            [KEYS.rideName]: watch.rideName,
            [KEYS.parkName]: watch.parkName,
            [KEYS.resort]: watch.resort,
          },
        },
      };
    }
  }
}

/** Same rule as the app's MustDoDown.transition. CLOSED / refurbishment quietly resets. */
export function downTransition(isDown: boolean, status: string | null | undefined): {
  event?: "down" | "backUp";
  isDown: boolean;
} {
  if (status === "DOWN") return isDown ? { isDown: true } : { event: "down", isDown: true };
  if (status === "OPERATING") return isDown ? { event: "backUp", isDown: false } : { isDown: false };
  return { isDown: false };
}

export function evaluateDown(watch: DownWatch, entry: LiveEntry, state: WatchState): Evaluation {
  const t = downTransition(state.isDown ?? false, entry.status);
  const next: WatchState = { ...state, isDown: t.isDown };
  if (!t.event) return { state: next };
  const info = {
    [KEYS.deepLink]: rideLink(watch.rideId),
    [KEYS.rideId]: watch.rideId,
    [KEYS.rideName]: watch.rideName,
    [KEYS.parkName]: watch.parkName,
    [KEYS.resort]: watch.resort,
  };
  if (t.event === "down") {
    return {
      state: next,
      push: {
        title: `⚠️ ${watch.rideName} is down`,
        body: "One of your Must-Dos just stopped running. ThrillTrack will tell you when it's back up.",
        threadId: `mustdo-${watch.rideId}`,
        collapseId: `mustdo-down-${watch.rideId}`,
        info,
      },
    };
  }
  const wait = entry.queue?.STANDBY?.waitTime;
  return {
    state: next,
    push: {
      title: `✅ ${watch.rideName} is back up`,
      body: typeof wait === "number"
        ? `Your Must-Do is running again — posted wait ${wait} min.`
        : "Your Must-Do is running again.",
      threadId: `mustdo-${watch.rideId}`,
      collapseId: `mustdo-up-${watch.rideId}`,
      info,
    },
  };
}

// MARK: - Sync validation

export interface SyncRequest {
  deviceId: string;
  token: string;
  environment: "sandbox" | "production";
  timeZone: string;
  watches: Watch[];
}

export interface Limits {
  watchesPerDevice: number;
  devices: number;
}

export const LIMITS: Limits = { watchesPerDevice: 60, devices: 200 };

/** Highest per-phone limit: a phone's watches share one Deno KV value, which can't pass 64 KiB. */
export const MAX_WATCHES_PER_DEVICE = 120;

/** A phone that hasn't synced for this long, with nothing left to watch, gives up its place. */
export const INACTIVE_SECONDS = 30 * 86_400;

/** Capacity from ALERTS_MAX_DEVICES / ALERTS_MAX_WATCHES; anything unusable keeps the default. */
export function limitsFromEnv(get: (name: string) => string | undefined): Limits {
  const whole = (name: string, fallback: number, max: number) => {
    const raw = get(name)?.trim();
    if (!raw || !/^\d+$/.test(raw) || Number(raw) < 1) return fallback;
    return Math.min(Number(raw), max);
  };
  return {
    devices: whole("ALERTS_MAX_DEVICES", LIMITS.devices, 100_000),
    watchesPerDevice: whole("ALERTS_MAX_WATCHES", LIMITS.watchesPerDevice, MAX_WATCHES_PER_DEVICE),
  };
}

/**
 * True when a registration can be dropped: no sync for 30 days and every watch has expired.
 * A phone waiting on a future day (an Epic Universe reservation, an event night) keeps its place.
 */
export function registrationExpired(
  device: { updatedAt?: number; watches: { expiresAt: number }[] },
  now: number,
): boolean {
  return now - (device.updatedAt ?? 0) >= INACTIVE_SECONDS && device.watches.every((w) => w.expiresAt <= now);
}

const str = (v: unknown, max = 200): v is string => typeof v === "string" && v.length > 0 && v.length <= max;
const num = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);

// deno-lint-ignore no-explicit-any -- untrusted JSON, checked field by field
function validWatch(w: any): w is Watch {
  if (!w || typeof w !== "object") return false;
  if (!str(w.id, 80) || !str(w.rideId) || !str(w.rideName) || !str(w.parkId) || !num(w.expiresAt)) return false;
  if (typeof w.parkName !== "string" || typeof w.resort !== "string") return false;
  switch (w.kind) {
    case "ll":
      return str(w.passLabel, 60) && str(w.bookingAppName, 80) && num(w.windowStart) && num(w.windowEnd);
    case "wait":
      return num(w.threshold) && (w.accessPass == null || ["DAS", "AAP", "RAP"].includes(w.accessPass));
    case "reopen":
    case "down":
      return true;
    case "event":
      return typeof w.day === "string" && /^\d{4}-\d{2}-\d{2}$/.test(w.day) &&
        str(w.event, 120) && /^[a-z0-9-]+$/.test(w.event) &&
        (w.resortKey === "walt-disney-world" || w.resortKey === "universal-orlando");
    case "epic":
      return typeof w.day === "string" && /^\d{4}-\d{2}-\d{2}$/.test(w.day) && str(w.names) &&
        Array.isArray(w.segments) && w.segments.length > 0 && w.segments.length <= 10 &&
        w.segments.every((s: unknown) => str(s, 80) && /^ap_[a-z0-9_]+$/.test(s as string));
    default:
      return false;
  }
}

/**
 * Returns a clean request, or an error message. Unknown, invalid, repeated and over-the-limit
 * watches are dropped, not fatal: the sync response lists the ids that were kept (`acceptedIds`),
 * and the app checks the others itself.
 */
export function parseSync(body: unknown, now: number, limits: Limits = LIMITS): SyncRequest | string {
  // deno-lint-ignore no-explicit-any -- untrusted JSON, checked field by field
  const b = body as any;
  if (!b || typeof b !== "object") return "body must be an object";
  if (!str(b.deviceId, 80) || !/^[A-Za-z0-9-]+$/.test(b.deviceId)) return "bad deviceId";
  if (!str(b.token, 200) || !/^[0-9a-fA-F]{32,200}$/.test(b.token)) return "bad token";
  if (b.environment !== "sandbox" && b.environment !== "production") return "bad environment";
  const timeZone = str(b.timeZone, 64) ? b.timeZone : "UTC";
  const seen = new Set<string>();
  const watches = (Array.isArray(b.watches) ? b.watches : [])
    .filter(validWatch)
    .filter((w: Watch) => w.expiresAt > now && !seen.has(w.id) && seen.add(w.id))
    .slice(0, limits.watchesPerDevice);
  return { deviceId: b.deviceId, token: b.token.toLowerCase(), environment: b.environment, timeZone, watches };
}

// MARK: - Epic Universe availability (Parky API) — mirrors EpicAvailability in the app

export type EpicStatus = "open" | "full" | "blocked" | "unknown";
/** day → segment → status, Epic Universe only */
export type EpicTable = Record<string, Record<string, EpicStatus>>;

export const PARKY = {
  endpoint: "https://api.parkypass.com/v1/resorts/universal-orlando/park-availability",
  /** Parky's Cache-Control is 5 minutes; never ask more often */
  minIntervalSeconds: 300,
  attribution: "Live data from parkypass.com",
} as const;

/** Parse GET /v1/resorts/universal-orlando/park-availability. */
// deno-lint-ignore no-explicit-any -- third-party JSON, checked field by field
export function parseParkyAvailability(body: any): EpicTable {
  const out: EpicTable = {};
  for (const day of Array.isArray(body?.days) ? body.days : []) {
    if (typeof day?.date !== "string") continue;
    for (const park of Array.isArray(day.parks) ? day.parks : []) {
      if (park?.park_key !== "epic-universe") continue;
      for (const s of Array.isArray(park.segments) ? park.segments : []) {
        if (typeof s?.segment !== "string") continue;
        const status: EpicStatus = s.blocked === true
          ? "blocked"
          : s.available === true
          ? "open"
          : s.fully_booked === true || s.available === false
          ? "full"
          : "unknown";
        (out[day.date] ??= {})[s.segment] = status;
      }
    }
  }
  return out;
}

/** Open only when every member's pass is open that day. */
export function epicCombined(day: string, segments: string[], table: EpicTable): EpicStatus {
  if (segments.length === 0) return "unknown";
  const each = segments.map((s) => table[day]?.[s] ?? "unknown");
  if (each.includes("unknown")) return "unknown";
  if (each.includes("blocked")) return "blocked";
  if (each.every((s) => s === "open")) return "open";
  return "full";
}

const dayMs = 86_400_000;
const dayNumber = (d: string) => Date.parse(`${d}T12:00:00Z`) / dayMs;

/** Request windows (≤ 31 days each, Parky's limit) covering the watched days. */
export function parkyWindows(days: string[]): { start: string; count: number }[] {
  const sorted = [...new Set(days)].filter((d) => /^\d{4}-\d{2}-\d{2}$/.test(d)).sort();
  const out: { start: string; count: number }[] = [];
  let i = 0;
  while (i < sorted.length) {
    const start = dayNumber(sorted[i]);
    let last = start;
    let j = i;
    while (j < sorted.length && dayNumber(sorted[j]) - start <= 30) last = dayNumber(sorted[j++]);
    out.push({ start: sorted[i], count: Math.round(last - start) + 1 });
    i = j;
  }
  return out;
}

/** "Saturday, March 6" */
export function epicSpokenDay(day: string): string {
  const [y, m, d] = day.split("-").map(Number);
  return new Intl.DateTimeFormat("en-US", { weekday: "long", month: "long", day: "numeric", timeZone: "UTC" })
    .format(new Date(Date.UTC(y, m - 1, d, 12)));
}

/** Same text as the app's EpicAvailability.alertBody. */
export function epicAlertBody(day: string, names: string): string {
  return `Pass Member reservations are open on ${epicSpokenDay(day)} for ${names}. ` +
    `Book it in the Universal app, then tap I Booked It in ThrillTrack. ${PARKY.attribution}`;
}

/** Push once when the day turns open; an unknown check changes nothing. */
export function evaluateEpic(watch: EpicWatch, status: EpicStatus, state: WatchState): Evaluation {
  if (status === "unknown") return { state };
  if (status !== "open") return { state: { ...state, epicOpen: false } };
  if (state.epicOpen) return { state };
  return {
    state: { ...state, epicOpen: true },
    push: {
      title: "Epic Universe Is Open",
      body: epicAlertBody(watch.day, watch.names),
      threadId: "epic-universe",
      collapseId: watch.id,
      info: { [KEYS.deepLink]: "thrilltrack://settings" },
    },
  };
}

// MARK: - Event nights (Parky)

/** Push once when a watched night's tickets go on sale; undefined (no data) changes nothing. */
export function evaluateEvent(watch: EventWatch, available: boolean | undefined, state: WatchState): Evaluation {
  if (available === undefined) return { state };
  if (!available) return { state: { ...state, eventOpen: false } };
  if (state.eventOpen) return { state };
  return {
    state: { ...state, eventOpen: true },
    push: {
      title: "Tickets Back On Sale",
      body: `${watch.rideName} on ${epicSpokenDay(watch.day)} has tickets again — they tend to go fast. ` +
        `${PARKY.attribution}`,
      threadId: `event-${watch.event}`,
      collapseId: watch.id,
      info: { [KEYS.deepLink]: "thrilltrack://waittimes" },
    },
  };
}

// MARK: - Lightning heads-up (Parky conditions)

/** Once per park per day, to phones watching something there, when lightning risk turns high. */
export function lightningPush(parkName: string, parkId: string): Push {
  return {
    title: "Lightning Nearby",
    body: `Lightning risk is high at ${parkName || "the park"}. Outdoor coasters often pause until it passes — ` +
      `indoor rides and shows are a safer bet for now. ${PARKY.attribution}`,
    threadId: `lightning-${parkId}`,
    collapseId: `lightning-${parkId}`,
    info: { [KEYS.deepLink]: "thrilltrack://waittimes" },
  };
}

/** Park-local calendar day, for once-a-day keys */
export function localDay(epochSeconds: number, timeZone: string): string {
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" })
      .format(new Date(epochSeconds * 1000));
  } catch {
    return new Date(epochSeconds * 1000).toISOString().slice(0, 10);
  }
}
