import test from 'node:test';
import assert from 'node:assert/strict';
import { along, itself, match, sweeps, devices, locate, busy } from '../heard.js';
import { tag, without, sources } from '../channels.js';
import { combine } from '../roam.js';
import { demoData, DEVICES } from '../demo.js';

const walk = () => demoData().surveys[0];

test('the adapter is matched to the Mac, band by band', () => {
  const w = walk(), m = match(w);
  assert.deepEqual([...m.matched].sort(), ['2.4', '5']);   // this adapter has no 6 GHz
  const h = w.heard.findIndex(h => h.ssid && h.band === '5'); assert.ok(Math.abs(m.heard[h].rssi - w.heard[h].rssi - 4) <= 1);
  assert.equal(match(m), m, 'a second time changes nothing'); assert.ok(m.heard[h].fit);
});

test('with too little to compare, a band is not used for our own signal', () => {
  const w = walk(); assert.deepEqual(match({ ...w, stops: [], live: [] }).matched, []);
});

test('a sweep keeps the place each network was heard at', () => {
  const at = (t, x, bssid) => ({ t, sweep: t > 5 ? 2 : 1, p: [x, 1, 0], bssid, band: '5', ch: 36, rssi: -50 });
  const s = sweeps([at(10, 5, 'b'), at(1, 1, 'a'), at(0, 0, 'b'), { ...at(1, 9, 'x'), device: 'd' }]);
  assert.equal(s.length, 2); assert.equal(s[0].nets.length, 2); assert.equal(s[0].p[0], .5); assert.equal(s[1].nets[0].p[0], 5);
});

test('devices are found within about their stated distance, on the right floor', () => {
  const found = devices(tag(walk()).heard, demoData().devices); assert.equal(found.length, 3);
  for (const d of DEVICES) {
    const g = locate(found.find(f => f.key === d.id).at); assert.ok(g, `${d.name} was not placed`);
    const off = Math.hypot(g.p[0] - d.p[0], g.p[2] - d.p[2]);
    assert.ok(off <= g.within + .5, `${d.name} is ${off.toFixed(1)} m off, said ${g.within.toFixed(1)}`);
    assert.equal(g.p[1] > 2.3, d.p[1] > 2.3, `${d.name} is on the wrong floor`);
  }
});

test('nothing is placed from readings that do not settle it', () => {
  const line = Array.from({ length: 30 }, (_, i) => ({ p: [i * .8, 1, 0], rssi: -60 - i % 2, band: '5' }));
  assert.equal(locate(line), null); assert.equal(locate([]), null);
});

test('no floor is named for something heard from one height only', () => {
  const at = [5, 4, 3], pts = Array.from({ length: 100 }, (_, i) => [i % 10, 1, i / 10 | 0]);
  const g = locate(pts.map(p => ({ p, band: '5', rssi: -40 - 30 * Math.log10(Math.hypot(p[0] - at[0], p[1] - at[1], p[2] - at[2])) }))); assert.ok(g); assert.equal(g.level, false);
});

test('something carried along is recognised', () => {
  const at = (device, rssi, n, step = 1) => Array.from({ length: n }, (_, i) => ({ t: i, p: [i * step, 1, 0], device, bssid: 'b', band: '5', ch: 36, rssi: typeof rssi === 'number' ? rssi - i % 9 : rssi(i) }));
  const long = at('w', -35, 40), short = [...at('w', -35, 5, .1), ...at('tv', -60, 9), ...at('desk', -35, 30, .05), ...at('near', i => -25 - 4 * i, 9)];
  assert.deepEqual([...along(long)], [['w', true]]); assert.deepEqual([...along(short)], [['tv', false], ['near', false]]);   // the rest cannot be told
  assert.equal(devices(walk().heard).some(d => d.carried), false);
  const all = devices(short, {}, { near: ['w', 'tv'], say: { desk: true } }), of = k => all.find(d => d.key === k);
  assert.deepEqual(['w', 'tv', 'desk', 'near'].map(k => of(k).carried), [true, false, true, false]);
  assert.equal(devices(long, {}, { say: { w: false }, mac: 'w' })[0].name, 'Device w');
});

test('the Mac is told from the phone by the network it is on', () => {
  const live = Array.from({ length: 60 }, (_, t) => ({ t, p: [t, 1, 0], rssi: -50, bssid: t < 30 ? 'AA' : 'BB', band: t < 30 ? '5' : '6' }));
  const heard = (device, to) => Array.from({ length: to / 3 }, (_, i) => ({ t: i * 3, p: [i, 1, 0], device, bssid: 'aa', band: '5', ch: 36, rssi: -35 }));
  const s = { live, heard: [...heard('mac', 30), ...heard('phone', 60)] };
  assert.equal(itself(s, ['mac', 'phone']), 'mac'); assert.equal(devices(s.heard, {}, { mac: 'mac', near: ['mac'] }).find(d => d.key === 'mac').name, 'This Mac, probably');
  assert.equal(itself({ live: live.slice(0, 30), heard: [...heard('mac', 30), ...heard('phone', 30)] }, ['mac', 'phone']), null);   // both fit
  assert.equal(itself(s, ['mac']), null); assert.equal(itself(s, ['mac', 'elsewhere']), null); assert.equal(itself({ live: [], heard: s.heard }, ['mac', 'phone']), null);
});

test('switching a network off removes it from the adapter readings too', () => {
  const t = tag(walk()), key = sources(t).boxes.find(b => b.names.has('Neighbor A')).key, w = without(t, { boxes: new Set([key]), names: new Set() });
  assert.ok(t.sweeps.some(s => s.nets.some(n => n.box === key))); assert.ok(!w.sweeps.some(s => s.nets.some(n => n.box === key)));
});

test('one lucky comparison does not match a band', () => {
  const w = walk(), one = w.heard.find(h => h.ssid && h.band === '5'); assert.deepEqual(match({ ...w, heard: [one] }).matched, []);
});

test('joining with a walk that could not be matched keeps the readings that were', () => {
  const a = walk(), b = { ...walk(), id: 'b', stops: [], live: [] }, all = tag(combine([a, b]));
  assert.ok(all.heard.some(h => h.fit)); assert.ok(all.heard.some(h => !h.fit)); assert.deepEqual([...all.matched].sort(), ['2.4', '5']);
});

test('channel use comes from the access point itself', () => assert.equal(busy(tag(walk()).sweeps, '02:11:22:33:44:54', '2.4'), 41));

test('walks with and without an adapter join, and stay apart in time', () => {
  const a = walk(), b = { ...walk(), id: 'b' }, plain = { ...walk(), id: 'c', heard: undefined };
  const all = tag(combine([a, plain, b])); assert.equal(all.heard.length, a.heard.length * 2); assert.equal(all.sweeps.length, tag(a).sweeps.length * 2);
  assert.deepEqual([...all.matched].sort(), ['2.4', '5']); assert.equal(tag(combine([plain, plain])).sweeps.length, 0);
});
