// Run with: node --test web/core.test.js
const test = require("node:test");
const assert = require("node:assert/strict");
const T = require("./core.js");

const MILE = T.METERS_PER_MILE;

test("parseDuration", () => {
  assert.equal(T.parseDuration("2420s"), 2420);
  assert.equal(T.parseDuration("3.5s"), 3.5);
  assert.equal(T.parseDuration(undefined), null);
  assert.throws(() => T.parseDuration("12"));
});

test("decodePolyline matches Google's documented example", () => {
  const pts = T.decodePolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@");
  assert.deepEqual(pts, [[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]]);
});

test("speed intervals: omitted start index means 0", () => {
  const iv = T.parseSpeedIntervals([{ endPolylinePointIndex: 1, speed: "NORMAL" }]);
  assert.deepEqual(iv, [{ start: 0, end: 1, speed: "NORMAL" }]);
});

// A straight north-south line, points ~0.1 mile apart.
const STEP_DEG = 0.1 * MILE / 111195; // degrees of latitude per 0.1 mile
const line = Array.from({ length: 51 }, (_, i) => [37 + i * STEP_DEG, -121]);

test("firstJam finds and merges touching jam intervals", () => {
  const intervals = [
    { start: 0, end: 20, speed: "NORMAL" },
    { start: 20, end: 25, speed: "TRAFFIC_JAM" },
    { start: 25, end: 30, speed: "TRAFFIC_JAM" },
    { start: 30, end: 50, speed: "SLOW" },
  ];
  const jam = T.firstJam(line, intervals);
  assert.ok(jam);
  assert.ok(Math.abs(jam.distanceToStartM - 2 * MILE) < 5);
  assert.ok(Math.abs(jam.lengthM - 1 * MILE) < 5);
});

test("firstJam ignores tiny jams", () => {
  const jam = T.firstJam(line, [{ start: 10, end: 11, speed: "TRAFFIC_JAM" }]);
  assert.equal(jam, null); // 0.1 mile < 200 m
});

test("trafficSpans splits the route by speed and merges touching stretches", () => {
  const spans = T.trafficSpans(line, [
    { start: 0, end: 20, speed: "NORMAL" },
    { start: 20, end: 25, speed: "TRAFFIC_JAM" },
    { start: 25, end: 30, speed: "TRAFFIC_JAM" },
    { start: 30, end: 50, speed: "SLOW" },
  ]);
  assert.deepEqual(spans.map((s) => s.speed), ["NORMAL", "TRAFFIC_JAM", "SLOW"]);
  assert.deepEqual(spans.map((s) => s.points.length), [21, 11, 21]);
  assert.deepEqual(spans[0].points[20], spans[1].points[0]); // no gap in the line
});

test("trafficSpans: gaps and missing intervals are unspecified, indices clamp", () => {
  assert.deepEqual(T.trafficSpans(line, [{ start: 10, end: 20, speed: "SLOW" }]).map((s) => s.speed),
    ["SPEED_UNSPECIFIED", "SLOW", "SPEED_UNSPECIFIED"]);
  assert.deepEqual(T.trafficSpans(line, []).map((s) => s.speed), ["SPEED_UNSPECIFIED"]);
  assert.deepEqual(T.trafficSpans(line.slice(0, 1), []), []);
  const clamped = T.trafficSpans(line, [{ start: 40, end: 999, speed: "TRAFFIC_JAM" }]);
  assert.equal(clamped[clamped.length - 1].speed, "TRAFFIC_JAM");
  assert.deepEqual(clamped[clamped.length - 1].points.at(-1), line[50]);
});

const mph = T.mphToMps;

test("advice: ease off to reach the jam as it clears", () => {
  // 3 miles ahead, clears in 3 min 10 s, driving 65 in a 65.
  const a = T.adviseSpeed(3 * MILE, 190, mph(65), 65);
  assert.equal(a.kind, "ease_off");
  // raw = 3 / (190/3600) = 56.8 mph, clamped up to the floor 60.
  assert.equal(a.targetMph, 60);
  assert.equal(a.laneHint, true);
});

test("advice: never below limit - 5", () => {
  const a = T.adviseSpeed(1 * MILE, 600, mph(65), 65);
  assert.equal(a.targetMph, 60);
});

test("advice: never above current speed or the limit", () => {
  // Driving 70 in a 65: upper bound is 65.
  const a = T.adviseSpeed(3 * MILE, 175, mph(70), 65);
  assert.equal(a.kind, "ease_off");
  assert.ok(a.targetMph <= 65);
});

test("advice: none when you'd arrive after it clears", () => {
  const a = T.adviseSpeed(3 * MILE, 100, mph(65), 65);
  assert.equal(a.kind, "none");
});

test("advice: already at the floor gives awareness only", () => {
  const a = T.adviseSpeed(3 * MILE, 600, mph(58), 65);
  assert.equal(a.kind, "traffic_ahead");
});

test("advice: small change is skipped", () => {
  // Floor is 60; driving 61 -> change of 1 mph.
  const a = T.adviseSpeed(3 * MILE, 600, mph(61), 65);
  assert.equal(a.kind, "none");
});

test("advice: never below traffic flow", () => {
  const a = T.adviseSpeed(3 * MILE, 600, mph(65), 65, 62);
  assert.equal(a.targetMph, 62);
});

test("advice: unknown clear time gives awareness, beyond lookahead gives none", () => {
  assert.equal(T.adviseSpeed(2 * MILE, null, mph(65), 65).kind, "traffic_ahead");
  assert.equal(T.adviseSpeed(9 * MILE, 300, mph(65), 65).kind, "none");
  assert.equal(T.adviseSpeed(2 * MILE, 300, mph(10), 65).kind, "none");
});

test("budget enforces daily and monthly caps and resets", () => {
  const b = T.makeBudget({}, { monthly: { pro: 3 }, daily: { pro: 2 } });
  const d1 = new Date("2026-11-26T10:00:00Z");
  assert.ok(b.canSpend("pro", d1)); b.record("pro", d1);
  assert.ok(b.canSpend("pro", d1)); b.record("pro", d1);
  assert.equal(b.canSpend("pro", d1), false); // daily cap
  const d2 = new Date("2026-11-27T10:00:00Z");
  assert.ok(b.canSpend("pro", d2)); b.record("pro", d2);
  assert.equal(b.canSpend("pro", d2), false); // monthly cap
  const d3 = new Date("2026-12-01T00:00:01Z");
  assert.ok(b.canSpend("pro", d3)); // new month
  assert.equal(b.canSpend("enterprise", d3), false); // no limit set means zero
});

function fakeProvider(script) {
  const calls = [];
  return {
    calls,
    skuFor: (op) => (op === "locateTraffic" ? "enterprise" : "pro"),
    async checkDelay(origin, dest, opts) {
      calls.push(opts && opts.alternatives ? "alternatives" : "checkDelay");
      return opts && opts.alternatives ? script.alternatives() : script.delay();
    },
    async locateTraffic() { calls.push("locateTraffic"); return script.locate(); },
    async checkSegment(a, b, offset) { calls.push("checkSegment:" + offset); return script.segment(offset); },
  };
}

test("monitor: Pro watches, Enterprise locates on a jump, Pro probes clear time, advice follows", async () => {
  let delay = 30;
  const p = fakeProvider({
    delay: () => ({ durationS: 1800 + delay, staticDurationS: 1800 }),
    alternatives: () => ({ durationS: 2300, staticDurationS: 1800, alternativeDurationsS: [1900] }),
    locate: () => ({
      durationS: 2300, staticDurationS: 1800, points: line,
      intervals: [{ start: 0, end: 30, speed: "NORMAL" }, { start: 30, end: 40, speed: "TRAFFIC_JAM" }],
    }),
    segment: (offset) => (offset >= 600 ? { durationS: 100, staticDurationS: 90 } : { durationS: 400, staticDurationS: 90 }),
  });
  const budget = T.makeBudget({});
  const m = T.makeMonitor(p, budget, "Home");
  const t0 = new Date("2026-11-26T17:00:00Z");
  const at = (s) => new Date(t0.getTime() + s * 1000);
  const base = { location: [37, -121], speedMps: mph(65), speedLimitMph: 65 };

  let ev = await m.tick({ ...base, now: at(0), odometerM: 0 });
  assert.deepEqual(ev.map((e) => e.kind), ["delay"]);
  // Calm road -> next check after 240 s, not 120.
  ev = await m.tick({ ...base, now: at(130), odometerM: 100 });
  assert.equal(ev.length, 0);

  delay = 400; // jump of 370 s over the lowest (30)
  ev = await m.tick({ ...base, now: at(250), odometerM: 200 });
  const kinds = ev.map((e) => e.kind);
  assert.ok(kinds.includes("jam_located"));
  assert.ok(kinds.includes("faster_route"));
  assert.ok(kinds.includes("advice"));
  assert.deepEqual(p.calls, ["checkDelay", "checkDelay", "locateTraffic", "alternatives", "checkSegment:300", "checkSegment:600"]);
  const advice = ev.find((e) => e.kind === "advice");
  // Jam starts 3 miles from where we were at locate; clears in 600 s; 3 mi / 600 s = 18 mph -> floor 60.
  assert.equal(advice.advice.kind, "ease_off");
  assert.equal(advice.advice.targetMph, 60);
  assert.equal(budget.used("enterprise", at(250)).day, 1);
  assert.equal(budget.used("pro", at(250)).day, 5);

  // Driving past the jam start drops it.
  ev = await m.tick({ ...base, now: at(260), odometerM: 200 + 3 * MILE + 10 });
  assert.equal(ev.filter((e) => e.kind === "advice").length, 0);
  assert.equal(m.state.jam, null);
});

test("monitor: stops calling when the budget is used up", async () => {
  const p = fakeProvider({ delay: () => ({ durationS: 100, staticDurationS: 100 }) });
  const budget = T.makeBudget({}, { monthly: { pro: 1, enterprise: 0 }, daily: { pro: 1, enterprise: 0 } });
  const m = T.makeMonitor(p, budget, "Home");
  const base = { location: [37, -121], speedMps: 30, speedLimitMph: 65, odometerM: 0 };
  await m.tick({ ...base, now: new Date("2026-11-26T17:00:00Z") });
  const ev = await m.tick({ ...base, now: new Date("2026-11-26T17:10:00Z") });
  assert.deepEqual(ev.map((e) => e.kind), ["budget_exhausted"]);
  assert.deepEqual(p.calls, ["checkDelay"]);
});

test("monitor: a trip that starts in a jam locates on the first check", async () => {
  const p = fakeProvider({
    delay: () => ({ durationS: 2400, staticDurationS: 1800 }),
    alternatives: () => ({ durationS: 2400, staticDurationS: 1800 }),
    locate: () => ({ durationS: 2400, staticDurationS: 1800, points: line, intervals: [] }),
  });
  const m = T.makeMonitor(p, T.makeBudget({}), "Home");
  const ev = await m.tick({ location: [37, -121], speedMps: 30, speedLimitMph: 65, odometerM: 0, now: new Date() });
  assert.deepEqual(ev.map((e) => e.kind), ["delay", "no_jam_found"]);
});
