import { match } from './heard.js';

const middle = b => b?.toLowerCase().split(':').slice(2, 5).join(':');   // the same for every radio in one box

/** Places where the device moved to another band or access point, with what it cost.
 *  Takes one walk's readings in the order they were recorded. */
export function roams(live) {
  const out = []; let a = null;
  for (const b of live) {
    if (!b.band) continue;   // lag only, nothing about the link
    const was = a; a = b;
    if (!was || b.t - was.t > 10 || b.t < was.t || !b.p) continue;
    const known = was.bssid && b.bssid, other = known ? middle(was.bssid) !== middle(b.bssid) : was.band === b.band && was.ch !== b.ch;
    if (!other && was.band === b.band) continue;
    out.push({ p: b.p, kind: other ? 'ap' : 'band', sure: !!known || !other, from: side(was), to: side(b),
      lost: live.reduce((n, q) => q.t > was.t && q.t <= b.t + 2 ? n + (q.lost ?? 0) : n, 0) });
  }
  return out;
}
const side = q => ({ band: q.band, ch: q.ch, rssi: q.rssi, bssid: q.bssid });

/** Times of different walks overlap, so each gets its own stretch. */
function joined(list) {
  const with_ = list.filter(s => s.heard?.length); if (!with_.length) return {};
  return { heard: with_.flatMap((s, i) => s.heard.map(h => ({ ...h, t: h.t + i * 1e10 }))), matched: [...new Set(with_.flatMap(s => s.matched))] };
}
/** Every walk of a house as one, so each band can be walked separately. */
export const combine = list => ({
  id: 'all', name: 'All walks together', house: list[0].house, ownNames: [...new Set(list.flatMap(s => s.ownNames))],
  live: list.flatMap(s => s.live), ...joined(list.map(match)), stops: list.flatMap(s => s.stops), path: list.flatMap(s => s.path),
  aps: list.find(s => s.aps.length)?.aps ?? [], roams: list.flatMap(s => roams(s.live)),
});
