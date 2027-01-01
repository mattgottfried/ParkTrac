// ThrillTrack alert server — Deno Deploy entry point.
//
// Every minute: fetch live data for parks that have active watches (themeparks.wiki),
// evaluate each phone's watches, and send Apple push notifications. Epic Universe watches are
// checked against Parky's copy of Universal's Pass Member calendar, at most every 5 minutes.
// Every 10 minutes: record every ride's wait for the community history (history.ts).
// See server/README.md for setup.

import { ApnsClient } from "./apns.ts";
import { createApp, fetchLiveFromThemeParks, fetchParkyAvailability } from "./app.ts";
import { createFastLive, fetchParkyWaitsLive, fetchThemeParksBody, PARKY_ATTRIBUTION, parkyKeyStatus } from "./fastlive.ts";
import { createParkyData, parkyGet } from "./parkydata.ts";
import { createHistory, fetchDestinationsFromThemeParks } from "./history.ts";
import { limitsFromEnv } from "./logic.ts";
import { createParking, PARKING_RETENTION_DAYS } from "./parking.ts";

const kv = await Deno.openKv();
const apns = ApnsClient.fromEnv();
if (!apns) console.warn("APNS_* env vars missing — polling runs but no pushes are sent");

// themeparks.wiki + Parky's faster waits for its 10 US parks (fastlive.ts) — used by the alert
// checks and served to the app as GET /v1/live
const fastLive = createFastLive({ fetchThemeParks: fetchThemeParksBody, fetchParkyWaits: fetchParkyWaitsLive });

// Reliability, conditions (lightning), ticket prices… translated to the app's ids (parkydata.ts)
const parkyData = createParkyData({ get: parkyGet, themeParks: (parkId) => fastLive.live(parkId) });

const app = createApp({
  kv,
  fetchLive: async (parkId) => (await fastLive.live(parkId))?.liveData,
  fetchEpic: fetchParkyAvailability,
  fetchEvents: async (resortKey) => {
    const e = await parkyData.events(resortKey);
    return e && new Map(e.nights.map((n: { event: string; date: string; available: boolean }) => [`${n.event}|${n.date}`, n.available] as [string, boolean]));
  },
  lightningRisk: async (parkId) => (await parkyData.conditions(parkId))?.weather?.lightningRisk,
  limits: limitsFromEnv((name) => Deno.env.get(name)),
  send: (token, environment, push) => apns ? apns.send(token, environment, push) : Promise.resolve("failed"),
});

Deno.cron("poll watched parks", "* * * * *", async () => {
  const { parks, pushes } = await app.poll();
  if (pushes > 0) console.log(`poll: ${parks} parks, ${pushes} pushes`);
});

// Community wait history: every ride at the five resorts, every 10 minutes
const history = createHistory({
  kv,
  fetchLive: fetchLiveFromThemeParks,
  fetchDestinations: fetchDestinationsFromThemeParks,
});
Deno.cron("record wait history", "*/10 * * * *", async () => {
  const { parks, rides } = await history.record();
  if (parks > 0) console.log(`history: ${parks} parks, ${rides} rides`);
});

// Shared parking lot layouts (anonymous row positions, kept 90 days)
const parking = createParking({ kv });
Deno.cron("expire parking samples", "23 9 * * *", async () => {
  const dropped = await parking.prune();
  if (dropped > 0) console.log(`parking: dropped ${dropped} samples past ${PARKING_RETENTION_DAYS} days`);
});

/** /v1/days (measured history) + Parky's 30-day crowd forecast for Orlando, when available */
async function daysWithForecast(url: URL): Promise<Response> {
  const res = await history.handleDays(url);
  if (!res.ok) return res;
  const body = await res.json();
  const forecast = await parkyData.crowds(url.searchParams.get("resort") ?? "").catch(() => undefined);
  return Response.json(forecast ? { ...body, forecast: forecast.days, attribution: PARKY_ATTRIBUTION } : body);
}

Deno.serve((req) => {
  const url = new URL(req.url);
  if (req.method === "GET" && url.pathname === "/v1/live") return fastLive.handle(url);
  if (req.method === "GET" && url.pathname === "/v1/parky/status") return Response.json(parkyKeyStatus());
  if (req.method === "GET" && url.pathname.startsWith("/v1/parky/")) return parkyData.handle(url);
  if (req.method === "GET" && url.pathname === "/v1/history") return history.handle(url);
  if (req.method === "GET" && url.pathname === "/v1/days") return daysWithForecast(url);
  if (req.method === "POST" && url.pathname === "/v1/parking/sample") return parking.add(req);
  if (req.method === "GET" && url.pathname === "/v1/parking/samples") return parking.list(url);
  return app.handler(req);
});
