// Channel overlap and interference. No DOM, so it runs under node --test.
import { match, sweeps } from './heard.js';

const mW = dbm => 10 ** (dbm / 10);
export const dBm = mw => mw > 0 ? 10 * Math.log10(mw) : -Infinity;
const FLOOR = -95;   // roughly the noise floor; quieter than this does not matter

/** Frequency range in MHz that a network occupies. Wide channels sit in fixed blocks. */
export function span({ band, ch, width = 20 }) {
  if (band === '2.4') { const c = ch === 14 ? 2484 : 2407 + 5 * ch; return [c - 10, c + (width > 20 ? 30 : 10)]; }
  const base = band === '6' ? 5950 : 5000;
  const first = band === '6' ? 1 : ch >= 149 ? 149 : ch >= 100 ? 100 : 36;
  const step = width / 5;
  const start = first + Math.floor((ch - first) / step) * step;
  const lo = base + 5 * start - 10;
  return [lo, lo + width];
}

const overlap = (a, b) => Math.max(0, Math.min(a[1], b[1]) - Math.max(a[0], b[0]));

// Multi-link access points also change the second byte, so only the middle three are compared.
const middle = b => b?.toLowerCase().split(':').slice(2, 5).join(':');

/** Extra networks an access point broadcasts differ only in the first or last
 *  byte of the address, so they are ours even under another name. */
export function splitOwn(nets, names) {
  if (nets[0]?.mine != null) return { own: nets.filter(n => n.mine), others: nets.filter(n => !n.mine) };
  const mine = new Set(nets.filter(n => n.ssid && names.includes(n.ssid))), boxes = new Set([...mine].map(n => middle(n.bssid)).filter(Boolean));
  const own = [], others = [];
  for (const n of nets) (mine.has(n) || boxes.has(middle(n.bssid)) ? own : others).push(n);
  return { own, others };
}

const boxOf = n => middle(n.bssid) ?? `name:${n.ssid ?? ''}`;
export const HIDDEN = '';   // stands for every network that does not broadcast a name

/** Marks each network with its access point and whether it is ours. Done once,
 *  before filtering, so switching our main name off cannot turn our own guest
 *  network into a neighbour. */
export function tag(raw) {
  const survey = match(raw), swept = sweeps(survey.heard ?? []);
  const all = [...survey.stops, ...swept].flatMap(s => s.nets), mine = new Set(splitOwn(all, survey.ownNames).own.map(boxOf));
  const names = new Map(all.map(n => [n.bssid, n.ssid ?? HIDDEN]));
  const via = q => q.bssid ? { box: middle(q.bssid), name: names.get(q.bssid) } : {};
  const marked = nets => nets.map(n => ({ ...n, box: boxOf(n), mine: mine.has(boxOf(n)) || survey.ownNames.includes(n.ssid) }));
  return {
    ...survey, live: survey.live.map(q => ({ ...q, ...via(q) })),
    stops: survey.stops.map(s => ({ ...s, ...via(s), nets: marked(s.nets) })), sweeps: swept.map(s => ({ ...s, sweep: true, nets: marked(s.nets) })),
  };
}

/** Everything that can be switched off, ours first, then strongest first. */
export function sources(tagged) {
  const boxes = new Map(), names = new Map();
  for (const s of [...tagged.stops, ...tagged.sweeps]) for (const n of s.nets) {
    for (const [map, key] of [[boxes, n.box], [names, n.ssid ?? HIDDEN]]) {
      const e = map.get(key) ?? { key, mine: false, rssi: -Infinity, bands: new Set(), names: new Set(), at: null };
      e.mine ||= n.mine; e.bands.add(n.band); if (n.ssid) e.names.add(n.ssid);
      if (n.rssi > e.rssi) { e.rssi = n.rssi; e.at = s.p; }
      map.set(key, e);
    }
  }
  const order = m => [...m.values()].sort((a, b) => b.mine - a.mine || b.rssi - a.rssi);
  return { boxes: order(boxes), names: order(names) };
}

/** The survey as if the switched-off sources had not been there. Lag and speed
 *  readings go too when they were taken through a switched-off access point. */
export function without(tagged, off) {
  const on = n => !off.boxes.has(n.box) && !off.names.has(n.ssid ?? HIDDEN), link = q => !off.boxes.has(q.box) && !off.names.has(q.name);
  return {
    ...tagged, live: tagged.live.filter(link),
    stops: tagged.stops.map(s => ({ ...s, down: link(s) ? s.down : null, nets: s.nets.filter(on) })),
    sweeps: tagged.sweeps.map(s => ({ ...s, nets: s.nets.filter(on) })),
  };
}

/** Neighbour power landing inside `target`'s channel, in dBm. */
export function interference(target, others) {
  const t = span(target);
  let p = 0;
  for (const o of others) {
    if (o.band !== target.band) continue;
    const s = span(o);
    p += mW(o.rssi) * overlap(t, s) / (s[1] - s[0]);
  }
  return Math.max(FLOOR, dBm(p));
}

const CHOICES = {
  '2.4': () => [1, 6, 11],
  '5': w => w >= 160 ? [36, 100] : w === 80 ? [36, 52, 100, 116, 132, 149] : w === 40 ? [36, 44, 52, 60, 100, 108, 116, 124, 132, 140, 149, 157]
    : [36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144, 149, 153, 157, 161, 165],
  '6': w => Array.from({ length: Math.floor(59 * 20 / w) }, (_, i) => 1 + i * w / 5),
};
/** Channels shared with radar: an access point may be forced off them. US rules. */
export const isRadar = (band, ch, width = 20) => {
  if (band !== '5') return false;
  const [a, b] = span({ band, ch, width });
  return a < 5730 && b > 5250;
};

/** Every channel choice for a band, quietest first, averaged over the places scanned. */
export function rank(band, width, stops, names) {
  const w = band === '2.4' ? 20 : width;
  return CHOICES[band](w).map(ch => {
    const levels = stops.map(s => interference({ band, ch, width: w }, splitOwn(s.nets, names).others));
    return { ch, width: w, radar: isRadar(band, ch, w), level: levels.reduce((a, b) => a + b, 0) / (levels.length || 1) };
  }).sort((a, b) => a.level - b.level || a.radar - b.radar || a.ch - b.ch);
}

/** Moving is only worth it for a clear gain, and radar channels are never the first pick. */
export function advise(band, current, stops, names) {
  const list = rank(band, current.width, stops, names);
  const c = span({ band, ch: current.ch, width: list[0].width });
  const now = list.find(r => overlap(span({ band, ...r }), c) > 0)
    ?? { level: interference({ ...current, band }, stops.flatMap(s => splitOwn(s.nets, names).others)) };
  const best = list.find(r => !r.radar) ?? list[0];
  return { list, now, best, move: now.level - best.level >= 6 };
}
