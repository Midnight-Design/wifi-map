import test from 'node:test';
import assert from 'node:assert/strict';
import { demoHouse } from '../demo.js';
import { segment } from '../field.js';
import { plan, lined, move, back } from '../align.js';

const DEG = Math.PI / 180, UP = 2.8;
const pt = (deg, dx, dz) => ([x, y, z]) => { if (y < 2.6) return [x, y, z]; const c = Math.cos(deg * DEG), s = Math.sin(deg * DEG), u = x - 5.8, v = z - 7; return [5.8 + u * c - v * s + dx, y, 7 + u * s + v * c + dz]; };
/** The example house as a phone would save it after drifting on the stairs, which are at 5.8, 7. */
function drifted(deg, dx = 0, dz = 0) {
  const f = pt(deg, dx, dz), c = Math.cos(deg * DEG), s = Math.sin(deg * DEG), h = structuredClone(demoHouse);
  for (const o of [...h.surfaces, ...h.furniture]) if (o.m[13] > 2.6) {
    const m = o.m, p = f([m[12], m[13], m[14]]); for (const i of [0, 8]) [m[i], m[i + 2]] = [m[i] * c - m[i + 2] * s, m[i] * s + m[i + 2] * c]; m[12] = p[0]; m[14] = p[2];
  }
  for (const l of h.floors) l.pts = l.pts.map(q => f([q[0], q[1] + .5, q[2]])).map(q => [q[0], q[1] - .5, q[2]]);
  for (const r of h.rooms) { const q = f([r.p[0], r.p[1] + .3, r.p[2]]); r.p = [q[0], r.p[1], q[2]]; }
  return { house: h, f };
}
const worst = (a, b) => Math.max(...a.surfaces.map((s, i) => { const p = segment(s), q = segment(b.surfaces[i]); return Math.max(Math.hypot(p.a[0] - q.a[0], p.a[1] - q.a[1]), Math.hypot(p.b[0] - q.b[0], p.b[1] - q.b[1])); }));
const walk = p => ({ id: 'w', live: [{ p, rssi: -50 }, { p: null }], stops: [{ p, nets: [] }], aps: [{ p }], path: [p], heard: [{ p }] });

test('a floor that drifted is put back', () => {
  for (const [deg, dx, dz] of [[-3.5, 0, 0], [1, 0, 0], [6, 0, 0], [3.5, 0.2, -0.24]]) {
    const { house } = drifted(deg, dx, dz), before = worst(house, demoHouse), d = lined({ house, surveys: [] }, plan(house));
    assert.ok(worst(d.house, demoHouse) < 0.05, `${deg}: ${before} -> ${worst(d.house, demoHouse)}`);
    assert.ok(Math.abs(plan(d.house).turns[1]?.th ?? 0) < 0.3 * DEG);
  }
});
test('the floor turns around where the scan left the floor below, not where a later walk did', () => {
  const { house } = drifted(3.5); house.scanned = 100;
  const stop = (x, y, z) => ({ p: [x, y, z], nets: [] }), s = (date, stops) => ({ id: String(date), date, live: [], stops, aps: [], path: [] });
  const surveys = [s(200, [stop(1, 1.4, 1), stop(9, UP + 1.4, 1)]), s(50, [stop(2, 1.4, 2), stop(5.8, 1.4, 7), stop(6, UP + 1.4, 3), stop(3, 1.4, 3)])], p = plan(house, surveys);
  assert.deepEqual([p.turns[1].x, p.turns[1].z, p.turns[1].dx, p.turns[1].dz], [5.8, 7, 0, 0]);
  assert.ok(worst(lined({ house, surveys }, p).house, demoHouse) < 1e-6);
  // Upstairs first: the same place, seen from the other side.
  assert.equal(plan(house, [s(50, [stop(6, UP + 1.4, 3), stop(5, UP + 1.4, 6), stop(2, 1.4, 2)])]).turns[1].x, 5);
  assert.notEqual(plan(house, [surveys[0]]).turns[1].x, 1);
});
test('a last stop far from the stairs does not shift the floor', () => {
  const { house } = drifted(6); house.scanned = 100;
  const at = (x, y, z) => ({ p: [x, y, z], nets: [] }), s = { id: 's', date: 50, aps: [], path: [], stops: [at(-2, 1.4, 5), at(6, UP + 1.4, 3)], live: [at(-2, 1.4, 5), at(5.8, 1.4, 7), at(6, UP + 1.4, 3)] };
  assert.ok(worst(lined({ house, surveys: [s] }, plan(house, [s])).house, demoHouse) < 0.05);
  s.stops[0] = at(5, 1.4, 6); assert.deepEqual([plan(house, [s]).turns[1].x, plan(house, [s]).turns[1].z], [5, 6]);
});
test('a floor above one with unclear walls is not turned against the floor below that', () => {
  const { house } = drifted(8), h = structuredClone(house), mid = house.surfaces.filter(s => s.m[13] > 2.6);
  for (const w of mid) h.surfaces.push({ ...w, m: w.m.map((v, i) => i === 13 ? v + UP : v) });
  let n = 0; for (const w of h.surfaces) if (w.m[13] > 2.6 && w.m[13] < 2 * UP && n++ % 2) { const c = Math.cos(25 * DEG), s = Math.sin(25 * DEG), m = w.m; for (const i of [0, 8]) [m[i], m[i + 2]] = [m[i] * c - m[i + 2] * s, m[i] * s + m[i + 2] * c]; }
  assert.equal(plan(h).levels.length, 3); assert.equal(plan(h).any, false);
});
test('walls and floors that start below their storey still turn with it', () => {
  const { house } = drifted(4), n = house.surfaces.findIndex(s => s.kind === 'wall' && s.m[13] > 2.6), low = house.surfaces[n] = { ...house.surfaces[n], m: [...house.surfaces[n].m] };
  low.m[13] -= 1.2 / 2; low.h += 1.2;
  const flat = house.floors.find(f => f.pts[0][1] > 2.6); flat.pts[1][1] -= 1;
  const p = plan(house), d = lined({ house, surveys: [] }, p).house, is = (a, b) => assert.ok(Math.abs(a - b) < 1e-9);
  const q = move(p, [low.m[12], UP + 1, low.m[14]]); is(d.surfaces[n].m[12], q[0]); is(d.surfaces[n].m[14], q[2]);
  const v = move(p, [flat.pts[1][0], UP + 1, flat.pts[1][2]]), w = d.floors[house.floors.indexOf(flat)].pts[1]; is(w[0], v[0]); is(w[2], v[2]);
  assert.notEqual(d.surfaces[n].m[12], low.m[12]);
});
test('the stairs from the floor below count before the ones going further up', () => {
  const { house } = drifted(3.5), st = house.furniture.find(o => o.kind === 'stairs'), up = { ...st, m: [...st.m] }; up.m[12] = 1; up.m[13] += UP; house.furniture.unshift(up);
  assert.equal(plan(house).turns[1].x, st.m[12]);
});
test('a third floor goes along with the second', () => {
  const { house } = drifted(3.5), top = { ...structuredClone(house) }, up = o => ({ ...o, m: o.m.map((v, i) => i === 13 ? v + UP : v) });
  top.surfaces = [...house.surfaces, ...house.surfaces.filter(s => s.m[13] > 2.6).map(up)];
  const [, a, b] = plan(top).turns; assert.deepEqual(a, b);
});
test('every flight of stairs may add its own drift', () => {
  const { house } = drifted(6), turn = pt(6, 0, 0), h = structuredClone(house), c = Math.cos(6 * DEG), s = Math.sin(6 * DEG);
  for (const w of house.surfaces.filter(s => s.m[13] > 2.6)) {
    const m = [...w.m], q = turn([m[12], m[13], m[14]]); for (const i of [0, 8]) [m[i], m[i + 2]] = [m[i] * c - m[i + 2] * s, m[i] * s + m[i + 2] * c];
    [m[12], m[14]] = [q[0], q[2]]; m[13] += UP; h.surfaces.push({ ...w, m });
  }
  const [, a, b] = plan(h).turns; assert.ok(Math.abs(a.th + 6 * DEG) < 1e-6 && Math.abs(b.th + 12 * DEG) < 1e-6);
});
test('a slanted wall does not turn a straight floor', () => {
  const h = structuredClone(demoHouse), c = Math.cos(22.5 * DEG), s = Math.sin(22.5 * DEG);
  h.surfaces.push({ kind: 'wall', w: 4, h: 2.5, m: [c, 0, s, 0, 0, 1, 0, 0, -s, 0, c, 0, 6, UP + 1.25, 6, 1] }); assert.equal(plan(h).any, false);
});
test('a house that is straight stays exactly as it is', () => {
  assert.equal(plan(demoHouse).any, false);
  assert.equal(plan(drifted(0.1).house).any, false);
});
test('a floor turned far on purpose stays', () => { assert.equal(plan(drifted(30).house).any, false); });
test('one floor, and an empty house, are left alone', () => {
  assert.equal(plan({ ...demoHouse, surfaces: demoHouse.surfaces.filter(s => s.m[13] < 2.6) }).any, false);
  assert.equal(plan({ surfaces: [], floors: [], furniture: [], rooms: [] }).any, false);
});
test('readings move with the rooms, and the ones downstairs stay', () => {
  const { house } = drifted(3.5), p = plan(house), up = [10, UP + 1.4, 4], down = [10, 1.4, 4];
  const [a, b] = lined({ house, surveys: [walk(up), walk(down)] }, p).surveys, to = move(p, up);
  assert.notDeepEqual(to, up);
  for (const q of [a.live[0].p, a.stops[0].p, a.aps[0].p, a.path[0], a.heard[0].p]) assert.deepEqual(q, to);
  assert.equal(a.live[1].p, null);
  assert.deepEqual(b.path[0], down);
});
test('a room name typed on the turned map is saved where the scan has the room', () => {
  const { house } = drifted(-4), p = plan(house), r = house.rooms.at(-1).p;
  back(p, move(p, r, .3), .3).forEach((v, k) => assert.ok(Math.abs(v - r[k]) < 1e-9));
});
test('the saved scan is not changed', () => {
  const { house } = drifted(3), copy = structuredClone(house); lined({ house, surveys: [walk([1, 5, 1])] }, plan(house)); assert.deepEqual(house, copy);
});
