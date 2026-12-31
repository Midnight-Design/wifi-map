// House geometry and interpolation. No DOM or three.js, so it runs under node --test.

export const CELL = 0.15;          // map resolution, metres
const REACH = 4;                   // a sample says nothing beyond this distance
const BLUR = [0.35, 1.7];          // smoothing where readings are dense, and where they are sparse
const WALL_COST = 1.5;             // a wall counts as this much extra distance

/** Ends of a surface's base line, its bottom and its top, from the RoomPlan transform. */
export function segment(s) {
  const [ax, , az] = s.m, [cx, cy, cz] = s.m.slice(12, 15);
  return {
    kind: s.kind, a: [cx - ax * s.w / 2, cz - az * s.w / 2], b: [cx + ax * s.w / 2, cz + az * s.w / 2],
    y0: cy - s.h / 2, y1: cy + s.h / 2,
  };
}

/** Splits the house into storeys by wall-base height. RoomPlan's own story
 *  numbers restart if a floor is scanned separately, so height is safer. */
export function storeys(house) {
  const segs = house.surfaces.map(segment);
  const walls = segs.filter(s => s.kind === 'wall').sort((a, b) => a.y0 - b.y0);
  const levels = [];
  for (const w of walls) {
    const l = levels.at(-1);
    if (l && w.y0 - l.ref < 1.5) l.walls.push(w); else levels.push({ ref: w.y0, walls: [w] });
  }
  const mid = v => v.sort((a, b) => a - b)[v.length >> 1];
  const out = levels.map(l => ({ y: mid(l.walls.map(w => w.y0)), top: mid(l.walls.map(w => w.y1)), walls: l.walls, gaps: [], floors: [], rooms: [], furniture: [] }));
  if (!out.length) out.push({ y: 0, top: 2.5, walls: [], gaps: [], floors: [], rooms: [], furniture: [] });
  const put = (y, key, v) => out[levelOf(out, y)][key].push(v);
  for (const s of segs) if (s.kind !== 'wall') put((s.y0 + s.y1) / 2, 'gaps', s);
  for (const f of house.floors) if (f.pts.length > 2) put(f.pts[0][1] + 0.5, 'floors', f.pts.map(p => [p[0], p[2]]));
  for (const r of house.rooms) put(r.p[1] + 0.3, 'rooms', { name: r.name, x: r.p[0], z: r.p[2], p: r.p });
  for (const o of house.furniture) put(o.m[13] + 0.3, 'furniture', o);
  // RoomPlan mistakes some bedrooms for living rooms. A bed close by, and no sofa closer, settles it.
  for (const l of out) for (const r of l.rooms) {
    const to = kind => Math.min(...l.furniture.filter(o => o.kind === kind).map(o => Math.hypot(o.m[12] - r.x, o.m[14] - r.z)));
    if (r.name === 'Living room' && to('bed') < 3 && to('bed') < to('sofa')) r.name = 'Bedroom';
  }
  // Names the user typed win over any guess.
  for (const n of house.names ?? []) {
    const l = out[levelOf(out, n.p[1] + 0.3)], r = l.rooms.map(r => ({ r, d: Math.hypot(r.x - n.p[0], r.z - n.p[2]) })).sort((a, b) => a.d - b.d)[0];
    if (r && r.d < 0.5) r.r.name = n.name;
  }
  return out;
}

export function levelOf(levels, y) {
  let i = 0;
  levels.forEach((l, n) => { if (y >= l.y - 0.2) i = n; });
  return i;
}

export function inside(poly, x, z) {
  let c = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, zi] = poly[i], [xj, zj] = poly[j];
    if ((zi > z) !== (zj > z) && x < (xj - xi) * (z - zi) / (zj - zi) + xi) c = !c;
  }
  return c;
}

/** Lines as plain numbers, four each, because the fit in trend.js asks for a great many of these. */
const flat = new WeakMap();
const four = l => Float64Array.from(l.flatMap(s => [...s.a, ...s.b]));
function crossed(l, px, pz, qx, qz, enough) {
  let n = 0;
  for (let i = 0; i < l.length && n < enough; i += 4) {
    const ax = l[i], az = l[i + 1], bx = l[i + 2], bz = l[i + 3], ux = bx - ax, uz = bz - az;
    if ((ux * (pz - az) - uz * (px - ax)) * (ux * (qz - az) - uz * (qx - ax)) >= 0) continue;
    const dx = qx - px, dz = qz - pz; if ((dx * (az - pz) - dz * (ax - px)) * (dx * (bz - pz) - dz * (bx - px)) < 0) n++;
  }
  return n;
}
/** A way through anywhere along the line means that none of the walls count. */
export function wallsBetween(level, px, pz, qx, qz) {
  let f = flat.get(level); if (!f) flat.set(level, f = { walls: four(level.walls), ways: four(level.gaps.filter(g => g.kind !== 'window')) });
  const n = crossed(f.walls, px, pz, qx, qz, Infinity); return n && crossed(f.ways, px, pz, qx, qz, 1) ? 0 : n;
}

export function bounds(levels, extra = []) {
  const xs = [], zs = [];
  for (const l of levels) {
    for (const w of l.walls) { xs.push(w.a[0], w.b[0]); zs.push(w.a[1], w.b[1]); }
    for (const f of l.floors) for (const [x, z] of f) { xs.push(x); zs.push(z); }
  }
  for (const p of extra) { xs.push(p[0]); zs.push(p[2]); }
  if (!xs.length) return { x0: -3, x1: 3, z0: -3, z1: 3 };
  return { x0: Math.min(...xs) - 0.3, x1: Math.max(...xs) + 0.3, z0: Math.min(...zs) - 0.3, z1: Math.max(...zs) + 0.3 };
}

/** Averages readings that fall in the same small square, so standing still does not outvote walking. */
export function thin(points, size = 0.3) {
  const bins = new Map();
  for (const p of points) {
    const k = Math.round(p.x / size) * 1e6 + Math.round(p.z / size); let b = bins.get(k);
    if (!b) bins.set(k, b = { x: 0, z: 0, v: 0, n: 0 });
    b.x += p.x; b.z += p.z; b.v += p.v; b.n++;
  }
  return [...bins.values()].map(b => ({ x: b.x / b.n, z: b.z / b.n, v: b.v / b.n }));
}

/** Which side of every wall and door each reading is on, worked out once per set of readings. A line can only
 *  cross a wall when its ends are on opposite sides, which rules out nearly all of them with one multiplication. */
const known = new WeakMap();
function sides(level, pts) {
  let k = known.get(pts); if (k?.level === level) return k;
  const lines = [...level.walls, ...level.gaps.filter(g => g.kind !== 'window')].map(({ a: [ax, az], b: [bx, bz] }) => ({ ax, az, bx, bz, ux: bx - ax, uz: bz - az, z0: Math.min(az, bz), z1: Math.max(az, bz) })), n = lines.length;
  k = { level, lines, walls: level.walls.length, of: new Float64Array(pts.length * n), here: new Float64Array(n) };
  for (let i = 0, o = 0; i < pts.length; i++) for (let j = 0; j < n; j++) { const p = pts[i], s = lines[j]; k.of[o++] = s.ux * (p.z - s.az) - s.uz * (p.x - s.ax); }
  known.set(pts, k); return k;
}
/** Whether the line between two points on opposite sides of a wall passes through it, not beside it. */
const through = (s, px, pz, dx, dz) => (dx * (s.az - pz) - dz * (s.ax - px)) * (dx * (s.bz - pz) - dz * (s.bx - px)) < 0;

/** Value and confidence (0 to 1) at a point, or null where nothing was measured near enough. With `pts.trend`, the
 *  readings are what is left after taking that off, so it is added back. */
export function estimate(level, pts, x, z) {
  const { lines, walls, of, here } = sides(level, pts), n = lines.length;
  for (let j = 0; j < n; j++) { const s = lines[j]; here[j] = s.ux * (z - s.az) - s.uz * (x - s.ax); }
  // The third-nearest reading sets the smoothing, so detail follows how closely you measured.
  const near = []; let a = Infinity, b = Infinity, third = Infinity;
  for (let i = 0, o = 0; i < pts.length; i++, o += n) {
    const p = pts[i], dx = x - p.x, dz = z - p.z; let d = dx * dx + dz * dz;
    if (d > REACH * REACH) continue;
    d = Math.sqrt(d);
    for (let j = 0; j < walls; j++) {
      if (of[o + j] * here[j] >= 0 || !through(lines[j], p.x, p.z, dx, dz)) continue;
      let door = false; for (let g = walls; g < n && !door; g++) door = of[o + g] * here[g] < 0 && through(lines[g], p.x, p.z, dx, dz);
      if (!door && (d += WALL_COST) > REACH) break;
    }
    if (d > REACH) continue;
    near.push(d, p.v);
    if (d < a) { third = b; b = a; a = d; } else if (d < b) { third = b; b = d; } else if (d < third) third = d;
  }
  const s2 = spread(a, third), far = a * a + SKIP * s2; let sw = 0, sv = 0;
  for (let i = 0; i < near.length; i += 2) { const w = weight(near[i], far, s2); sw += w; sv += w * near[i + 1]; }
  return sw ? { v: whole(pts.trend, sv / sw, x, z), c: trust(a) } : null;
}
/** Puts the fit back on what the readings said is left over, without going far past anything measured. */
const whole = (t, v, x, z) => t ? Math.min(t.hi, Math.max(t.lo, v + t(x, z))) : v;
/** Smoothing for the nearest and third-nearest distance, as twice its square. Never much wider than the nearest reading, or a value would leak through a wall. */
function spread(a, third) { const s = Math.min(BLUR[1], Math.max(BLUR[0], Math.min(third * 0.6, Math.max(0.6, a * 0.8)))); return 2 * s * s; }
const SKIP = 23;   // where a reading counts a ten-billionth of the nearest one, the slow part is left out
const weight = (d, far, s2) => (d * d < far ? Math.exp(-d * d / s2) : 0) + 1e-6 / (1 + d);
const trust = a => a < 1 ? 1 : Math.max(0, 1 - (a - 1) / (REACH - 1));

/** Which cells have their middle on the floor. The same for every band, so it is kept with the storey. */
const plans = new WeakMap();
function plan(level, b, nx, nz) {
  let p = plans.get(level); if (p?.b === b) return p.on;
  const on = new Uint8Array(nx * nz);
  for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) on[j * nx + i] = !level.floors.length || level.floors.some(f => inside(f, b.x0 + (i + 0.5) * CELL, b.z0 + (j + 0.5) * CELL)) ? 1 : 0;
  plans.set(level, { b, on }); return on;
}

/** The run of cells along a row that wall `s` hides from a reading, left in `run`. `side` is which side the reading is on. */
const run = { from: 0, to: 0 };
function hidden(s, side, px, pz, z, x0, i0, i1) {
  // Hidden means past the wall's line and between its two ends, seen from the reading: three limits, each k * dx + m > 0.
  const sign = side > 0 ? 1 : -1, dz = z - pz; let lo = -Infinity, hi = Infinity; run.from = 1; run.to = 0;
  for (let e = 0; e < 3; e++) {
    const k = sign * (e === 0 ? s.uz : e === 1 ? pz - s.az : s.bz - pz), m = sign * (e === 0 ? s.uz * (px - s.ax) - s.ux * (z - s.az) : e === 1 ? dz * (s.ax - px) : dz * (px - s.bx));
    if (k > 0) lo = Math.max(lo, -m / k); else if (k < 0) hi = Math.min(hi, -m / k); else if (m <= 0) return;
  }
  let from = Math.max(i0, Math.ceil((px + lo - x0) / CELL - 0.5 - 1e-6)), to = Math.min(i1, Math.floor((px + hi - x0) / CELL - 0.5 + 1e-6));
  // A cell right on a limit could round either way, so `estimate`'s own test settles the ends.
  while (from <= to && !hides(s, side, px, pz, x0 + (from + 0.5) * CELL, z)) from++;
  while (from < to && !hides(s, side, px, pz, x0 + (to + 0.5) * CELL, z)) to--;
  run.from = from; run.to = to;
}
const hides = (s, side, px, pz, x, z) => side * (s.ux * (z - s.az) - s.uz * (x - s.ax)) < 0 && through(s, px, pz, x - px, z - pz);

const DOOR = 1024;   // set after the walls are counted: a way through, so none of them count
/** Distances from one reading to a run of cells, counting the walls between, and each cell's three nearest so far. */
function measure(far, o, i0, i1, x0, px, dz2, hid, a1, a2, a3) {
  for (let i = i0; i <= i1; i++) {
    const dx = x0 + (i + 0.5) * CELL - px, dd = dx * dx + dz2, d = dd > REACH * REACH ? Infinity : Math.sqrt(dd) + (hid[i] < DOOR ? WALL_COST * hid[i] : 0);
    far[o + i] = d; if (d >= a3[i] || d > REACH) continue;
    if (d < a1[i]) { a3[i] = a2[i]; a2[i] = a1[i]; a1[i] = d; } else if (d < a2[i]) { a3[i] = a2[i]; a2[i] = d; } else a3[i] = d;
  }
}
/** Adds one reading to the averages of a run of cells. */
function add(far, o, i0, i1, value, cut, s2, sw, sv) {
  for (let i = i0; i <= i1; i++) { const d = far[o + i]; if (d > REACH) continue; const w = weight(d, cut[i], s2[i]); sw[i] += w; sv[i] += w * value; }
}

/** `estimate` at the middle of every cell. Goes row by row, because along a row the cells a wall hides from a
 *  reading are one unbroken run, so its two ends settle the wall test for all of them. The loops over cells are
 *  small functions of their own: the browser speeds those up almost at once, and this runs only once per walk. */
function sweep(level, pts, b, nx, nz, on, v, c, indoors) {
  const { lines, walls, of } = sides(level, pts), n = lines.length, near = new Float64Array(nx * pts.length), hid = new Uint16Array(nx);
  const [a1, a2, a3, cut, s2, sw, sv] = Array.from({ length: 7 }, () => new Float64Array(nx)), i0 = new Int32Array(pts.length), i1 = new Int32Array(pts.length);
  // Walls too far from a reading to stand between it and anything in reach are left out.
  const close = pts.map((p, q) => { const l = []; for (let w = 0; w < n; w++) if (of[q * n + w] && apart(p, lines[w]) < REACH * REACH) l.push(w); return l; });
  for (let j = 0; j < nz; j++) {
    const z = b.z0 + (j + 0.5) * CELL, row = on.subarray(j * nx, j * nx + nx), first = row.indexOf(1), last = row.lastIndexOf(1); if (first < 0) continue;
    a1.fill(Infinity); a2.fill(Infinity); a3.fill(Infinity); sw.fill(0); sv.fill(0);
    for (let q = 0; q < pts.length; q++) {
      const { x, z: pz } = pts[q], dz = z - pz, half = Math.sqrt(REACH * REACH - dz * dz);   // not a number when out of reach
      i0[q] = Math.max(first, Math.floor((x - half - b.x0) / CELL - 0.5)); i1[q] = half >= 0 ? Math.min(last, Math.ceil((x + half - b.x0) / CELL - 0.5)) : -1;
      if (i0[q] > i1[q] || i1[q] < 0) { i1[q] = -1; continue; }
      let any = false; const z0 = Math.min(z, pz), z1 = Math.max(z, pz);
      for (const w of close[q]) { if (lines[w].z1 < z0 || lines[w].z0 > z1) continue; hidden(lines[w], of[q * n + w], x, pz, z, b.x0, i0[q], i1[q]); for (let i = run.from; i <= run.to; i++) { hid[i] = w < walls ? hid[i] + 1 : DOOR; any = true; } }
      measure(near, q * nx, i0[q], i1[q], b.x0, x, dz * dz, hid, a1, a2, a3);
      if (any) hid.fill(0);
    }
    for (let i = first; i <= last; i++) { s2[i] = spread(a1[i], a3[i]); cut[i] = a1[i] * a1[i] + SKIP * s2[i]; }
    for (let q = 0; q < pts.length; q++) if (i1[q] >= 0) add(near, q * nx, i0[q], i1[q], pts[q].v, cut, s2, sw, sv);
    for (let i = first; i <= last; i++) {
      const k = j * nx + i; if (!on[k] || !level.floors.length && !sw[i]) continue;
      indoors[k] = 1; if (sw[i]) { v[k] = whole(pts.trend, sv[i] / sw[i], b.x0 + (i + 0.5) * CELL, z); c[k] = trust(a1[i]); }
    }
  }
}
/** Distance from a point to a wall, squared. */
function apart(p, s) {
  const t = Math.min(1, Math.max(0, ((p.x - s.ax) * s.ux + (p.z - s.az) * s.uz) / (s.ux * s.ux + s.uz * s.uz) || 0));
  return (s.ax + s.ux * t - p.x) ** 2 + (s.az + s.uz * t - p.z) ** 2;
}

/** Grid over one storey. `v` is NaN where unknown; `in` marks cells that are indoors; `pts` is the thinned readings, for `estimate`.
 *  `fit` may describe how the value changes from place to place, and then the readings only correct it. See trend.js. */
export function grid(level, points, b, fit) {
  const nx = Math.ceil((b.x1 - b.x0) / CELL), nz = Math.ceil((b.z1 - b.z0) / CELL);
  const v = new Float32Array(nx * nz).fill(NaN), c = new Float32Array(nx * nz), indoors = new Uint8Array(nx * nz);
  let pts = thin(points); const t = fit?.(level, pts); if (t) pts = Object.assign(pts.map(p => ({ ...p, v: p.v - t(p.x, p.z) })), { trend: t });
  sweep(level, pts, b, nx, nz, plan(level, b, nx, nz), v, c, indoors);
  // Carry the values two cells past the walls, so the picture can be trimmed to the exact outline.
  for (let ring = 0; ring < 2; ring++) {
    const was = indoors.slice();
    for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
      const k = j * nx + i; if (was[k]) continue;
      let sv = 0, sc = 0, n = 0, near = false;
      for (let b = Math.max(0, j - 1); b <= Math.min(nz - 1, j + 1); b++) for (let a = Math.max(0, i - 1); a <= Math.min(nx - 1, i + 1); a++) {
        const q = b * nx + a; if (!was[q]) continue; near = true; if (!Number.isNaN(v[q])) { sv += v[q]; sc += c[q]; n++; }
      }
      if (near) indoors[k] = 2; if (n) { v[k] = sv / n; c[k] = sc / n; }
    }
  }
  return { nx, nz, v, c, in: indoors, pts };
}

/** The same grid with softened edges, for drawing. Readings shown as text use the original. */
export function soften(g, r = 2) {
  const { nx, nz } = g, n = 2 * r + 1, v = new Float32Array(g.v.length).fill(NaN), c = new Float32Array(g.c.length);
  const kernel = Float64Array.from({ length: n * n }, (_, k) => Math.exp(-((k % n - r) ** 2 + (Math.floor(k / n) - r) ** 2) / (r * r)));
  for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) if (g.in[j * nx + i]) blur(g, i, j, r, kernel, v, c);
  return { ...g, v, c };
}
function blur({ nx, nz, v, c, in: indoors }, i, j, r, kernel, outV, outC) {
  const a0 = Math.max(0, i - r), a1 = Math.min(nx - 1, i + r), b1 = Math.min(nz - 1, j + r); let sw = 0, sc = 0, vw = 0, sv = 0;
  for (let b = Math.max(0, j - r); b <= b1; b++) for (let a = a0, q = b * nx + a, o = (b - j + r) * (2 * r + 1) + a - i + r; a <= a1; a++, q++, o++) {
    if (!indoors[q]) continue;
    const w = kernel[o], h = v[q]; sw += w;
    if (h === h) { sc += w * c[q]; vw += w; sv += w * h; }
  }
  if (vw) { outV[j * nx + i] = sv / vw; outC[j * nx + i] = sc / sw; }
}
