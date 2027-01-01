import { assert, assertEquals } from "@std/assert";
import {
  accessReturnDelay,
  downTransition,
  type DownWatch,
  evaluate,
  type LiveEntry,
  LIMITS,
  limitsFromEnv,
  type LLWatch,
  MAX_WATCHES_PER_DEVICE,
  parseSync,
  registrationExpired,
  type ReopenWatch,
  type WaitWatch,
} from "./logic.ts";

const T = Date.parse("2026-11-10T10:00:00-05:00") / 1000; // 10:00 Orlando
const tz = "America/New_York";

const base = {
  rideId: "r1",
  rideName: "Slinky Dog Dash",
  parkId: "dhs",
  parkName: "Disney's Hollywood Studios",
  resort: "Walt Disney World",
  expiresAt: T + 86400,
};

const ll: LLWatch = {
  ...base,
  id: "w-ll",
  kind: "ll",
  passLabel: "Multi Pass",
  bookingAppName: "Disney App",
  windowStart: T + 3600,
  windowEnd: T + 4 * 3600,
};

const live = (queue: LiveEntry["queue"], status = "OPERATING"): LiveEntry => ({ id: "r1", status, queue });
const returnAt = (offset: number) => ({
  RETURN_TIME: {
    state: "AVAILABLE",
    returnStart: new Date((T + offset) * 1000).toISOString(),
    returnEnd: new Date((T + offset + 3600) * 1000).toISOString(),
  },
});

Deno.test("LL: alerts inside the window with the app's keys and category", () => {
  const r = evaluate(ll, live(returnAt(2 * 3600)), {}, T, tz);
  assert(r.push);
  assertEquals(r.push.title, "⚡ Multi Pass open: Slinky Dog Dash");
  assert(r.push.body.includes("Return at 12:00 PM"), r.push.body);
  assert(r.push.body.includes("11:00 AM–2:00 PM"), r.push.body);
  assertEquals(r.push.category, "LL_WATCH_OPENING");
  assertEquals(r.push.info.returnStart, T + 2 * 3600);
  assertEquals(r.push.info.returnEnd, T + 3 * 3600);
  assertEquals(r.push.info.deepLink, "thrilltrack://ride/r1");
  assertEquals(r.state.lastNotifiedStart, T + 2 * 3600);
});

Deno.test("LL: outside window, unavailable, or not earlier → no alert", () => {
  assertEquals(evaluate(ll, live(returnAt(30 * 60)), {}, T, tz).push, undefined);
  assertEquals(evaluate(ll, live({ RETURN_TIME: { state: "FINISHED" } }), {}, T, tz).push, undefined);
  assertEquals(evaluate(ll, live(returnAt(2 * 3600)), { lastNotifiedStart: T + 2 * 3600 }, T, tz).push, undefined);
  const earlier = evaluate(ll, live(returnAt(3600 + 60)), { lastNotifiedStart: T + 2 * 3600 }, T, tz);
  assert(earlier.push?.title.startsWith("⚡ Earlier"));
});

const wait: WaitWatch = { ...base, id: "w-wait", kind: "wait", threshold: 30 };

Deno.test("wait: fires once at or under threshold while operating", () => {
  assertEquals(evaluate(wait, live({ STANDBY: { waitTime: 35 } }), {}, T, tz).push, undefined);
  assertEquals(evaluate(wait, live({ STANDBY: { waitTime: 20 } }, "DOWN"), {}, T, tz).push, undefined);
  const r = evaluate(wait, live({ STANDBY: { waitTime: 30 } }), {}, T, tz);
  assertEquals(r.push?.body, "Slinky Dog Dash is now 30 min — under your 30 min alert.");
  assertEquals(r.push?.info.postedWait, 30);
  assertEquals(r.push?.category, undefined);
  assertEquals(r.state.fired, true);
  assertEquals(evaluate(wait, live({ STANDBY: { waitTime: 10 } }), r.state, T, tz).push, undefined);
});

Deno.test("wait: AAP / DAS get the booking category and return phrase", () => {
  const aap = evaluate({ ...wait, accessPass: "AAP", threshold: 60 }, live({ STANDBY: { waitTime: 20 } }), {}, T, tz);
  assertEquals(aap.push?.category, "WAIT_DROP_AAP");
  assert(aap.push?.body.endsWith("Book your AAP now to return right away."), aap.push?.body);
  const das = evaluate({ ...wait, accessPass: "DAS", threshold: 60 }, live({ STANDBY: { waitTime: 45 } }), {}, T, tz);
  assertEquals(das.push?.category, "WAIT_DROP_DAS");
  // SeaWorld's RAP isn't booked in an app: the sheet goes to the ride entrance
  const rap = evaluate({ ...wait, accessPass: "RAP", threshold: 60 }, live({ STANDBY: { waitTime: 45 } }), {}, T, tz);
  assertEquals(rap.push?.category, "WAIT_DROP_RAP");
  assert(rap.push?.body.endsWith("Take your RAP sheet to the ride entrance now to return around 10:45 AM."), rap.push?.body);
  assert(das.push?.body.endsWith("return around 10:45 AM."), das.push?.body);
});

Deno.test("access pass rules match the app", () => {
  assertEquals(accessReturnDelay("AAP", 29), 0);
  assertEquals(accessReturnDelay("AAP", 30), 15);
  assertEquals(accessReturnDelay("AAP", 60), 45);
  assertEquals(accessReturnDelay("DAS", 45), 45);
  assertEquals(accessReturnDelay("RAP", 45), 45);
});

const reopen: ReopenWatch = { ...base, id: "w-re", kind: "reopen" };

Deno.test("reopen: fires when operating again", () => {
  assertEquals(evaluate(reopen, live(null, "DOWN"), {}, T, tz).push, undefined);
  const r = evaluate(reopen, live({ STANDBY: { waitTime: 15 } }), {}, T, tz);
  assertEquals(r.push?.title, "✅ Slinky Dog Dash is back up");
  assertEquals(r.push?.body, "It's operating again — posted wait 15 min.");
  assertEquals(evaluate(reopen, live({}), r.state, T, tz).push, undefined);
});

Deno.test("missing ride in live data → nothing", () => {
  assertEquals(evaluate(wait, undefined, {}, T, tz).push, undefined);
});

Deno.test("parseSync validates and drops bad or expired watches", () => {
  const token = "a".repeat(64);
  assertEquals(parseSync({ deviceId: "x", token: "nothex", environment: "production" }, T), "bad token");
  assertEquals(parseSync({ deviceId: "bad id!", token, environment: "production" }, T), "bad deviceId");
  const ok = parseSync({
    deviceId: "ABC-123",
    token: token.toUpperCase(),
    environment: "sandbox",
    timeZone: tz,
    watches: [wait, { ...wait, id: "old", expiresAt: T - 1 }, { kind: "nope" }, ll, reopen],
  }, T);
  assert(typeof ok !== "string");
  assertEquals(ok.token, token);
  assertEquals(ok.watches.map((w) => w.id), ["w-wait", "w-ll", "w-re"]);
});

const down: DownWatch = { ...base, id: "mustdo-r1", kind: "down" };

Deno.test("down: must-do goes down, then back up, then down again", () => {
  const d1 = evaluate(down, live(null, "DOWN"), {}, T, tz);
  assertEquals(d1.push?.title, "⚠️ Slinky Dog Dash is down");
  assertEquals(d1.state.isDown, true);
  // Still down → quiet
  assertEquals(evaluate(down, live(null, "DOWN"), d1.state, T, tz).push, undefined);
  const up = evaluate(down, live({ STANDBY: { waitTime: 40 } }), d1.state, T, tz);
  assertEquals(up.push?.title, "✅ Slinky Dog Dash is back up");
  assert(up.push?.body.includes("40 min"));
  assertEquals(up.state.isDown, false);
  assertEquals(evaluate(down, live(null, "DOWN"), up.state, T, tz).push?.collapseId, "mustdo-down-r1");
});

Deno.test("down: closing for the night resets quietly", () => {
  assertEquals(downTransition(true, "CLOSED"), { isDown: false });
  assertEquals(downTransition(false, "OPERATING"), { isDown: false });
  assertEquals(evaluate(down, live({ STANDBY: { waitTime: 5 } }), {}, T, tz).push, undefined);
});

// MARK: - Epic Universe (Parky)

import {
  epicAlertBody,
  epicCombined,
  type EpicWatch,
  evaluateEpic,
  parkyWindows,
  parseParkyAvailability,
} from "./logic.ts";

const epicWatch: EpicWatch = {
  id: "epic-1",
  kind: "epic",
  rideId: "epic-universe",
  rideName: "Epic Universe",
  parkId: "parky:universal-orlando",
  parkName: "Universal Epic Universe",
  resort: "Universal Orlando",
  expiresAt: 2_000_000_000,
  day: "2027-03-06",
  segments: ["ap_platinum_pass_usf_ioa_epic", "ap_silver_pass_usf_ioa_epic"],
  names: "Matt & Heather",
};

Deno.test("parky: parses Epic Universe segments only", () => {
  const table = parseParkyAvailability({
    days: [{
      date: "2027-01-16",
      parks: [
        {
          park_key: "epic-universe",
          segments: [
            { segment: "ap_silver_pass_usf_ioa_epic", available: true, fully_booked: null, blocked: false },
            { segment: "ap_bronze_pass_usf_ioa_epic", available: false, fully_booked: false, blocked: true },
            { segment: "ap_gold_pass_usf_ioa_epic", available: false, fully_booked: true, blocked: false },
          ],
        },
        { park_key: "islands-of-adventure", segments: [{ segment: "ap_silver_pass_usf_ioa", available: true }] },
      ],
    }],
  });
  assertEquals(table["2027-01-16"]["ap_silver_pass_usf_ioa_epic"], "open");
  assertEquals(table["2027-01-16"]["ap_bronze_pass_usf_ioa_epic"], "blocked");
  assertEquals(table["2027-01-16"]["ap_gold_pass_usf_ioa_epic"], "full");
  assertEquals(table["2027-01-16"]["ap_silver_pass_usf_ioa"], undefined);
  assertEquals(parseParkyAvailability(null), {});
});

Deno.test("parky: a group is open only when everyone's pass is", () => {
  const table = { "2027-03-06": { a: "open" as const, b: "full" as const, c: "open" as const } };
  assertEquals(epicCombined("2027-03-06", ["a", "c"], table), "open");
  assertEquals(epicCombined("2027-03-06", ["a", "b"], table), "full");
  assertEquals(epicCombined("2027-05-01", ["a"], table), "unknown");
});

Deno.test("parky: windows stay within 31 days", () => {
  const w = parkyWindows(["2027-01-10", "2027-01-05", "2027-02-04", "2027-02-06", "2027-01-05"]);
  assertEquals(w, [{ start: "2027-01-05", count: 31 }, { start: "2027-02-06", count: 1 }]);
});

Deno.test("epic: pushes once when the day opens, again only after it fills", () => {
  const first = evaluateEpic(epicWatch, "open", {});
  assertEquals(first.push?.title, "Epic Universe Is Open");
  assertEquals(first.push?.body, epicAlertBody("2027-03-06", "Matt & Heather"));
  assertEquals(
    first.push?.body.startsWith("Pass Member reservations are open on Saturday, March 6 for Matt & Heather."),
    true,
  );
  assertEquals(evaluateEpic(epicWatch, "open", first.state).push, undefined);
  const filled = evaluateEpic(epicWatch, "full", first.state);
  assertEquals(filled.state.epicOpen, false);
  assertEquals(evaluateEpic(epicWatch, "open", filled.state).push !== undefined, true);
  assertEquals(evaluateEpic(epicWatch, "unknown", first.state).state, first.state, "a failed check changes nothing");
});

Deno.test("limitsFromEnv: defaults unless the value is usable, and the KV-safe ceiling", () => {
  const from = (env: Record<string, string>) => limitsFromEnv((name) => env[name]);
  assertEquals(from({}), LIMITS);
  assertEquals(from({ ALERTS_MAX_DEVICES: "500", ALERTS_MAX_WATCHES: " 80 " }), { devices: 500, watchesPerDevice: 80 });
  for (const bad of ["", "0", "-5", "ten", "1.5"]) {
    assertEquals(from({ ALERTS_MAX_DEVICES: bad, ALERTS_MAX_WATCHES: bad }), LIMITS, bad);
  }
  assertEquals(from({ ALERTS_MAX_WATCHES: "5000" }).watchesPerDevice, MAX_WATCHES_PER_DEVICE);
});

Deno.test("registrationExpired: 30 quiet days and nothing left to watch", () => {
  const day = 86_400;
  const over = { expiresAt: T - 1 };
  const ahead = { expiresAt: T + 60 * day };
  assertEquals(registrationExpired({ updatedAt: T - 30 * day, watches: [] }, T), true);
  assertEquals(registrationExpired({ updatedAt: T - 30 * day, watches: [over] }, T), true);
  assertEquals(registrationExpired({ updatedAt: T - 29 * day, watches: [over] }, T), false, "synced recently");
  assertEquals(registrationExpired({ updatedAt: T - 300 * day, watches: [over, ahead] }, T), false, "a day still to come");
});

Deno.test("parseSync keeps the first of a repeated id and stops at the limit", () => {
  const request = (watches: unknown[]) => ({ deviceId: "x", token: "a".repeat(64), environment: "production", watches });
  const many = Array.from({ length: 61 }, (_, i) => ({ ...wait, id: `w${i}` }));
  const ok = parseSync(request([many[0], ...many]), T);
  assert(typeof ok !== "string");
  assertEquals(ok.watches.map((w) => w.id), many.slice(0, 60).map((w) => w.id));
  const small = parseSync(request(many), T, { devices: 1, watchesPerDevice: 5 });
  assert(typeof small !== "string");
  assertEquals(small.watches.length, 5);
});
