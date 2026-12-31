// How a signal fades through the house. No DOM or three.js, so it runs under node --test.
import { wallsBetween, estimate } from './field.js';

const FADE = 2.5, WALL = 4;        // where the fit starts from: loss per tenfold distance / 10, and dB per wall
const SHARE = 0.75;                // how much of the fit is trusted; the readings nearby decide the rest
const MOST = { n: [1, 5], w: [0, 15] };   // what homes can do; outside this it is noise that was fitted
const BEYOND = 6;                  // dB past the strongest and weakest reading that a filled gap may go
const LATTICE = .5;

const far = (s, p) => -10 * Math.log10(Math.max(1, Math.hypot(p.x - s.x, p.z - s.z, s.y)));
const walls = (level, s, p) => Math.hypot(p.x - s.x, p.z - s.z) > .3 ? -wallsBetween(level, s.x, s.z, p.x, p.z) : 0;
/** Walls towards a place, counted once per half metre and blended in between. That is quick, and it softens the edges
 *  of the shadows walls cast. */
function shade(level, s) {
  const known = new Map(), at = (i, j) => { const k = i * 4096 + j; let v = known.get(k); if (v === undefined) known.set(k, v = walls(level, s, { x: i * LATTICE, z: j * LATTICE })); return v; };
  return ({ x, z }) => {
    const i = Math.floor(x / LATTICE), j = Math.floor(z / LATTICE), u = x / LATTICE - i, v = z / LATTICE - j;
    return (1 - v) * ((1 - u) * at(i, j) + u * at(i + 1, j)) + v * ((1 - u) * at(i, j + 1) + u * at(i + 1, j + 1));
  };
}

const within = (v, [lo, hi]) => Math.min(hi, Math.max(lo, v));
/** The sums least squares needs, over some of the readings. */
function sums(A, B, pts, use) {
  let k = 0, a = 0, b = 0, y = 0, aa = 0, bb = 0, ab = 0, ay = 0, by = 0, yy = 0;
  for (const i of use) {
    const p = A[i], q = B[i], r = pts[i].v - FADE * p - WALL * q;
    k++; a += p; b += q; y += r; aa += p * p; bb += q * q; ab += p * q; ay += p * r; by += q * r; yy += r * r;
  }
  return [k, a, b, y, aa, bb, ab, ay, by, yy];
}
/** Least squares for v = c + n * a + w * b, pulled slightly towards ordinary walls and distances, and kept within MOST. */
function solve([k, a, b, y, aa, bb, ab, ay, by, yy]) {
  aa += 1 - a * a / k; bb += 1 - b * b / k; ab -= a * b / k; ay -= a * y / k; by -= b * y / k; yy -= y * y / k;
  const ns = MOST.n.map(v => v - FADE), ws = MOST.w.map(v => v - WALL), err = (n, w) => yy - 2 * n * ay - 2 * w * by + n * n * aa + w * w * bb + 2 * n * w * ab;
  const d = aa * bb - ab * ab; let n = (ay * bb - by * ab) / d, w = (by * aa - ay * ab) / d;
  if (n < ns[0] || n > ns[1] || w < ws[0] || w > ws[1]) {
    // The best allowed pair is then on an edge, and on each edge it takes one division.
    let best = Infinity; const edge = (p, q) => { const e = err(p, q); if (e < best) { best = e; n = p; w = q; } };
    for (const p of ns) edge(p, within((by - p * ab) / bb, ws)); for (const q of ws) edge(within((ay - q * ab) / aa, ns), q);
  }
  return { err: err(n, w), n: n + FADE, w: w + WALL, c: (y - n * a - w * b) / k };
}

/** Fits one transmitter, distance and walls to the readings on a floor, as a function of a place. Null when that does
 *  not describe them: it has to predict readings it was not shown better than the plain average between readings does. */
export function trend(level, all) {
  if (all.length < 30) return null;
  const least = k => all.reduce((m, p) => Math.min(m, p[k]), Infinity), most = k => all.reduce((m, p) => Math.max(m, p[k]), -Infinity), lo = least('v') - BEYOND, hi = most('v') + BEYOND;
  if (!(most('x') - least('x') < 100 && most('z') - least('z') < 100 && Number.isFinite(hi - lo))) return null;   // a stray reading far outside the house
  const step = Math.max(1, all.length / 150), pts = Array.from({ length: Math.floor(all.length / step) }, (_, i) => all[Math.floor(i * step)]);
  const every = pts.map((_, i) => i), xs = pts.map(p => p.x), zs = pts.map(p => p.z), tried = [];
  const attempt = (x, z) => {
    if (tried.some(s => s.x === x && s.z === z)) return;
    const B = pts.map(p => walls(level, { x, z }, p)); for (const y of [1, 3]) { const A = pts.map(p => far({ x, y, z }, p)); const all = sums(A, B, pts, every); tried.push({ x, y, z, A, B, all, ...solve(all) }); }
  };
  const x0 = Math.min(...xs) - 3, x1 = Math.max(...xs) + 3, z0 = Math.min(...zs) - 3, z1 = Math.max(...zs) + 3;
  const apart = Math.max(2, Math.sqrt((x1 - x0) * (z1 - z0) / 100));   // about a hundred places, however large the house
  for (let x = x0; x <= x1; x += apart) for (let z = z0; z <= z1; z += apart) attempt(x, z);
  const coarse = tried.slice();
  for (const s of tried.sort((a, b) => a.err - b.err).slice(0, 4)) for (const i of [-1, 0, 1]) for (const j of [-1, 0, 1]) attempt(s.x + i * apart / 2, s.z + j * apart / 2);
  // The test: hide everything within two metres of a reading, then predict it both ways. The places tried here were
  // chosen without looking at any reading's strength, so nothing hidden can help.
  let plain = 0, fitted = 0, n = 0;
  for (let t = 0; t < pts.length; t += Math.ceil(pts.length / 40)) {
    const p = pts[t], use = every.filter(i => Math.hypot(pts[i].x - p.x, pts[i].z - p.z) > 2); if (use.length < 12) continue;
    const hid = every.filter(i => !use.includes(i)), known = use.map(i => pts[i]), was = estimate(level, known, p.x, p.z); if (!was) continue;
    let s, f; for (const k of coarse) { const out = sums(k.A, k.B, pts, hid), g = solve(k.all.map((v, i) => v - out[i])); if (!f || g.err < f.err) { f = g; s = k; } }
    const m = i => SHARE * (f.n * s.A[i] + f.w * s.B[i]), now = estimate(level, use.map(i => ({ x: pts[i].x, z: pts[i].z, v: pts[i].v - m(i) })), p.x, p.z);
    plain += (was.v - p.v) ** 2; fitted += (now.v + m(t) - p.v) ** 2; n++;
  }
  if (n < 10 || !(fitted < .9 * plain)) return null;
  const s = tried.reduce((a, b) => a.err <= b.err ? a : b), dim = shade(level, s), B = pts.map(dim), f = solve(sums(s.A, B, pts, every));
  const fit = (x, z) => SHARE * (f.n * far(s, { x, z }) + f.w * dim({ x, z }));
  return Object.assign(fit, { lo, hi });
}
