import test from 'node:test';
import assert from 'node:assert/strict';
import { storeys, levelOf, wallsBetween, estimate, grid, bounds, thin, CELL } from '../field.js';
import { span, splitOwn, interference, rank, advise, isRadar, tag, sources, without } from '../channels.js';
import { mix, hex, LOOK } from '../palettes.js';
import { demoHouse, demoData, truth } from '../demo.js';

const L = storeys(demoHouse);

test('two storeys are found from wall heights, with contents on the right one', () => {
  assert.equal(L.length, 2);
  assert.ok(Math.abs(L[1].y - 2.8) < 1e-6);
  assert.equal(L[0].floors.length, 1); assert.equal(L[1].floors.length, 1);
  assert.equal(L[1].rooms.length, 4);
  assert.equal(levelOf(L, 1.1), 0); assert.equal(levelOf(L, 3.9), 1);
});

test('walls block, doorways do not, windows do', () => {
  assert.equal(wallsBetween(L[0], 6, 1, 8, 1), 1);
  assert.equal(wallsBetween(L[0], 6, 2.5, 8, 2.5), 0);
  assert.equal(wallsBetween(L[0], 3, 1, 3, -1), 1);
});

test('a reading does not leak through a wall', () => {
  const pts = [{ x: 6.5, z: 1, v: -40 }, { x: 8.5, z: 1, v: -80 }];
  assert.ok(estimate(L[0], pts, 7.4, 1).v < -70);
});

test('the map and the cutaway agree in every cell, also where a line just touches the end of a wall', () => {
  let seed = 5; const rnd = n => (seed = seed * 16807 % 2147483647) % n;
  for (const step of [0.25, 0.0371]) for (const l of L) {
    const pts = Array.from({ length: 120 }, () => ({ x: rnd(12 / step) * step, z: rnd(9 / step) * step, v: -40 - rnd(50) })), b = bounds(L), g = grid(l, pts, b); let seen = 0;
    g.in.forEach((on, k) => {
      if (on !== 1) return;
      const e = estimate(l, g.pts, b.x0 + (k % g.nx + 0.5) * CELL, b.z0 + (Math.floor(k / g.nx) + 0.5) * CELL); seen++;
      if (!e) return assert.ok(Number.isNaN(g.v[k]));
      assert.ok(Math.abs(e.v - g.v[k]) < 1e-4 && Math.abs(e.c - g.c[k]) < 1e-6, `cell ${k}: ${g.v[k]} on the map, ${e.v} in the cutaway`);
    });
    assert.ok(seen > 4000);
  }
});

test('a stack of doors in one wall is still a way through', () => {
  const seg = kind => ({ kind, a: [2, 0], b: [2, 4], y0: 0, y1: 2 }), l = { walls: [seg('wall')], gaps: Array.from({ length: 64 }, () => seg('door')), floors: [[[0, 0], [4, 0], [4, 4], [0, 4]]] }, b = bounds([l]), g = grid(l, [{ x: 1, z: 2, v: -50 }], b);
  const i = Math.floor((3 - b.x0) / CELL), j = Math.floor((2 - b.z0) / CELL), e = estimate(l, g.pts, b.x0 + (i + 0.5) * CELL, b.z0 + (j + 0.5) * CELL);
  assert.ok(e.c > 0.5 && Math.abs(g.c[j * g.nx + i] - e.c) < 1e-6);
});

test('far from every reading is unknown', () => {
  assert.equal(estimate(L[0], [{ x: 1, z: 1, v: -40 }], 11, 8), null);
});

test('standing still does not outvote walking', () => {
  assert.equal(thin([...Array(50).fill({ x: 0, z: 0, v: -40 }), { x: 2, z: 0, v: -80 }]).length, 2);
});

test('map recovers the known signal in both storeys', () => {
  const s = demoData().surveys[0], b = bounds(L);
  for (const l of [0, 1]) {
    const pts = s.stops.filter(q => levelOf(L, q.p[1]) === l).map(q => ({ x: q.p[0], z: q.p[2], v: q.nets.find(n => n.ssid === 'Home' && n.band === '2.4').rssi }));
    const g = grid(L[l], pts, b), err = [];
    g.c.forEach((c, k) => {
      if (c < 0.9) return;
      const x = b.x0 + (k % g.nx + .5) * CELL, z = b.z0 + (Math.floor(k / g.nx) + .5) * CELL;
      err.push(Math.abs(g.v[k] - truth(L, '2.4', [x, L[l].y + 1.1, z])));
    });
    err.sort((a, b) => a - b);
    assert.ok(err.length > 500);
    assert.ok(err[err.length >> 1] < 4, `storey ${l} median error ${err[err.length >> 1]}`);
  }
});

test('channel blocks match the standard', () => {
  assert.deepEqual(span({ band: '5', ch: 44, width: 80 }), [5170, 5250]);
  assert.deepEqual(span({ band: '5', ch: 161, width: 80 }), [5735, 5815]);
  assert.deepEqual(span({ band: '6', ch: 37, width: 160 }), [6105, 6265]);
  assert.deepEqual(span({ band: '2.4', ch: 6 }), [2427, 2447]);
});

test('own extra networks are not counted as neighbours', () => {
  const r = splitOwn([{ ssid: 'Home', bssid: '02:11:22:33:44:55' }, { ssid: 'Guest', bssid: '06:11:22:33:44:56' }, { ssid: null, bssid: 'aa:00:00:00:00:01' }], ['Home']);
  assert.equal(r.own.length, 2); assert.equal(r.others.length, 1);
});

test('interference counts only overlapping power in the same band', () => {
  const t = { band: '5', ch: 149, width: 80 };
  assert.ok(Math.abs(interference(t, [{ band: '5', ch: 157, width: 80, rssi: -60 }]) + 60) < 1e-6);
  assert.equal(interference(t, [{ band: '5', ch: 36, width: 80, rssi: -40 }, { band: '6', ch: 149, width: 80, rssi: -40 }]), -95);
});

test('advice moves off a busy channel, avoids radar, and stays put when quiet', () => {
  const { stops, ownNames } = demoData().surveys[0];
  const a = advise('5', { ch: 149, width: 80 }, stops, ownNames);
  assert.equal(a.move, true); assert.equal(a.best.ch, 36);
  assert.equal(advise('6', { ch: 37, width: 160 }, stops, ownNames).move, false);
  assert.ok(isRadar('5', 52, 80)); assert.ok(isRadar('5', 36, 160)); assert.ok(!isRadar('5', 36, 80)); assert.ok(!isRadar('5', 149, 80));
  assert.equal(rank('6', 160, stops, ownNames).length, 7);
});

test('example data puts each band on its own channel', () => {
  for (const n of demoData().surveys[0].stops.flatMap(s => s.nets).filter(n => n.ssid === 'Home')) assert.equal(n.ch, { '2.4': 6, '5': 149, '6': 37 }[n.band]);
});

const net = (ssid, bssid, rssi, band = '5', ch = 149) => ({ ssid, bssid, rssi, band, ch, width: 80 });
const twoAPs = tag({
  ownNames: ['Home'],
  live: [{ p: [0, 1, 0], rssi: -40, bssid: '02:11:22:33:44:55' }, { p: [5, 1, 0], rssi: -50, bssid: '02:11:22:33:99:55' }],
  stops: [{ p: [0, 1, 0], down: 500, bssid: '02:11:22:33:44:55', nets: [net('Home', '02:11:22:33:44:55', -40), net('Home', '02:11:22:33:99:55', -60), net('Guest', '06:11:22:33:44:55', -41), net('Loud', 'aa:00:00:00:01:01', -50), net(null, 'aa:00:00:00:02:01', -70)] }],
});
const off = (boxes = [], names = []) => ({ boxes: new Set(boxes), names: new Set(names) });

test('access points and names are listed separately, ours first', () => {
  const s = sources(twoAPs);
  assert.deepEqual(s.boxes.map(b => b.mine), [true, true, false, false]);
  assert.deepEqual(s.names.map(n => n.key), ['Home', 'Guest', 'Loud', '']);
});

test('an access point that changes two bytes on 6 GHz is still one box', () => {
  const r = splitOwn([{ ssid: 'Home', bssid: '02:ea:0b:11:22:ca' }, { ssid: 'Guest', bssid: '06:cb:0b:11:22:cb' }], ['Home']);
  assert.equal(r.own.length, 2);
});

test('switching off one access point leaves the other with the same name', () => {
  const s = without(twoAPs, off([sources(twoAPs).boxes[0].key]));
  assert.deepEqual(s.stops[0].nets.filter(n => n.mine).map(n => n.rssi), [-60]);
  assert.deepEqual(s.live.map(q => q.rssi), [-50]);
  assert.equal(s.stops[0].down, null);
});

test('switching off our main name does not make our guest network a neighbour', () => {
  const s = without(twoAPs, off([], ['Home']));
  assert.deepEqual(splitOwn(s.stops[0].nets, ['Home']).others.map(n => n.ssid), ['Loud', null]);
  assert.equal(s.live.length, 0);
});

test('switching off a neighbour lowers interference', () => {
  const level = o => interference(net('Home', '', -40), splitOwn(without(twoAPs, o).stops[0].nets, ['Home']).others);
  assert.ok(level(off()) > -51); assert.ok(level(off([], ['Loud'])) < -69);
  assert.equal(level(off([], ['Loud', ''])), -95);
});

test('closer readings show finer detail: a one-metre dead spot is visible only when measured densely', () => {
  const dead = (x, z) => Math.hypot(x - 3, z - 2.5) < 0.5 ? -80 : -50, at = step => {
    const pts = []; for (let x = 1; x <= 5; x += step) for (let z = 1; z <= 4; z += step) pts.push({ x, z, v: dead(x, z) });
    return estimate(L[0], pts, 3, 2.5).v;
  };
  assert.ok(at(0.4) < -68, `dense ${at(0.4)}`); assert.ok(at(1.4) > -60, `sparse ${at(1.4)}`);
});

test('each band has its own colour, pairs have theirs, and all three do too', () => {
  for (const p of Object.values(LOOK.palettes).filter(p => !p.ramp)) {
    const at = (...v) => hex(mix(p, v, -85, -40));
    assert.deepEqual([at(-40, -85, null), at(-90, -30, NaN), at(-85, -85, -40)], p.one);
    assert.deepEqual([at(-40, -40, -85), at(-40, -85, -40), at(-85, -40, -40)], p.two);
    assert.deepEqual([at(-85, -85, -85), at(-40, -40, -40)], [p.none, p.all]);
  }
});

test('thermal shows the strongest band on one scale, whichever band it is', () => {
  const p = LOOK.palettes.thermal, at = (...v) => hex(mix(p, v, -85, -40));
  assert.equal(p.ramp.length, 9);   // paint.js has room for nine
  assert.deepEqual([at(-90, null, NaN), at(-40, -85, null), at(null, -60, -40)], [p.ramp[0], p.ramp[8], p.ramp[8]]);
  assert.equal(at(-85, -62.5, -80), p.ramp[4]); assert.equal(at(-62.5, null, null), p.ramp[4]);
});

test('a bedroom taken for a living room is renamed, and typed names win', () => {
  const bed = { kind: 'bed', size: [1.6, .7, 2], m: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1] };
  const h = structuredClone(demoHouse), r = h.rooms.find(r => r.name === 'Living room'); h.furniture = [];
  const name = () => storeys(h).flatMap(l => l.rooms).find(q => q.p === r.p).name;
  assert.equal(name(), 'Living room');
  bed.m[12] = r.p[0] + 1; bed.m[13] = r.p[1]; bed.m[14] = r.p[2]; h.furniture = [bed]; assert.equal(name(), 'Bedroom');
  h.names = [{ p: r.p, name: 'Den' }]; assert.equal(name(), 'Den');
});
