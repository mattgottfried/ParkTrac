// Registrations, sync acknowledgement and concurrent writes (app.ts).

import { assert, assertEquals } from "@std/assert";
import { createApp, type Device } from "./app.ts";
import type { Limits, LiveEntry, Push } from "./logic.ts";
import type { SendResult } from "./apns.ts";

const T = 1_800_000_000;
const DAY = 86_400;
const token = "ab".repeat(32);

const waitWatch = (id: string, over: Record<string, unknown> = {}) => ({
  id,
  kind: "wait",
  rideId: "r1",
  rideName: "Slinky Dog Dash",
  parkId: "hs",
  parkName: "Hollywood Studios",
  resort: "Walt Disney World",
  expiresAt: T + 3600,
  threshold: 30,
  ...over,
});

const epicWatch = (expiresAt: number) => ({
  ...waitWatch("epic-1"),
  kind: "epic",
  rideId: "epic-universe",
  parkId: "parky:universal-orlando",
  expiresAt,
  day: "2027-03-06",
  segments: ["ap_silver_pass_usf_ioa_epic"],
  names: "Heather",
});

async function setup(options: { limits?: Limits; onSend?: () => Promise<unknown>; result?: () => SendResult } = {}) {
  const kv = await Deno.openKv(":memory:");
  const sent: { token: string; push: Push }[] = [];
  const clock = { t: T };
  const state: { live: LiveEntry[] } = {
    live: [{ id: "r1", status: "OPERATING", queue: { STANDBY: { waitTime: 20 } } }],
  };
  const app = createApp({
    kv,
    limits: options.limits,
    now: () => clock.t,
    fetchLive: () => Promise.resolve(state.live),
    send: async (to, _environment, push) => {
      sent.push({ token: to, push });
      await options.onSend?.();
      return options.result?.() ?? "sent";
    },
  });
  const sync = (deviceId: string, watches: unknown[], over: Record<string, unknown> = {}) =>
    app.handler(
      new Request("http://x/v1/sync", {
        method: "POST",
        body: JSON.stringify({
          deviceId,
          token,
          environment: "production",
          timeZone: "America/New_York",
          watches,
          ...over,
        }),
      }),
    );
  const unregister = (deviceId: string) =>
    app.handler(new Request("http://x/v1/unregister", { method: "POST", body: JSON.stringify({ deviceId }) }));
  const device = async (id: string) => (await kv.get<Device>(["device", id])).value;
  const count = async (...prefix: string[]) => {
    let n = 0;
    for await (const _ of kv.list({ prefix })) n++;
    return n;
  };
  return { kv, app, sent, clock, state, sync, unregister, device, count };
}

const stored = (updatedAt: number, watches: unknown[] = []) => ({
  token,
  environment: "production",
  timeZone: "America/New_York",
  watches,
  updatedAt,
});

Deno.test("200 stale phones make room for a new one, and their alert states go too", async () => {
  const s = await setup();
  for (let i = 0; i < 200; i++) {
    await s.kv.set(["device", `old-${i}`], stored(T - 31 * DAY, [waitWatch("w", { expiresAt: T - 30 * DAY })]));
    await s.kv.set(["state", `old-${i}`, "w"], { fired: true });
  }
  const res = await s.sync("new-phone", [waitWatch("w1")]);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).acceptedIds, ["w1"]);
  assertEquals(await s.count("device"), 1);
  assertEquals(await s.count("state"), 0);
  s.kv.close();
});

Deno.test("a full server still turns a new phone away, but never one it knows", async () => {
  const s = await setup({ limits: { devices: 3, watchesPerDevice: 60 } });
  for (const id of ["a", "b", "c"]) assertEquals((await s.sync(id, [waitWatch("w")])).status, 200);
  const full = await s.sync("d", [waitWatch("w")]);
  assertEquals(full.status, 503);
  assertEquals((await full.json()).error, "server full");
  assertEquals((await s.sync("a", [waitWatch("w")])).status, 200);
  const health = await (await s.app.handler(new Request("http://x/health"))).json();
  assertEquals([health.devices, health.maxDevices], [3, 3]);
  s.kv.close();
});

Deno.test("a phone quiet for months keeps its future reservation watch", async () => {
  const s = await setup({ limits: { devices: 2, watchesPerDevice: 60 } });
  await s.kv.set(["device", "waiting"], stored(T - 200 * DAY, [epicWatch(T + 60 * DAY)]));
  await s.kv.set(["state", "waiting", "epic-1"], { epicOpen: true });
  await s.kv.set(["device", "gone"], stored(T - 200 * DAY, [epicWatch(T - DAY)]));
  assertEquals((await s.sync("new", [])).status, 200);
  assertEquals((await s.device("waiting"))?.watches.length, 1);
  assertEquals(await s.count("state", "waiting"), 1);
  assertEquals(await s.device("gone"), null);
  s.kv.close();
});

Deno.test("the poll also clears expired registrations", async () => {
  const s = await setup();
  await s.sync("phone", [waitWatch("w1", { threshold: 10 })]);
  s.clock.t = T + 29 * DAY;
  await s.app.poll();
  assertEquals((await s.device("phone"))?.watches.length, 0, "expired watches are dropped first");
  s.clock.t = T + 30 * DAY;
  await s.app.poll();
  assertEquals(await s.device("phone"), null, "a poll isn't activity");
  s.kv.close();
});

Deno.test("61 watches: 60 are acknowledged by id, the last one isn't", async () => {
  const s = await setup();
  const watches = Array.from({ length: 61 }, (_, i) => waitWatch(`w${i}`));
  const body = await (await s.sync("phone", watches)).json();
  assertEquals(body.watching, 60);
  assertEquals(body.maxWatches, 60);
  assertEquals(body.acceptedIds, watches.slice(0, 60).map((w) => w.id));
  assertEquals((await s.device("phone"))?.watches.length, 60);
  s.kv.close();
});

Deno.test("watches the server can't use are left out of acceptedIds", async () => {
  const s = await setup();
  const body = await (await s.sync("phone", [
    waitWatch("good"),
    waitWatch("expired", { expiresAt: T - 1 }),
    { ...waitWatch("future-kind"), kind: "hologram" },
  ])).json();
  assertEquals(body.acceptedIds, ["good"]);
  s.kv.close();
});

Deno.test("as many watches as the limit allows fit in one KV value", async () => {
  const s = await setup({ limits: { devices: 5, watchesPerDevice: 120 } });
  const watches = Array.from({ length: 120 }, (_, i) =>
    waitWatch(`alert-7e1c8f0a-6d7f-4c35-9a53-2f5d3d7c1b0e-${i}`, {
      rideId: "7e1c8f0a-6d7f-4c35-9a53-2f5d3d7c1b0e",
      rideName: "Star Wars: Rise of the Resistance (Disney's Hollywood Studios)",
      parkId: "288747d1-8b4f-4a64-867e-ea7c9b27bad8",
      accessPass: "DAS",
    }));
  assertEquals((await s.sync("phone", watches)).status, 200);
  s.kv.close();
});

Deno.test("a sync that lands during the poll is kept, and the push is still remembered", async () => {
  let during: (() => Promise<unknown>) | undefined;
  const s = await setup({ onSend: () => during?.() ?? Promise.resolve() });
  await s.sync("phone", [waitWatch("w1")]);
  during = async () => {
    during = undefined;
    await s.sync("phone", [waitWatch("w1"), waitWatch("added", { threshold: 5 })], { token: "cd".repeat(32) });
  };
  await s.app.poll();
  const device = await s.device("phone");
  assertEquals(device?.watches.map((w) => w.id), ["w1", "added"]);
  assertEquals(device?.token, "cd".repeat(32));
  assertEquals(device?.lastPushAt, T, "merged into the newer registration");
  await s.app.poll();
  assertEquals(s.sent.length, 1, "no second alert for the same drop");
  s.kv.close();
});

Deno.test("a watch removed during the poll leaves no state behind", async () => {
  let during: (() => Promise<unknown>) | undefined;
  const s = await setup({ onSend: () => during?.() ?? Promise.resolve() });
  await s.sync("phone", [waitWatch("w1")]);
  during = () => s.sync("phone", []);
  await s.app.poll();
  assertEquals(await s.count("state"), 0);
  s.kv.close();
});

Deno.test("turning alerts off during the poll isn't undone by it", async () => {
  let during: (() => Promise<unknown>) | undefined;
  const s = await setup({ onSend: () => during?.() ?? Promise.resolve() });
  await s.sync("phone", [waitWatch("w1"), waitWatch("w2")]);
  during = () => s.unregister("phone");
  await s.app.poll();
  assertEquals(await s.device("phone"), null);
  assertEquals(await s.count("state"), 0);
  s.kv.close();
});

Deno.test("Apple rejecting the old token doesn't delete a phone that just sent a new one", async () => {
  let during: (() => Promise<unknown>) | undefined;
  const s = await setup({ onSend: () => during?.() ?? Promise.resolve(), result: () => "unregistered" });
  await s.sync("phone", [waitWatch("w1")]);
  during = () => s.sync("phone", [waitWatch("w1")], { token: "cd".repeat(32) });
  await s.app.poll();
  assertEquals((await s.device("phone"))?.token, "cd".repeat(32));
  s.kv.close();
});

Deno.test("syncs at the same moment end as one of them, whole", async () => {
  const s = await setup();
  const sets = Array.from({ length: 6 }, (_, i) => [waitWatch(`a${i}`), waitWatch(`b${i}`)]);
  const responses = await Promise.all(sets.map((w) => s.sync("phone", w)));
  for (const r of responses) assertEquals(r.status, 200);
  const ids = (await s.device("phone"))!.watches.map((w) => w.id);
  assert(sets.some((w) => w[0].id === ids[0] && w[1].id === ids[1] && ids.length === 2), ids.join());
  s.kv.close();
});

Deno.test("one phone's failure doesn't cost the next phone its alert", async () => {
  let calls = 0;
  const s = await setup({
    onSend: () => calls++ === 0 ? Promise.reject(new Error("boom")) : Promise.resolve(),
  });
  await s.sync("a", [waitWatch("w1")]);
  await s.sync("b", [waitWatch("w1")]);
  assertEquals((await s.app.poll()).pushes, 1);
  s.kv.close();
});

Deno.test("a ride that closes for the night while down doesn't say 'back up' in the morning", async () => {
  const s = await setup();
  await s.sync("phone", [{ ...waitWatch("mustdo-r1"), kind: "down" }]);
  for (const status of ["DOWN", "CLOSED", "OPERATING"]) {
    s.state.live = [{ id: "r1", status }];
    await s.app.poll();
  }
  assertEquals(s.sent.map((p) => p.push.title), ["⚠️ Slinky Dog Dash is down"]);
  s.kv.close();
});

Deno.test("unregister removes the phone and its states, and is fine when there's nothing", async () => {
  const s = await setup();
  await s.sync("phone", [waitWatch("w1")]);
  await s.app.poll();
  assertEquals(await s.count("state"), 1);
  assertEquals((await s.unregister("phone")).status, 200);
  assertEquals((await s.count("device")) + (await s.count("state")), 0);
  assertEquals((await s.unregister("phone")).status, 200);
  s.kv.close();
});
