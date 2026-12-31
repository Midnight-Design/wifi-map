// Lines up the floors of a scan. No DOM or three.js, so it runs under node --test.
//
// The phone drifts a little on the stairs, so everything after them comes out turned as one piece. One real
// house came out 0.7 degrees off on one day and 3.5 on the next. Walls on two floors nearly always run the
// same two ways, which gives the turn. The saved scan stays as it is: only the drawing is corrected.
import { storeys, levelOf, segment } from './field.js';

const DEG = Math.PI / 180;
const MOST = 10 * DEG, LEAST = 0.3 * DEG;   // beyond this the house may really be built that way, and below it nobody can see it
const SLIDE = 0.5;                          // the most a floor is moved, in metres
const CLEAR = 0.8;                          // how much of the walls must run the two main ways

const spin = ({ th, x, z, dx, dz }, [a, b]) => {
  const c = Math.cos(th), s = Math.sin(th), u = a - x, v = b - z; return [x + u * c - v * s + dx, z + u * s + v * c + dz];
};
const length = w => Math.hypot(w.b[0] - w.a[0], w.b[1] - w.a[1]);

/** An angle as its smallest equal within a quarter turn. */
const fold = t => t - Math.PI / 2 * Math.round(t / (Math.PI / 2));
const slope = w => Math.atan2(w.b[1] - w.a[1], w.b[0] - w.a[0]);
/** The direction most walls run in, where a quarter turn counts as the same, and how much of them do, from 0 to 1. */
function grain(walls) {
  const all = walls.reduce((s, w) => s + length(w), 0); let use = walls, th = 0;
  // Slanted walls are left out after the first round. Even a short one would turn a straight floor by a degree.
  for (let round = 0; round < 3; round++) {
    let a = 0, b = 0; for (const w of use) { const l = length(w), t = 4 * slope(w); a += l * Math.cos(t); b += l * Math.sin(t); }
    th = Math.atan2(b, a) / 4; use = walls.filter(w => Math.abs(fold(slope(w) - th)) < 6 * DEG);
  }
  return { th, clear: all ? use.reduce((s, w) => s + length(w), 0) / all : 0 };
}
/** Walls as distances from a line along `th` or across it, with the stretch they cover. */
function rails(walls, th) {
  const c = Math.cos(th), s = Math.sin(th), out = [[], []];
  for (const w of walls) {
    const [p, q] = [w.a, w.b].map(([x, z]) => [x * c + z * s, z * c - x * s]), l = length(w); if (l < 0.8) continue;
    for (const k of [0, 1]) if (Math.abs(p[k] - q[k]) < 0.1 * l) out[k].push({ at: (p[k] + q[k]) / 2, from: Math.min(p[1 - k], q[1 - k]), to: Math.max(p[1 - k], q[1 - k]) });
  }
  return out;
}
/** Metres of wall that stand above a wall when the upper ones move by `by`. */
const stacked = (low, high, by) => high.reduce((sum, h) => sum + Math.max(0, ...low.map(l => (Math.min(l.to, h.to) - Math.max(l.from, h.from)) * Math.max(0, 1 - Math.abs(h.at + by - l.at) / 0.12))), 0);
/** The small move that puts the most wall above wall. None, unless it is clearly better than staying. */
function slide(low, high) {
  const stay = stacked(low, high, 0); let best = 0, top = stay;
  for (let n = -Math.round(SLIDE / 0.02); n <= SLIDE / 0.02; n++) { const by = n * 0.02, v = stacked(low, high, by) - 2 * Math.abs(by); if (v > top + 1e-9) { top = v; best = by; } }
  return top > Math.max(2, stay * 1.25) ? best : 0;
}

/** Where the user finished one of these two floors before going to the other, during the scan itself: up to there the
 *  phone was right. Later walks climb the stairs too, but say nothing about how the scan drifted.
 *  `stop` is the last scan taken standing still, `live` the last reading on the way to the stairs. */
function left(house, surveys, levels, n) {
  const scan = surveys.filter(s => s.date <= house.scanned).sort((a, b) => a.date - b.date)[0]; if (!scan) return {};
  const last = list => {
    const at = list.filter(q => q.p).map(q => ({ p: q.p, l: levelOf(levels, q.p[1]) })).filter(q => q.l === n || q.l === n - 1), k = at.findIndex(q => q.l !== at[0].l);
    return k > 0 ? [at[k - 1].p[0], at[k - 1].p[2]] : null;
  };
  return { stop: last(scan.stops), live: last(scan.live) };
}

/** How each floor has to turn and move to stand on the one below. Null where nothing is to be done. */
export function plan(house, surveys = []) {
  const levels = storeys(house), turns = [null];
  let low = levels[0].walls, below = grain(low);
  levels.slice(1).forEach((l, i) => {
    const under = turns[i], had = under?.th ?? 0, g = grain(l.walls), drift = fold(below.th - g.th - had), th = had + drift;   // from one floor to the next
    // Left as it is, a floor keeps its place on the one below, which may have moved.
    let t = under;
    if (low.length > 3 && l.walls.length > 3 && below.clear > CLEAR && g.clear > CLEAR && Math.abs(drift) < MOST && Math.abs(drift) >= LEAST) {
      const { stop, live } = left(house, surveys, levels, i + 1), st = [levels[i], l].flatMap(l => l.furniture).find(o => o.kind === 'stairs');
      const mean = k => l.walls.reduce((s, w) => s + (w.a[k] + w.b[k]) / 2, 0) / l.walls.length;
      // The stop was the better one in a real house. Far from the stairs it would shift the whole floor, so then it does not count.
      const from = stop && (!live || Math.abs(drift) * Math.hypot(stop[0] - live[0], stop[1] - live[1]) < SLIDE) ? stop : null;
      const at = from ?? live ?? (st ? [st.m[12], st.m[14]] : [mean(0), mean(1)]), to = under ? spin(under, at) : at;
      t = { th, x: at[0], z: at[1], dx: to[0] - at[0], dz: to[1] - at[1] };
      // Without a stop to trust the turn is around a guess, so let the walls settle the rest.
      if (!from) {
        const turned = l.walls.map(w => ({ a: spin(t, w.a), b: spin(t, w.b) })), A = rails(low, below.th), B = rails(turned, below.th);
        const u = slide(A[0], B[0]), v = slide(A[1], B[1]), c = Math.cos(below.th), s = Math.sin(below.th); t.dx += u * c - v * s; t.dz += u * s + v * c;
      }
    }
    turns.push(t);
    low = t ? l.walls.map(w => ({ a: spin(t, w.a), b: spin(t, w.b) })) : l.walls; below = grain(low);
  });
  return { levels, turns, any: turns.some(Boolean) };
}

/** Moves a place with its floor. `lift` finds the floor of things that lie exactly on it. */
export const move = (p, [x, y, z], lift = 0) => { const t = p.turns[levelOf(p.levels, y + lift)]; if (!t) return [x, y, z]; const [a, b] = spin(t, [x, z]); return [a, y, b]; };
/** The way back, for places that are saved with the scan. */
export const back = (p, [x, y, z], lift = 0) => {
  const t = p.turns[levelOf(p.levels, y + lift)]; if (!t) return [x, y, z];
  const [a, b] = spin({ th: -t.th, x: t.x, z: t.z, dx: 0, dz: 0 }, [x - t.dx, z - t.dz]); return [a, y, b];
};

/** The same scan and walks with the floors lined up. */
export function lined(d, p) {
  const at = (q, lift) => move(p, q, lift);
  // Walls go by the lowest one of each floor, as in storeys(). A wall that starts below its floor would stay behind otherwise.
  const lowest = p.levels.map(l => Math.min(...l.walls.map(w => w.y0))), wall = s => lowest.findLastIndex(y => segment(s).y0 >= y);
  const turn = (m, n) => {
    const t = p.turns[n]; if (!t) return m;
    const c = Math.cos(t.th), s = Math.sin(t.th), o = [...m];
    for (const i of [0, 4, 8]) { o[i] = m[i] * c - m[i + 2] * s; o[i + 2] = m[i] * s + m[i + 2] * c; }
    [o[12], o[14]] = spin(t, [m[12], m[14]]); return o;
  };
  const put = q => q.p ? { ...q, p: at(q.p) } : q, h = d.house;
  return {
    ...d,
    house: {
      ...h, floors: h.floors.map(f => ({ ...f, pts: f.pts.map(q => at(q, f.pts[0][1] - q[1] + 0.5)) })), rooms: h.rooms.map(r => ({ ...r, p: at(r.p, 0.3) })),
      surfaces: h.surfaces.map(s => ({ ...s, m: turn(s.m, s.kind === 'wall' ? wall(s) : levelOf(p.levels, s.m[13])) })), furniture: h.furniture.map(o => ({ ...o, m: turn(o.m, levelOf(p.levels, o.m[13] + 0.3)) })),
      ...(h.names && { names: h.names.map(n => ({ ...n, p: at(n.p, 0.3) })) }),
    },
    surveys: d.surveys.map(s => ({ ...s, live: s.live.map(put), stops: s.stops.map(put), aps: s.aps.map(put), path: s.path.map(q => at(q)), ...(s.heard && { heard: s.heard.map(put) }) })),
  };
}
