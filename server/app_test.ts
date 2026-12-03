import { assert, assertEquals } from "@std/assert";
import { createApp } from "./app.ts";
import type { LiveEntry, Push } from "./logic.ts";
import type { SendResult } from "./apns.ts";
import { payload } from "./apns.ts";

const T = 1_800_000_000;
const token = "ab".repeat(32);

function setup(opts: { result?: SendResult } = {}) {
  const sent: Push[] = [];
  let liveData: LiveEntry[] = [{ id: "r1", status: "OPERATING", queue: { STANDBY: { waitTime: 50 } } }];
  const fetched: string[] = [];
  return Deno.openKv(":memory:").then((kv) => {
    const app = createApp({
      kv,
      now: () => T,
      fetchLive: (parkId) => {
        fetched.push(parkId);
        return Promise.resolve(liveData);
      },
      send: (_t, _e, push) => {
        sent.push(push);
        return Promise.resolve(opts.result ?? "sent");
      },
    });
    return { kv, app, sent, fetched, setLive: (d: LiveEntry[]) => (liveData = d) };
  });
}

const sync = (app: ReturnType<typeof createApp>, watches: unknown[]) =>
  app.handler(
    new Request("http://x/v1/sync", {
      method: "POST",
      body: JSON.stringify({
        deviceId: "dev-1",
        token,
        environment: "production",
        timeZone: "America/New_York",
        watches,
      }),
    }),
  );

const waitWatch = {
  id: "w1",
  kind: "wait",
  rideId: "r1",
  rideName: "Slinky Dog Dash",
  parkId: "hs",
  parkName: "Hollywood Studios",
  resort: "Walt Disney World",
  expiresAt: T + 3600,
  threshold: 30,
  accessPass: null,
};

Deno.test("sync → poll → push once → state returned on next sync", async () => {
  const { kv, app, sent, fetched, setLive } = await setup();
  const res = await sync(app, [waitWatch]);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).watching, 1);

  await app.poll();
  assertEquals(sent.length, 0, "50 min isn't under 30");
  assertEquals(fetched, ["hs"]);

  setLive([{ id: "r1", status: "OPERATING", queue: { STANDBY: { waitTime: 25 } } }]);
  assertEquals((await app.poll()).pushes, 1);
  assertEquals((await app.poll()).pushes, 0, "one-shot");
  assertEquals(sent[0].info.postedWait, 25);

  const again = await (await sync(app, [waitWatch])).json();
  assertEquals(again.states.w1.fired, true);
  assertEquals(again.lastPushAt, T);

  // Removing the watch forgets its state
  await sync(app, []);
  assertEquals((await kv.get(["state", "dev-1", "w1"])).value, null);
  kv.close();
});

Deno.test("no watches → no fetches", async () => {
  const { kv, app, fetched } = await setup();
  await sync(app, []);
  await app.poll();
  assertEquals(fetched.length, 0);
  kv.close();
});

Deno.test("unregistered token deletes the device", async () => {
  const { kv, app } = await setup({ result: "unregistered" });
  await sync(app, [{ ...waitWatch, threshold: 60 }]);
  await app.poll();
  assertEquals((await kv.get(["device", "dev-1"])).value, null);
  kv.close();
});

Deno.test("failed send keeps state so it retries, and reports the error", async () => {
  const { kv, app, sent } = await setup({ result: "badToken" });
  await sync(app, [{ ...waitWatch, threshold: 60 }]);
  await app.poll();
  await app.poll();
  assertEquals(sent.length, 2);
  const body = await (await sync(app, [{ ...waitWatch, threshold: 60 }])).json();
  assert(String(body.lastError).includes("rejected"));
  kv.close();
});

Deno.test("bad requests are rejected", async () => {
  const { kv, app } = await setup();
  const res = await app.handler(new Request("http://x/v1/sync", { method: "POST", body: "{" }));
  assertEquals(res.status, 400);
  await res.body?.cancel();
  const health = await app.handler(new Request("http://x/health"));
  assertEquals((await health.json()).ok, true);
  kv.close();
});

Deno.test("payload puts custom keys at the top level", () => {
  const p = payload({ title: "t", body: "b", category: "C", threadId: "th", collapseId: "c", info: { rideId: "r1" } });
  assertEquals(p.rideId, "r1");
  assertEquals((p.aps as Record<string, unknown>).category, "C");
});

Deno.test("poll: epic watch pushes when Parky shows the day open, fetches Parky at most every 5 minutes", async () => {
  const kv = await Deno.openKv(":memory:");
  const sent: Push[] = [];
  let calls = 0;
  let open = false;
  let t = T;
  const app = createApp({
    kv,
    now: () => t,
    fetchLive: () => Promise.resolve([]),
    fetchEpic: () => {
      calls++;
      return Promise.resolve({ "2027-03-06": { ap_silver_pass_usf_ioa_epic: open ? "open" : "full" } });
    },
    send: (_t, _e, push) => {
      sent.push(push);
      return Promise.resolve("sent");
    },
  });
  const res = await app.handler(
    new Request("http://x/v1/sync", {
      method: "POST",
      body: JSON.stringify({
        deviceId: "dev-1",
        token,
        environment: "production",
        timeZone: "America/New_York",
        watches: [{
          id: "epic-w1",
          kind: "epic",
          rideId: "epic-universe",
          rideName: "Epic Universe",
          parkId: "parky:universal-orlando",
          parkName: "Universal Epic Universe",
          resort: "Universal Orlando",
          expiresAt: T + 86_400,
          day: "2027-03-06",
          segments: ["ap_silver_pass_usf_ioa_epic"],
          names: "Heather",
        }],
      }),
    }),
  );
  assertEquals(res.status, 200);
  await res.body?.cancel();

  await app.poll();
  assertEquals(sent.length, 0, "full: no push");
  open = true;
  t += 60;
  await app.poll();
  assertEquals(calls, 1, "cached for 5 minutes");
  assertEquals(sent.length, 0);
  t += 300;
  await app.poll();
  assertEquals(calls, 2);
  assertEquals(sent.length, 1);
  assertEquals(sent[0].title, "Epic Universe Is Open");
  t += 300;
  await app.poll();
  assertEquals(sent.length, 1, "no repeat while it stays open");
  kv.close();
});

Deno.test("poll: lightning heads-up once per park per day to phones watching there", async () => {
  const kv = await Deno.openKv(":memory:");
  const sent: Push[] = [];
  const app = createApp({
    kv,
    now: () => T,
    fetchLive: () => Promise.resolve([{ id: "r1", status: "OPERATING", queue: { STANDBY: { waitTime: 50 } } }]),
    lightningRisk: () => Promise.resolve("high"),
    send: (_t, _e, push) => {
      sent.push(push);
      return Promise.resolve("sent");
    },
  });
  const res = await app.handler(
    new Request("http://x/v1/sync", {
      method: "POST",
      body: JSON.stringify({
        deviceId: "dev-1",
        token,
        environment: "production",
        timeZone: "America/New_York",
        watches: [{
          id: "w1",
          kind: "reopen",
          rideId: "r9",
          rideName: "X",
          parkId: "p1",
          parkName: "Epic",
          resort: "Universal Orlando",
          expiresAt: T + 3600,
        }],
      }),
    }),
  );
  await res.body?.cancel();
  await app.poll();
  await app.poll();
  assertEquals(sent.filter((p) => p.title === "Lightning Nearby").length, 1);
  kv.close();
});

Deno.test("poll: event watch pushes once when a sold-out night goes back on sale", async () => {
  const kv = await Deno.openKv(":memory:");
  const sent: Push[] = [];
  let onSale = false;
  const fetched: string[] = [];
  const app = createApp({
    kv,
    now: () => T,
    fetchLive: (p) => {
      fetched.push(p);
      return Promise.resolve([]);
    },
    fetchEvents: () => Promise.resolve(new Map([["mickeys-very-merry-christmas-party|2026-12-18", onSale]])),
    send: (_t, _e, push) => {
      sent.push(push);
      return Promise.resolve("sent");
    },
  });
  const res = await sync(app, [{
    id: "event-mvmcp-2026-12-18",
    kind: "event",
    rideId: "event-mickeys-very-merry-christmas-party",
    rideName: "Mickey's Very Merry Christmas Party",
    parkId: "parky:walt-disney-world",
    parkName: "Magic Kingdom",
    resort: "Walt Disney World",
    expiresAt: T + 86_400,
    event: "mickeys-very-merry-christmas-party",
    day: "2026-12-18",
    resortKey: "walt-disney-world",
  }]);
  assertEquals(res.status, 200);
  await res.body?.cancel();
  await app.poll();
  assertEquals(sent.length, 0, "sold out: quiet");
  onSale = true;
  await app.poll();
  assertEquals(sent.length, 1);
  assertEquals(sent[0].title, "Tickets Back On Sale");
  await app.poll();
  assertEquals(sent.length, 1, "no repeat while on sale");
  assertEquals(fetched.length, 0, "no themeparks.wiki fetch for event watches");
  kv.close();
});
