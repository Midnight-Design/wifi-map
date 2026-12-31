// What a USB Wi-Fi adapter heard while walking. No DOM, so it runs under node --test.

const mid = v => v.sort((a, b) => a - b)[v.length >> 1];
const apart = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);

/** Two receivers never agree exactly. Where the Mac and the adapter heard the same network at nearly the same place and time,
 *  the usual difference on that band is taken off the adapter's readings. `fit` marks readings on a band where that was
 *  possible. Only within one walk, so it has to happen before walks are joined. */
export function match(s) {
  if (!s.heard?.length || s.matched) return s;
  const mac = new Map(), diff = {}, used = {}, add = (n, p, t) => { const k = n.bssid.toLowerCase() + n.band; if (!mac.has(k)) mac.set(k, []); mac.get(k).push({ p, t, rssi: n.rssi }); };
  for (const t of s.stops) if (t.t != null) for (const n of t.nets) if (n.bssid) add(n, t.p, t.t);
  for (const q of s.live) if (q.p && q.rssi != null && q.bssid) add(q, q.p, q.t);
  // One comparison per adapter reading, with the nearest Mac reading in time.
  for (const h of s.heard) {
    if (!h.p || h.device) continue; let near = null;
    for (const m of mac.get(h.bssid.toLowerCase() + h.band) ?? []) if (Math.abs(m.t - h.t) < (near ? Math.abs(near.t - h.t) : 20) && apart(m.p, h.p) < 1) near = m;
    if (near) { (diff[h.band] ??= []).push(near.rssi - h.rssi); (used[h.band] ??= new Set()).add(near); }
  }
  const off = Object.fromEntries(Object.entries(diff).filter(([b, d]) => d.length >= 5 && used[b].size >= 3).map(([b, d]) => [b, mid(d)])), rest = Object.values(off).length ? mid(Object.values(off)) : 0;
  return { ...s, matched: Object.keys(off), heard: s.heard.map(h => ({ ...h, fit: h.band in off, rssi: h.rssi + (off[h.band] ?? rest) })) };
}

/** Network readings grouped by round over the channels, each like a scan spot except that every network has its own place. */
export function sweeps(heard) {
  const out = []; let now = null;
  for (const h of [...heard].filter(h => h.p && !h.device).sort((a, b) => a.t - b.t || a.sweep - b.sweep)) {
    // A round ends before the next begins, but its networks may be sorted among the next one's by a moment.
    const at = out.slice(-2).find(o => o.sweep === h.sweep && h.t - o.t < (h.sweep == null ? 3 : 30)) ?? null;
    if (at) now = at; else out.push(now = { t: h.t, sweep: h.sweep, nets: new Map() });
    now.nets.set(h.bssid + h.band, h);
  }
  return out.map(({ t, nets }) => { const l = [...nets.values()]; return { t, nets: l, p: [0, 1, 2].map(i => l.reduce((a, n) => a + n.p[i], 0) / l.length) }; });
}

/** The user's devices, each with every reading of it. One with several addresses shows up more than once. */
export function devices(heard, names = {}) {
  const all = new Map();
  for (const h of heard) if (h.device && h.p) { if (!all.has(h.device)) all.set(h.device, []); all.get(h.device).push(h); }
  return [...all].map(([key, at]) => {
    const levels = at.map(h => h.rssi).sort((a, b) => a - b), top = at.reduce((a, b) => a.rssi > b.rssi ? a : b);
    return { key, name: names[key] || `Device ${key.slice(-5)}`, named: !!names[key], at, top, bands: [...new Set(at.map(h => h.band))].sort(),
      // Always close by, wherever the user went: a watch, or the phone in their hand.
      carried: at.length > 20 && levels[at.length / 10 | 0] > -58 };
  }).filter(d => d.at.length > 2).sort((a, b) => b.named - a.named || b.top.rssi - a.top.rssi);
}

/** Where something that transmits probably is, from how loud it was in different places. Signal falls with the logarithm
 *  of distance; how fast, and how loud it starts, differs per house and band, so both are fitted.
 *  Returns null when the readings do not settle it. `within` is how many metres off it may well be, and `level` whether
 *  its height is known well enough to name a floor. */
export function locate(readings, reach = 8) {
  const cells = new Map();
  for (const { p, rssi, band } of readings) {
    const k = [band, ...p.map(v => Math.round(v / .8))].join(), c = cells.get(k) ?? { p: [0, 0, 0], v: 0, n: 0, band };
    for (let i = 0; i < 3; i++) c.p[i] += p[i]; c.v += rssi; c.n++; cells.set(k, c);
  }
  let pts = [...cells.values()].map(c => ({ p: c.p.map(v => v / c.n), v: c.v / c.n, band: c.band }));
  if (pts.length > 160) { const step = pts.length / 160; pts = Array.from({ length: 160 }, (_, i) => pts[Math.floor(i * step)]); }
  const levels = pts.map(q => q.v); if (pts.length < 8 || Math.max(...levels) - Math.min(...levels) < 10) return null;
  const lo = [0, 1, 2].map(i => Math.min(...pts.map(q => q.p[i]))), hi = [0, 1, 2].map(i => Math.max(...pts.map(q => q.p[i])));
  const bands = [...new Set(pts.map(q => q.band))], of = pts.map(q => bands.indexOf(q.band)), found = [], N = pts.length, B = bands.length;
  const xs = pts.map(q => q.p[0]), ys = pts.map(q => q.p[1]), zs = pts.map(q => q.p[2]), n = new Float64Array(B), sv = new Float64Array(B), sl = new Float64Array(B), vv = new Float64Array(B), vl = new Float64Array(B), ll = new Float64Array(B);
  for (let x = lo[0] - reach; x <= hi[0] + reach; x += .75) for (let z = lo[2] - reach; z <= hi[2] + reach; z += .75) for (let y = lo[1] - 1; y <= hi[1] + 1.2; y += 1) {
    // A straight-line fit of loudness against log distance, with one slope for all bands and a start for each.
    n.fill(0); sv.fill(0); sl.fill(0); vv.fill(0); vl.fill(0); ll.fill(0);
    for (let i = 0; i < N; i++) {
      const dx = xs[i] - x, dy = ys[i] - y, dz = zs[i] - z, l = 5 * Math.log10(Math.max(.49, dx * dx + dy * dy + dz * dz)), v = levels[i], b = of[i];
      n[b]++; sv[b] += v; sl[b] += l; vv[b] += v * v; vl[b] += v * l; ll[b] += l * l;
    }
    let VV = 0, VL = 0, LL = 0;
    for (let b = 0; b < B; b++) { VV += vv[b] - sv[b] * sv[b] / n[b]; VL += vl[b] - sv[b] * sl[b] / n[b]; LL += ll[b] - sl[b] * sl[b] / n[b]; }
    const slope = Math.min(4, Math.max(2, LL > 1e-9 ? -VL / LL : 2)), best = Math.max(0, VV + 2 * slope * VL + slope * slope * LL);
    found.push({ p: [x, y, z], err: Math.sqrt(best / pts.length) });
  }
  const top = found.reduce((a, b) => a.err < b.err ? a : b); if (top.err > 9) return null;
  // Every place that explains the readings nearly as well could be the real one.
  const near = found.filter(f => f.err < top.err * 1.08 + .1), p = [0, 1, 2].map(i => near.reduce((a, f) => a + f.p[i], 0) / near.length);
  const within = Math.max(2, Math.sqrt(near.reduce((a, f) => a + (f.p[0] - p[0]) ** 2 + (f.p[2] - p[2]) ** 2, 0) / near.length) * 1.5);
  // Heard from one height only, above and below look the same.
  const ups = near.map(f => f.p[1]);
  return within > 7 ? null : { p, within, level: hi[1] - lo[1] > 1.5 && Math.max(...ups) - Math.min(...ups) < 2.4 };
}

/** How much of the time a network's channel is in use, as its access point says, in percent. */
export function busy(sweeps, bssid, band) {
  const v = sweeps.flatMap(s => s.nets.filter(n => n.bssid === bssid && n.band === band && n.busy != null).map(n => n.busy));
  return v.length ? mid(v) : null;
}
