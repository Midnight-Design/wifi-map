import { test } from 'node:test';
import assert from 'node:assert/strict';
import { storeys, wallsBetween, estimate, grid, bounds } from '../field.js';
import { trend } from '../trend.js';
import { demoHouse } from '../demo.js';

const levels = storeys(demoHouse), l = levels[0], b = bounds(levels), at = [3, 3];
const signal = (x, z, from) => -40 - 28 * Math.log10(Math.max(1, Math.hypot(x - from[0], z - from[1], 1.5))) - 5 * wallsBetween(l, ...from, x, z);
const walk = from => { const out = []; for (let x = b.x0 + .5; x < b.x1; x += .7) for (let z = b.z0 + .5; z < b.z1; z += .7) out.push({ x, z, v: signal(x, z, from) }); return out; };

test('a gap in the readings is filled by how signal fades, not by the plain average', () => {
  const all = walk(at), mid = all[all.length >> 1], seen = all.filter(p => Math.hypot(p.x - mid.x, p.z - mid.z) > 2.5);
  const holes = all.filter(p => Math.hypot(p.x - mid.x, p.z - mid.z) < 1.5), t = trend(l, seen); assert.ok(t);
  const rest = Object.assign(seen.map(p => ({ ...p, v: p.v - t(p.x, p.z) })), { trend: t });
  const miss = pts => Math.sqrt(holes.reduce((s, p) => s + (estimate(l, pts, p.x, p.z).v - p.v) ** 2, 0) / holes.length);
  assert.ok(miss(rest) < .7 * miss(seen), `${miss(rest)} against ${miss(seen)}`);
});

test('readings that do not fade from one place are left to the plain average', () => {
  let s = 7; const rnd = () => (s = s * 16807 % 2147483647) / 2147483647;
  assert.equal(trend(l, walk(at).map(p => ({ ...p, v: -60 + 12 * rnd() }))), null); assert.equal(trend(l, walk(at).slice(0, 12)), null);
});

test('it never goes far past what was measured, and ignores broken readings', () => {
  let s = 3; const rnd = () => (s = s * 16807 % 2147483647) / 2147483647;
  const room = Array.from({ length: 60 }, (_, i) => ({ x: b.x0 + 1 + i % 6 * .5, z: b.z0 + 1 + (i / 6 | 0) * .4 })).map(p => ({ ...p, v: -45 - 8 * (p.x - b.x0 - 1) + 2 * rnd() }));
  const top = Math.max(...room.map(p => p.v)), low = Math.min(...room.map(p => p.v)), g = grid(l, room, b, trend);
  for (const v of g.v) if (v === v) assert.ok(v < top + 6.1 && v > low - 6.1, `${v}`);
  for (const i of [0, 1, 2]) for (const v of [NaN, Infinity]) assert.equal(trend(l, walk(at).map((p, k) => k === i ? { ...p, v } : p)), null);
  // Every reading counts for the limits, also one that the fit itself leaves out.
  assert.equal(trend(l, walk(at).map((p, k) => k === 2 ? { ...p, v: -20 } : p)).hi, -14);
  const many = [...walk(at), ...walk(at)]; for (const i of [0, 1, 2]) assert.equal(trend(l, many.map((p, k) => k === i ? { ...p, x: 500 } : p)), null);
});

test('the grid and a single place agree, and what was measured stays', () => {
  const pts = walk(at), g = grid(l, pts, b, trend), k = 30 * g.nx + 30; assert.ok(g.pts.trend);
  assert.ok(Math.abs(g.v[k] - estimate(l, g.pts, b.x0 + 30.5 * .15, b.z0 + 30.5 * .15).v) < 1e-3);
  for (const p of pts.slice(0, 40)) assert.ok(Math.abs(estimate(l, g.pts, p.x, p.z).v - p.v) < 5);
});
