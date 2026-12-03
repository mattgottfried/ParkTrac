import { assertEquals } from "@std/assert";
import { createParkyData, shapeBestTimes, shapeCrowdForecast, shapeEvents, shapePassPrices, shapeBuses, shapeBusHotels, shapeHotels, shapeConditions, shapeReliability, shapeTickets } from "./parkydata.ts";
import { mergeLive } from "./fastlive.ts";
import { lightningPush, localDay } from "./logic.ts";
import type { LiveEntry } from "./logic.ts";

const entries: LiveEntry[] = [
  { id: "tp-hp", name: "Harry Potter and the Forbidden Journey™", entityType: "ATTRACTION", status: "OPERATING" },
  { id: "tp-trolls", name: "Trolls Trollercoaster", entityType: "ATTRACTION", status: "OPERATING" },
];

Deno.test("single rider wait merges as SINGLE_RIDER only when the line is running", () => {
  const { entries: out } = mergeLive(entries, [
    {
      name: "Harry Potter and the Forbidden Journey",
      status: "OPERATING",
      wait_minutes: 20,
      single_rider_available: true,
      single_rider_wait_minutes: 5,
    },
    { name: "Trolls Trollercoaster", status: "OPERATING", wait_minutes: 15, single_rider_available: false },
  ]);
  // deno-lint-ignore no-explicit-any
  assertEquals((out[0].queue as any).SINGLE_RIDER, { waitTime: 5 });
  // deno-lint-ignore no-explicit-any
  assertEquals((out[1].queue as any).SINGLE_RIDER, undefined);
});

Deno.test("reliability maps Parky rides to app ride ids", () => {
  const ids = new Map([["trollstrollercoaster", "tp-trolls"]]);
  const r = shapeReliability({
    rides: [
      {
        name: "Trolls Trollercoaster",
        uptime_pct: 89.07,
        outages_per_day: 0.47,
        average_outage_minutes: 115.6,
        longest_outage_minutes: 297.7,
        days_observed: 30,
      },
      { name: "Unknown Ride", uptime_pct: 50 },
    ],
  }, ids);
  assertEquals(r.rides.length, 1);
  assertEquals(r.rides[0].rideId, "tp-trolls");
  assertEquals(r.rides[0].uptimePct, 89.07);
});

Deno.test("conditions keep lightning risk and alerts", () => {
  const c = shapeConditions({
    weather: {
      summary: "Storms",
      lightning_risk: "high",
      thunderstorm_alert: true,
      alerts: [{ event: "Severe Thunderstorm Warning" }],
      feels_like_f: 95,
    },
  });
  assertEquals(c.weather?.lightningRisk, "high");
  assertEquals(c.weather?.alerts, ["Severe Thunderstorm Warning"]);
  assertEquals(shapeConditions({ weather: null }).weather, null);
});

Deno.test("tickets: one-day gate price per park", () => {
  const t = shapeTickets({
    date: "2027-03-06",
    tickets: [
      {
        name: "1-Day Ticket",
        family: "base",
        parks: "EPIC",
        days: 1,
        age_group: "adult",
        eligibility: "general",
        event: null,
        price: 184.99,
      },
      {
        family: "base",
        parks: "USF+IOA",
        days: 1,
        age_group: "adult",
        eligibility: "general",
        event: null,
        price: 164.99,
      },
      {
        family: "park_to_park",
        parks: "USF+IOA",
        days: 1,
        age_group: "adult",
        eligibility: "general",
        event: null,
        price: 219.99,
      },
      { family: "base", parks: "mk", days: 1, age_group: "adult", eligibility: "general", event: null, price: 209 },
      { family: "base", parks: "mk", days: 1, age_group: "child", eligibility: "general", event: null, price: 199 },
    ],
  });
  assertEquals(t.prices["epic-universe"], 184.99);
  assertEquals(t.prices["islands-of-adventure"], 164.99);
  assertEquals(t.prices["magic-kingdom"], 209);
  assertEquals(t.parkToPark, 219.99);
});

Deno.test("parky endpoints cache, credit Parky, and validate input", async () => {
  let calls = 0;
  const data = createParkyData({
    now: () => 1000,
    get: (path) => {
      calls++;
      return Promise.resolve(
        path.includes("reliability") ? { rides: [{ name: "Trolls Trollercoaster", uptime_pct: 90 }] } : undefined,
      );
    },
    themeParks: () => Promise.resolve({ name: "Universal Studios Florida", liveData: entries }),
  });
  const res = await data.handle(new URL("http://x/v1/parky/reliability?parkId=eb3f4560-2383-4a36-9152-6b5e5ed2ac4a"));
  const body = await res.json();
  assertEquals(body.rides[0].rideId, "tp-trolls");
  assertEquals(body.attribution.text, "Live data from parkypass.com");
  await data.reliability("eb3f4560-2383-4a36-9152-6b5e5ed2ac4a");
  assertEquals(calls, 1);
  const bad = await data.handle(new URL("http://x/v1/parky/tickets?resort=tdr&date=2027-01-01"));
  assertEquals(bad.status, 400);
  await bad.body?.cancel();
});

Deno.test("lightning push text and local day", () => {
  assertEquals(lightningPush("Universal Epic Universe", "p1").title, "Lightning Nearby");
  assertEquals(localDay(1_800_000_000, "America/New_York"), "2027-01-15");
});

Deno.test("best times: predictions by hour, typical waits as the fallback", () => {
  const p = shapeBestTimes({
    summary: { basis: "predicted", best_windows: [{ start_hour: 9, end_hour: 11 }] },
    predicted_hours: [{ hour: 9, predicted_wait_minutes: 24 }, {
      hour: 22,
      predicted_wait_minutes: 0,
      park_closed: true,
    }],
    typical_hours: [{ hour: 9, typical_wait_minutes: 12.5 }],
  });
  assertEquals(p.hours, { "9": 24 });
  assertEquals([p.bestStart, p.bestEnd], [9, 11]);
  const t = shapeBestTimes({
    summary: { basis: "typical" },
    typical_hours: [{ hour: 10, typical_wait_minutes: 12.5 }],
  });
  assertEquals(t.hours, { "10": 13 });
});

Deno.test("crowd forecast averages the parks per day", () => {
  const f = shapeCrowdForecast([
    { name: "Magic Kingdom", body: { days: [{ date: "2026-12-03", crowd_level: 3, level_low: 1, level_high: 4, notes: ["Party tonight"] }] } },
    { name: "EPCOT", body: { days: [{ date: "2026-12-03", crowd_level: 6, level_low: 4, level_high: 8, notes: [] }] } },
  ]);
  const d = (f!.days as Record<string, { level: number; low: number; high: number; notes: string[]; parks: unknown[] }>)["2026-12-03"];
  assertEquals(d.level, 4.5);
  assertEquals([d.low, d.high], [1, 8]);
  assertEquals(d.notes, ["Party tonight"]);
  assertEquals(d.parks.length, 2);
  assertEquals(shapeCrowdForecast([]), undefined);
});

Deno.test("event nights shape", () => {
  const e = shapeEvents({
    data_status: "available",
    nights: [{ event: "mvmcp", name: "Party", date: "2026-12-18", park_key: "magic-kingdom", status: "sold_out", available: false, price: null }, { bad: 1 }],
  });
  assertEquals(e.nights.length, 1);
  assertEquals(e.nights[0], { event: "mvmcp", name: "Party", date: "2026-12-18", park: "magic-kingdom", status: "sold_out", available: false, price: null });
});

Deno.test("pass prices shape", () => {
  const p = shapePassPrices({
    date: "2026-12-20",
    prices: [{ product: "multi_pass", product_name: "Lightning Lane Multi Pass", price: 35, available: true }, { product: "x" }],
  });
  assertEquals(p, { date: "2026-12-20", prices: [{ product: "multi_pass", name: "Lightning Lane Multi Pass", price: 35, available: true }] });
  assertEquals(shapePassPrices({ prices: [] }), undefined);
});

Deno.test("bus hotels and next buses shape", () => {
  assertEquals(shapeBusHotels({ stops: [{ resort: "Pop" }, { resort: "Art" }, { resort: "Pop" }] }), { hotels: ["Art", "Pop"] });
  const b = shapeBuses({
    stops: [{ name: "Aruba", routes: [{ to: "Magic Kingdom Park", next_departure_at: "2026-12-03T17:12:00.000Z", arrives_at: "2026-12-03T17:32:00.000Z", frequency_minutes: 20 }, { to: "EPCOT", next_departure_at: null }] }],
  });
  assertEquals(b.stops[0].routes.length, 2);
  assertEquals(b.stops[0].routes[0].departsAt, "2026-12-03T17:12:00.000Z");
  assertEquals(b.stops[0].routes[1].departsAt, null);
});

Deno.test("hotel availability shape", () => {
  const h = shapeHotels({
    hotels: [
      { name: "Disney's Pop Century Resort", night: "2026-12-05", available: true, rate: 212.5, room_type: "Standard Room", rooms_left: 3 },
      { name: "Disney's Riviera Resort", night: "2026-12-05", available: false, rate: null },
    ],
  });
  assertEquals(h!.hotels[0], { name: "Disney's Pop Century Resort", night: "2026-12-05", available: true, rate: 212.5, roomType: "Standard Room", roomsLeft: 3 });
  assertEquals(h!.hotels[1].available, false);
});
