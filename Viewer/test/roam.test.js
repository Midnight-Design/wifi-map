import test from 'node:test';
import assert from 'node:assert/strict';
import { roams, combine } from '../roam.js';

const q = (t, band, ch, bssid, o = {}) => ({ t, p: [t, 1, 0], band, ch, bssid, rssi: -60, sent: 2, lost: 0, ...o });
const A5 = '02:cb:00:00:01:5a', A6 = '06:cb:00:00:01:5b', B5 = '02:cb:00:00:02:5a';

test('a band change in one box is not a move to another access point', () => {
  const r = roams([q(0, '5', 36, A5), q(1, '6', 37, A6)]);
  assert.deepEqual(r.map(x => [x.kind, x.from.band, x.to.band]), [['band', '5', '6']]);
});
test('a different box is an access point move, even on the same band and channel', () => {
  assert.deepEqual(roams([q(0, '5', 36, A5), q(1, '5', 36, B5)]).map(x => [x.kind, x.sure]), [['ap', true]]);
});
test('without addresses, a new channel on the same band is only probably another access point', () => {
  assert.deepEqual(roams([q(0, '5', 36), q(1, '5', 149)]).map(x => [x.kind, x.sure]), [['ap', false]]);
});
test('one missing address leaves the move unsure', () => {
  assert.deepEqual(roams([q(0, '5', 36, A5), q(1, '5', 149)]).map(x => [x.kind, x.sure]), [['ap', false]]);
});
test('lag-only readings between two signal readings do not hide or invent a move', () => {
  const lag = t => ({ t, p: [t, 1, 0], band: '', ch: 0, lost: 1 });
  const r = roams([q(0, '5', 36, A5), lag(.5), q(1, '6', 37, A6), lag(2), lag(9)]);
  assert.equal(r.length, 1); assert.equal(r[0].lost, 2);
});
test('a long gap or a new sitting is not a move', () => {
  assert.equal(roams([q(0, '5', 36, A5), q(60, '6', 37, A6)]).length, 0);
  assert.equal(roams([q(50, '5', 36, A5), q(1, '6', 37, A6)]).length, 0);
});
test('joining walks adds no move where one ends and the next begins', () => {
  const s = live => ({ house: 'h', ownNames: ['Home'], live, stops: [], path: [], aps: [] });
  const all = combine([s([q(0, '5', 36, A5)]), s([q(1, '6', 37, A6)])]);
  assert.equal(all.live.length, 2); assert.equal(all.roams.length, 0); assert.deepEqual(all.ownNames, ['Home']);
});
