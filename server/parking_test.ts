import { assert, assertAlmostEquals, assertEquals } from "@std/assert";
import {
  averageRows,
  CONSENT_VERSION,
  createParking,
  MIN_SAMPLES_PER_ROW,
  PARKING,
  parseSample,
  type RowPosition,
  type Sample,
} from "./parking.ts";

const T = 1_800_000_000;
const DAY = 86_400;
const good = {
  resort: "waltdisneyworldresort",
  lot: "EPCOT",
  section: "Gamora",
  row: "812",
  latitude: 28.3792,
  longitude: -81.5433,
  consent: CONSENT_VERSION,
};

type Parking = ReturnType<typeof createParking>;

const add = (parking: Parking, body: unknown) =>
  parking.add(new Request("http://x/v1/parking/sample", { method: "POST", body: JSON.stringify(body) }));

const list = async (parking: Parking): Promise<RowPosition[]> =>
  (await (await parking.list(new URL("http://x/v1/parking/samples?resort=waltdisneyworldresort"))).json()).samples;

const stored = async (kv: Deno.Kv) => {
  const out: Sample[] = [];
  for await (const e of kv.list<Sample>({ prefix: ["pk"] })) out.push(e.value);
  return out;
};

Deno.test("parseSample validates", () => {
  assertEquals(typeof parseSample(good, T), "object");
  assertEquals(parseSample({ ...good, resort: "nope" }, T), "bad resort");
  assertEquals(parseSample({ ...good, row: "" }, T), "bad lot/section/row");
  assertEquals(parseSample({ ...good, latitude: 40 }, T), "location outside the resort");
  assertEquals(typeof parseSample({ ...good, section: "" }, T), "object", "lots without sections");
});

Deno.test("parking: nothing is kept without consent, and older app versions still get an OK", async () => {
  const kv = await Deno.openKv(":memory:");
  const parking = createParking({ kv, now: () => T });
  const { consent: _, ...older } = good;
  for (const body of [older, { ...good, consent: 0 }, { ...good, consent: true }]) {
    const res = await add(parking, body);
    assertEquals(res.status, 200);
    assertEquals((await res.json()).ok, true);
  }
  assertEquals((await stored(kv)).length, 0);
  kv.close();
});

Deno.test("parking: a row is published as an average, and only from three samples", async () => {
  const kv = await Deno.openKv(":memory:");
  let t = T;
  const parking = createParking({ kv, now: () => t++ });
  const latitudes = [28.3790, 28.3792, 28.3797];
  await add(parking, { ...good, latitude: latitudes[0] });
  await add(parking, { ...good, latitude: latitudes[1] });
  await add(parking, { ...good, row: "801" });
  assertEquals(await list(parking), [], "two samples aren't enough");

  await add(parking, { ...good, latitude: latitudes[2] });
  const rows = await list(parking);
  assertEquals(rows.length, 1, "row 801 has one sample, so it stays private");
  assertEquals(rows[0].row, "812");
  assertAlmostEquals(rows[0].latitude, 28.3793, 1e-9);
  assertEquals(Object.keys(rows[0]).sort(), ["latitude", "longitude", "lot", "row", "section"], "same shape as before");
  assert(!latitudes.includes(rows[0].latitude), "not one of the points somebody sent");
  assertEquals((await parking.list(new URL("http://x/v1/parking/samples?resort=x"))).status, 400);
  kv.close();
});

Deno.test("parking: rows are averaged apart from each other", () => {
  const sample = (section: string, row: string, latitude: number): Sample => ({
    lot: "EPCOT",
    section,
    row,
    latitude,
    longitude: -81.5433,
    at: T,
  });
  const rows = averageRows([
    ...[1, 2, 3].map((i) => sample("Gamora", "801", 28.379 + i / 10_000)),
    ...[1, 2, 3].map((i) => sample("Gamora", "802", 28.381 + i / 10_000)),
    ...[1, 2, 3].map((i) => sample("Crush", "801", 28.383 + i / 10_000)),
    ...[1, 2].map((i) => sample("Crush", "802", 28.385 + i / 10_000)),
  ]);
  assertEquals(rows.map((r) => [r.section, r.row, r.latitude]), [
    ["Gamora", "801", 28.3792],
    ["Gamora", "802", 28.3812],
    ["Crush", "801", 28.3832],
  ]);
});

Deno.test("parking: samples count for 90 days, then they're deleted", async () => {
  const kv = await Deno.openKv(":memory:");
  let t = T;
  const parking = createParking({ kv, now: () => t });
  for (let i = 0; i < MIN_SAMPLES_PER_ROW; i++) {
    t = T + i;
    await add(parking, good);
  }
  // Stored by the earlier server, which kept samples for two years
  const old: Sample = { lot: "EPCOT", section: "Crush", row: "201", latitude: 28.37, longitude: -81.54, at: T - 91 * DAY };
  for (const id of ["a", "b", "c"]) await kv.set(["pk", good.resort, "EPCOT", "Crush", id], old);

  assertEquals((await list(parking)).map((r) => r.row), ["812"], "old samples no longer count");
  assertEquals(await parking.prune(), 3);
  assertEquals((await stored(kv)).length, MIN_SAMPLES_PER_ROW);

  t = T + 89 * DAY;
  assertEquals((await list(parking)).length, 1);
  t = T + 90 * DAY + 10;
  assertEquals(await list(parking), []);
  assertEquals(await parking.prune(), MIN_SAMPLES_PER_ROW);
  assertEquals((await stored(kv)).length, 0);
  kv.close();
});

Deno.test("parking: a busy row is capped without pushing out a quiet one", async () => {
  const kv = await Deno.openKv(":memory:");
  let t = T;
  const parking = createParking({ kv, now: () => t++ });
  for (let i = 0; i < 3; i++) await add(parking, { ...good, row: "801" });
  for (let i = 0; i < 80; i++) await add(parking, good);
  const samples = await stored(kv);
  assertEquals(samples.filter((s) => s.row === "812").length, PARKING.maxPerRow);
  assertEquals(samples.filter((s) => s.row === "801").length, 3);
  assertEquals(Math.min(...samples.filter((s) => s.row === "812").map((s) => s.at)) > T + 60, true, "newest kept");
  assertEquals((await list(parking)).map((r) => r.row).sort(), ["801", "812"]);
  kv.close();
});
