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

function crosses(px, pz, qx, qz, s) {
  const [ax, az] = s.a, [bx, bz] = s.b;
  const d1 = (bx - ax) * (pz - az) - (bz - az) * (px - ax), d2 = (bx - ax) * (qz - az) - (bz - az) * (qx - ax);
  if (d1 * d2 >= 0) return false;
  const d3 = (qx - px) * (az - pz) - (qz - pz) * (ax - px), d4 = (qx - px) * (bz - pz) - (qz - pz) * (bx - px);
  return d3 * d4 < 0;
}

export function wallsBetween(level, px, pz, qx, qz) {
  let n = 0;
  for (const w of level.walls) {
    if (!crosses(px, pz, qx, qz, w)) continue;
    if (!level.gaps.some(g => g.kind !== 'window' && crosses(px, pz, qx, qz, g))) n++;
  }
  return n;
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
    const k = Math.round(p.x / size) + ',' + Math.round(p.z / size);
    const b = bins.get(k) ?? { x: 0, z: 0, v: 0, n: 0 };
    b.x += p.x; b.z += p.z; b.v += p.v; b.n++; bins.set(k, b);
  }
  return [...bins.values()].map(b => ({ x: b.x / b.n, z: b.z / b.n, v: b.v / b.n }));
}

/** Which side of every wall and door each reading is on, worked out once per set of readings. A line can only
 *  cross a wall when its ends are on opposite sides, which rules out nearly all of them with one multiplication. */
const known = new WeakMap();
function sides(level, pts) {
  let k = known.get(pts); if (k?.level === level) return k;
  const lines = [...level.walls, ...level.gaps.filter(g => g.kind !== 'window')].map(({ a: [ax, az], b: [bx, bz] }) => ({ ax, az, bx, bz, ux: bx - ax, uz: bz - az })), n = lines.length;
  k = { level, lines, walls: level.walls.length, of: new Float64Array(pts.length * n), here: new Float64Array(n) };
  pts.forEach((p, i) => lines.forEach((s, j) => { k.of[i * n + j] = s.ux * (p.z - s.az) - s.uz * (p.x - s.ax); }));
  known.set(pts, k); return k;
}
/** Whether the line between two points on opposite sides of a wall passes through it, not beside it. */
const through = (s, px, pz, dx, dz) => (dx * (s.az - pz) - dz * (s.ax - px)) * (dx * (s.bz - pz) - dz * (s.bx - px)) < 0;

/** Value and confidence (0 to 1) at a point, or null where nothing was measured near enough. */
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
  // Never much wider than the nearest reading, or a value would leak through a wall.
  const sigma = Math.min(BLUR[1], Math.max(BLUR[0], Math.min(third * 0.6, Math.max(0.6, a * 0.8)))), best = a;
  let sw = 0, sv = 0;
  for (let i = 0; i < near.length; i += 2) {
    const d = near[i], w = Math.exp(-d * d / (2 * sigma * sigma)) + 1e-6 / (1 + d);
    sw += w; sv += w * near[i + 1];
  }
  return sw ? { v: sv / sw, c: best < 1 ? 1 : Math.max(0, 1 - (best - 1) / (REACH - 1)) } : null;
}

/** Grid over one storey. `v` is NaN where unknown; `in` marks cells that are indoors. */
export function grid(level, points, b) {
  const nx = Math.ceil((b.x1 - b.x0) / CELL), nz = Math.ceil((b.z1 - b.z0) / CELL);
  const v = new Float32Array(nx * nz).fill(NaN), c = new Float32Array(nx * nz), indoors = new Uint8Array(nx * nz);
  const pts = thin(points);
  for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
    const x = b.x0 + (i + 0.5) * CELL, z = b.z0 + (j + 0.5) * CELL, k = j * nx + i;
    if (level.floors.length && !level.floors.some(f => inside(f, x, z))) continue;
    const e = estimate(level, pts, x, z);
    if (!level.floors.length && !e) continue;
    indoors[k] = 1;
    if (e) { v[k] = e.v; c[k] = e.c; }
  }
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
  return { nx, nz, v, c, in: indoors };
}

/** The same grid with softened edges, for drawing. Readings shown as text use the original. */
export function soften(g, r = 2) {
  const v = new Float32Array(g.v.length).fill(NaN), c = new Float32Array(g.c.length);
  for (let j = 0; j < g.nz; j++) for (let i = 0; i < g.nx; i++) {
    const k = j * g.nx + i; if (!g.in[k]) continue;
    let sw = 0, sc = 0, vw = 0, sv = 0;
    for (let b = Math.max(0, j - r); b <= Math.min(g.nz - 1, j + r); b++) for (let a = Math.max(0, i - r); a <= Math.min(g.nx - 1, i + r); a++) {
      const q = b * g.nx + a; if (!g.in[q]) continue;
      const w = Math.exp(-((a - i) ** 2 + (b - j) ** 2) / (r * r)); sw += w;
      if (!Number.isNaN(g.v[q])) { sc += w * g.c[q]; vw += w; sv += w * g.v[q]; }
    }
    if (vw) { v[k] = sv / vw; c[k] = sc / sw; }
  }
  return { ...g, v, c };
}
