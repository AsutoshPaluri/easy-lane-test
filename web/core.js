// Pure logic for the phone web test page. A port of prototype/trafficcore.py.
// No network and no DOM here, so node can test it (web/core.test.js).
(function (root) {
  "use strict";

  const MPS_PER_MPH = 0.44704;
  const METERS_PER_MILE = 1609.344;
  const mphToMps = (mph) => mph * MPS_PER_MPH;
  const mpsToMph = (mps) => mps / MPS_PER_MPH;

  function parseDuration(value) {
    if (value === undefined || value === null) return null;
    const text = String(value).trim();
    if (!text.endsWith("s")) throw new Error("unexpected duration format: " + text);
    const n = Number(text.slice(0, -1));
    if (!Number.isFinite(n)) throw new Error("unexpected duration format: " + text);
    return n;
  }

  function parseSpeedIntervals(raw) {
    return (raw || []).map((it) => ({
      start: Number(it.startPolylinePointIndex || 0), // omitted means 0 (proto3)
      end: Number(it.endPolylinePointIndex || 0),
      speed: String(it.speed || "SPEED_UNSPECIFIED"),
    }));
  }

  function decodePolyline(encoded) {
    const points = [];
    let index = 0, lat = 0, lng = 0;
    const len = encoded.length;
    while (index < len) {
      const deltas = [];
      for (let k = 0; k < 2; k++) {
        let result = 0, shift = 0, byte;
        do {
          if (index >= len) throw new Error("truncated polyline");
          byte = encoded.charCodeAt(index++) - 63;
          result += (byte & 0x1f) * Math.pow(2, shift); // avoid 32-bit overflow
          shift += 5;
        } while (byte >= 0x20);
        deltas.push(result % 2 === 1 ? -(result + 1) / 2 : result / 2);
      }
      lat += deltas[0];
      lng += deltas[1];
      points.push([lat / 1e5, lng / 1e5]);
    }
    return points;
  }

  function haversineM(a, b) {
    const r = 6371008.8, rad = Math.PI / 180;
    const lat1 = a[0] * rad, lat2 = b[0] * rad;
    const dlat = lat2 - lat1, dlon = (b[1] - a[1]) * rad;
    const h = Math.sin(dlat / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dlon / 2) ** 2;
    return 2 * r * Math.asin(Math.min(1, Math.sqrt(h)));
  }

  function cumulativeDistances(points) {
    const out = new Array(points.length).fill(0);
    for (let i = 1; i < points.length; i++) out[i] = out[i - 1] + haversineM(points[i - 1], points[i]);
    return out;
  }

  function firstJam(points, intervals, minLengthM = 200) {
    if (points.length < 2) return null;
    const cum = cumulativeDistances(points);
    const last = points.length - 1;
    const clampIdx = (i) => Math.max(0, Math.min(i, last));
    const ordered = [...intervals].sort((x, y) => x.start - y.start);
    let i = 0;
    while (i < ordered.length) {
      const iv = ordered[i];
      if (iv.speed !== "TRAFFIC_JAM") { i++; continue; }
      const start = clampIdx(iv.start);
      let end = clampIdx(iv.end);
      let j = i + 1;
      while (j < ordered.length && ordered[j].speed === "TRAFFIC_JAM" && ordered[j].start <= end) {
        end = Math.max(end, clampIdx(ordered[j].end));
        j++;
      }
      const length = cum[end] - cum[start];
      if (length >= minLengthM) {
        return { distanceToStartM: cum[start], lengthM: length, startPoint: points[start], endPoint: points[end] };
      }
      i = j;
    }
    return null;
  }

  // Splits the route into stretches of one speed category, for drawing on the map.
  // Gaps (and a route with no intervals) are SPEED_UNSPECIFIED; touching stretches of one speed merge.
  // Consecutive spans share their joining point, so the drawn line has no gaps.
  function trafficSpans(points, intervals) {
    if (points.length < 2) return [];
    const last = points.length - 1;
    const clampIdx = (i) => Math.max(0, Math.min(i, last));
    const bounds = [];
    const add = (start, end, speed) => {
      const prev = bounds[bounds.length - 1];
      if (prev && prev.speed === speed && prev.end === start) prev.end = end;
      else bounds.push({ start, end, speed });
    };
    let cursor = 0;
    for (const iv of [...(intervals || [])].sort((x, y) => x.start - y.start)) {
      let start = clampIdx(iv.start);
      const end = clampIdx(iv.end);
      if (end <= cursor || end <= start) continue;
      start = Math.max(start, cursor);
      if (start > cursor) add(cursor, start, "SPEED_UNSPECIFIED");
      add(start, end, iv.speed);
      cursor = end;
    }
    if (cursor < last) add(cursor, last, "SPEED_UNSPECIFIED");
    return bounds.map((b) => ({ speed: b.speed, points: points.slice(b.start, b.end + 1) }));
  }

  const DEFAULT_ADVICE = {
    floorBelowLimitMph: 5,
    minChangeMph: 2,
    minCurrentSpeedMph: 20,
    lookaheadM: 5 * METERS_PER_MILE,
  };

  // target = distance to jam / time until clear, clamped by Asutosh's rules:
  // never above the limit, never above current speed, never below limit - 5,
  // never below traffic flow (when known), right lane only "when it's safe".
  function adviseSpeed(distanceToJamM, secondsUntilClear, currentSpeedMps, speedLimitMph, flowSpeedMph, cfg) {
    const c = Object.assign({}, DEFAULT_ADVICE, cfg || {});
    const currentMph = mpsToMph(Math.max(0, currentSpeedMps));
    const none = (reason) => ({ kind: "none", reason });
    const ahead = (reason) => ({ kind: "traffic_ahead", distanceToJamM, reason, laneHint: true });

    if (distanceToJamM <= 0) return none("at or past the jam");
    if (distanceToJamM > c.lookaheadM) return none("jam beyond lookahead");
    if (currentMph < c.minCurrentSpeedMph) return none("driving too slowly for advice");
    if (secondsUntilClear === null || secondsUntilClear === undefined) return ahead("clear time unknown");
    if (secondsUntilClear <= 0) return none("jam expected to have cleared");

    const arrivalS = distanceToJamM / Math.max(currentSpeedMps, 0.1);
    if (arrivalS >= secondsUntilClear) return none("you reach it after it clears at this speed");

    const rawMph = mpsToMph(distanceToJamM / secondsUntilClear);
    const upper = Math.min(speedLimitMph, currentMph);
    let lower = speedLimitMph - c.floorBelowLimitMph;
    if (flowSpeedMph !== null && flowSpeedMph !== undefined) lower = Math.max(lower, flowSpeedMph);
    if (lower > upper) return ahead("already at or below the lowest allowed speed");

    const target = Math.max(lower, Math.min(upper, rawMph));
    let rounded = Math.round(target);
    if (rounded > upper) rounded = Math.floor(upper);
    if (rounded < lower) rounded = Math.ceil(lower);
    if (rounded > upper) return ahead("no whole-mph target fits the rules");
    if (currentMph - rounded < c.minChangeMph) return none("change too small to be worth it");
    return { kind: "ease_off", targetMph: rounded, distanceToJamM, reason: "reach the jam as it clears", laneHint: true };
  }

  // Client-side call budget. Asutosh's caps: 4,000 Pro and 800 Enterprise a month.
  const DEFAULT_LIMITS = {
    monthly: { essentials: 8000, pro: 4000, enterprise: 800 },
    daily: { essentials: 260, pro: 130, enterprise: 26 },
  };

  function utcKeys(date) {
    const iso = date.toISOString();
    return { month: iso.slice(0, 7), day: iso.slice(0, 10) };
  }

  function makeBudget(state, limits) {
    const st = state || {};
    const lim = limits || DEFAULT_LIMITS;
    function used(sku, now) {
      const k = utcKeys(now);
      const m = st.month && st.month.key === k.month ? (st.month.counts[sku] || 0) : 0;
      const d = st.day && st.day.key === k.day ? (st.day.counts[sku] || 0) : 0;
      return { month: m, day: d };
    }
    function canSpend(sku, now, count = 1) {
      const u = used(sku, now);
      return u.month + count <= (lim.monthly[sku] || 0) && u.day + count <= (lim.daily[sku] || 0);
    }
    function record(sku, now, count = 1) {
      const k = utcKeys(now);
      for (const [bucket, key] of [["month", k.month], ["day", k.day]]) {
        if (!st[bucket] || st[bucket].key !== key) st[bucket] = { key, counts: {} };
        st[bucket].counts[sku] = (st[bucket].counts[sku] || 0) + count;
      }
    }
    return { state: st, limits: lim, used, canSpend, record };
  }

  const DEFAULT_MONITOR = {
    watchIntervalS: 120,
    calmIntervalS: 240,
    calmDelayS: 60,
    minDelayS: 180,
    jumpS: 120,
    maxLocatesPerTrip: 2,
    locateCooldownS: 600,
    probeOffsetsS: [300, 600, 900, 1200],
    clearedRatio: 0.2,
    clearedFloorS: 30,
    fasterRouteMinSavingS: 300,
  };

  // provider: { skuFor(op), checkDelay(origin, dest, {alternatives}), locateTraffic(origin, dest),
  //             checkSegment(start, end, offsetS) } -> Promise<{durationS, staticDurationS, points, intervals, alternativeDurationsS}>
  function makeMonitor(provider, budget, destination, cfg, adviceCfg) {
    const c = Object.assign({}, DEFAULT_MONITOR, cfg || {});
    const ac = Object.assign({}, DEFAULT_ADVICE, adviceCfg || {});
    const s = {
      lastCheck: null, lastDelay: null, lowestDelay: null, locatesThisTrip: 0,
      lastLocate: null, jam: null, budgetWarned: false, busy: false,
    };
    const delayOf = (r) => Math.max(0, r.durationS - r.staticDurationS);

    function spend(op, now) {
      const sku = provider.skuFor(op);
      if (!budget.canSpend(sku, now)) return false;
      budget.record(sku, now); // count before the call: a failed call may still bill
      return true;
    }
    function interval() {
      return s.lastDelay !== null && s.lastDelay < c.calmDelayS ? c.calmIntervalS : c.watchIntervalS;
    }
    function isCleared(r) {
      return delayOf(r) <= Math.max(c.clearedFloorS, c.clearedRatio * r.staticDurationS);
    }
    function shouldLocate(delay, now, firstCheck) {
      if (delay < c.minDelayS) return false;
      const jumped = s.lowestDelay !== null && delay - s.lowestDelay >= c.jumpS;
      const startedBad = firstCheck && delay >= c.minDelayS + c.jumpS;
      if (!(jumped || startedBad)) return false;
      if (s.locatesThisTrip >= c.maxLocatesPerTrip) return false;
      if (s.lastLocate !== null && (now - s.lastLocate) / 1000 < c.locateCooldownS) return false;
      return true;
    }

    async function probe(now, events) {
      s.jam.probed = true;
      for (const offset of c.probeOffsetsS) {
        if (!spend("checkSegment", now)) { events.push({ kind: "budget_exhausted", sku: provider.skuFor("checkSegment") }); return; }
        let r;
        try { r = await provider.checkSegment(s.jam.jam.startPoint, s.jam.jam.endPoint, offset); }
        catch (e) { events.push({ kind: "error", op: "checkSegment", message: String(e.message || e) }); return; }
        if (isCleared(r)) { s.jam.clearAt = new Date(now.getTime() + offset * 1000); return; }
      }
    }

    async function locate(inp, events) {
      if (!spend("locateTraffic", inp.now)) { events.push({ kind: "budget_exhausted", sku: provider.skuFor("locateTraffic") }); return; }
      s.locatesThisTrip += 1;
      s.lastLocate = inp.now;
      let r;
      try { r = await provider.locateTraffic(inp.location, destination); }
      catch (e) { events.push({ kind: "error", op: "locateTraffic", message: String(e.message || e) }); return; }
      const jam = firstJam(r.points || [], r.intervals || []);
      if (!jam) { events.push({ kind: "no_jam_found" }); return; }
      s.jam = { jam, odometerAtLocateM: inp.odometerM, clearAt: null, probed: false };
      events.push({ kind: "jam_located", distanceM: jam.distanceToStartM, lengthM: jam.lengthM });
      if (spend("checkDelay", inp.now)) {
        let alt;
        try { alt = await provider.checkDelay(inp.location, destination, { alternatives: true }); }
        catch (e) { events.push({ kind: "error", op: "alternatives", message: String(e.message || e) }); return; }
        const alts = alt.alternativeDurationsS || [];
        if (alts.length) {
          const saving = alt.durationS - Math.min(...alts);
          if (saving >= c.fasterRouteMinSavingS) events.push({ kind: "faster_route", savingS: saving });
        }
      }
    }

    // inp: { now: Date, location: [lat,lng], speedMps, odometerM, speedLimitMph, forceLocate }
    async function tick(inp) {
      const events = [];
      if (s.busy) return events; // never overlap calls
      s.busy = true;
      try {
        const due = s.lastCheck === null || (inp.now - s.lastCheck) / 1000 >= interval();
        if (due) {
          if (spend("checkDelay", inp.now)) {
            s.lastCheck = inp.now;
            let r = null;
            try { r = await provider.checkDelay(inp.location, destination, {}); }
            catch (e) { events.push({ kind: "error", op: "checkDelay", message: String(e.message || e) }); }
            if (r) {
              const delay = delayOf(r);
              const firstCheck = s.lowestDelay === null;
              s.lastDelay = delay;
              s.lowestDelay = s.lowestDelay === null ? delay : Math.min(s.lowestDelay, delay);
              events.push({ kind: "delay", delayS: delay, durationS: r.durationS, staticDurationS: r.staticDurationS });
              if (s.jam && delay < c.calmDelayS) { s.jam = null; events.push({ kind: "jam_cleared" }); }
              else if (!s.jam && shouldLocate(delay, inp.now, firstCheck)) await locate(inp, events);
            }
          } else if (!s.budgetWarned) {
            s.budgetWarned = true;
            events.push({ kind: "budget_exhausted", sku: provider.skuFor("checkDelay") });
          }
        }
        if (inp.forceLocate && !s.jam) await locate(inp, events);
        if (s.jam) {
          const remaining = s.jam.jam.distanceToStartM - (inp.odometerM - s.jam.odometerAtLocateM);
          if (remaining <= 0) { s.jam = null; }
          else {
            if (!s.jam.probed && remaining <= ac.lookaheadM) await probe(inp.now, events);
            const secondsLeft = s.jam.clearAt ? (s.jam.clearAt - inp.now) / 1000 : null;
            const advice = adviseSpeed(remaining, secondsLeft, inp.speedMps, inp.speedLimitMph, null, ac);
            events.push({ kind: "advice", advice, remainingM: remaining, secondsLeft });
          }
        }
      } finally {
        s.busy = false;
      }
      return events;
    }

    return { tick, state: s, config: c };
  }

  const api = {
    MPS_PER_MPH, METERS_PER_MILE, mphToMps, mpsToMph, parseDuration, parseSpeedIntervals,
    decodePolyline, haversineM, cumulativeDistances, firstJam, trafficSpans, adviseSpeed, DEFAULT_ADVICE,
    DEFAULT_LIMITS, makeBudget, DEFAULT_MONITOR, makeMonitor,
  };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  root.TrafficCore = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
