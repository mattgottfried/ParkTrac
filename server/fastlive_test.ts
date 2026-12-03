import { assertEquals } from "@std/assert";
import { createFastLive, mergeLive, parkyParkKey, rideNameKey } from "./fastlive.ts";
import type { LiveEntry } from "./logic.ts";

Deno.test("fastlive: park names map to Parky keys", () => {
  assertEquals(parkyParkKey("Magic Kingdom Park"), "magic-kingdom");
  assertEquals(parkyParkKey("Universal Islands of Adventure"), "islands-of-adventure");
  assertEquals(parkyParkKey("Universal Epic Universe"), "epic-universe");
  assertEquals(parkyParkKey("Tokyo Disneyland"), undefined);
  assertEquals(parkyParkKey("Universal Volcano Bay"), undefined);
});

Deno.test("fastlive: ride names match across trademark symbols and accents", () => {
  assertEquals(
    rideNameKey("Harry Potter and the Forbidden Journey™"),
    rideNameKey("Harry Potter and the Forbidden Journey"),
  );
  assertEquals(rideNameKey("Mario Kart™: Bowser's Challenge"), rideNameKey("Mario Kart: Bowser's Challenge"));
  assertEquals(rideNameKey("The Cat in The Hat™"), rideNameKey("Cat in the Hat"));
  assertEquals(rideNameKey('"it\'s a small world"'), rideNameKey("it's a small world"));
});

const tp: LiveEntry[] = [
  {
    id: "tp-1",
    name: "Big Thunder Mountain Railroad",
    entityType: "ATTRACTION",
    status: "OPERATING",
    queue: { STANDBY: { waitTime: 45 } },
  },
  {
    id: "tp-2",
    name: '"it\'s a small world"',
    entityType: "ATTRACTION",
    status: "OPERATING",
    queue: { STANDBY: { waitTime: 20 } },
  },
  {
    id: "tp-3",
    name: "Mystery Ride",
    entityType: "ATTRACTION",
    status: "OPERATING",
    queue: { STANDBY: { waitTime: 5 } },
  },
  { id: "tp-show", name: "Happily Ever After", entityType: "SHOW", status: "OPERATING" },
];

Deno.test("fastlive: Parky overrides status, wait and Lightning Lane; keeps ids; unknown never overrides", () => {
  const { entries, matched } = mergeLive(tp, [
    { name: "Big Thunder Mountain Railroad", status: "DOWN", wait_minutes: null },
    {
      name: '"it\'s a small world"',
      status: "OPERATING",
      wait_minutes: 15,
      lightning_lane: {
        type: "multi_pass",
        state: "AVAILABLE",
        return_start: "2026-12-03T16:40:00.000Z",
        return_end: "2026-12-03T17:40:00.000Z",
      },
    },
    { name: "Mystery Ride", status: "UNKNOWN", wait_minutes: 99 },
  ]);
  assertEquals(matched, 2);
  assertEquals(entries.map((e) => e.id), ["tp-1", "tp-2", "tp-3", "tp-show"]);
  assertEquals(entries[0].status, "DOWN");
  assertEquals(entries[0].queue?.STANDBY?.waitTime, null);
  assertEquals(entries[1].queue?.STANDBY?.waitTime, 15);
  assertEquals(entries[1].queue?.RETURN_TIME?.returnStart, "2026-12-03T16:40:00.000Z");
  assertEquals(entries[2].queue?.STANDBY?.waitTime, 5, "Parky UNKNOWN keeps themeparks.wiki");
});

Deno.test("fastlive: endpoint credits Parky, caches, and passes through without it", async () => {
  let t = 1000, tpCalls = 0, parkyCalls = 0;
  let parkyUp = true;
  const fl = createFastLive({
    now: () => t,
    fetchThemeParks: () => {
      tpCalls++;
      return Promise.resolve({ name: "Magic Kingdom Park", liveData: tp });
    },
    fetchParkyWaits: () => {
      parkyCalls++;
      return Promise.resolve(
        parkyUp ? [{ name: "Big Thunder Mountain Railroad", status: "OPERATING", wait_minutes: 30 }] : undefined,
      );
    },
  });
  const res = await fl.handle(new URL("http://x/v1/live?parkId=75ea578a-adc8-4116-a54d-dccb60765ef9"));
  const body = await res.json();
  assertEquals(res.status, 200);
  assertEquals(body.parkyRides, 1);
  assertEquals(body.attribution.text, "Live data from parkypass.com");
  assertEquals(body.liveData[0].queue.STANDBY.waitTime, 30);
  await fl.live("75ea578a-adc8-4116-a54d-dccb60765ef9");
  assertEquals([tpCalls, parkyCalls], [1, 1], "cached");
  t += 31;
  parkyUp = false;
  const plain = await fl.live("75ea578a-adc8-4116-a54d-dccb60765ef9");
  assertEquals(plain?.parky, 0);
  assertEquals(plain?.liveData[0].queue?.STANDBY?.waitTime, 45, "Parky down: themeparks.wiki as-is");
  const bad = await fl.handle(new URL("http://x/v1/live?parkId=../etc"));
  assertEquals(bad.status, 400);
  await bad.body?.cancel();
});

Deno.test("parkyFetch: a rejected key falls back to keyless and stays keyless", async () => {
  const { parkyFetch, parkyKeyState } = await import("./fastlive.ts");
  Deno.env.set("PARKY_KEY", "pk_live_bad");
  parkyKeyState.rejected = false;
  const seen: (string | null)[] = [];
  const fake = ((_u: string, init?: RequestInit) => {
    const k = new Headers(init?.headers).get("X-Parky-Key");
    seen.push(k);
    return Promise.resolve(new Response("{}", { status: k ? 401 : 200 }));
  }) as typeof fetch;
  assertEquals((await parkyFetch("https://x/a", 1000, fake)).status, 200);
  assertEquals(seen, ["pk_live_bad", null]);
  assertEquals((await parkyFetch("https://x/b", 1000, fake)).status, 200);
  assertEquals(seen.length, 3, "no second try with the bad key");
  Deno.env.delete("PARKY_KEY");
  parkyKeyState.rejected = false;
});
