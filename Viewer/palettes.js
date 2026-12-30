// Colours for the three bands, alone and combined. No DOM, so it runs under node --test.

const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
export const hex = c => '#' + c.map(v => Math.round(v).toString(16).padStart(2, '0')).join('');

/** `one` is each band alone, in the order 2.4, 5, 6. `two` is 2.4+5, 2.4+6, 5+6. Pairs are
 *  picked by hand, because averaging two hues gives brown or grey. */
const soft = { name: 'Soft', none: '#222939', all: '#f4f8ff', one: ['#ffd166', '#58b9ff', '#f36a99'], two: ['#68e0cb', '#ffa785', '#bc99ff'] };
// The real frequencies stretched onto visible light: 2.4 GHz at 666 nm, 6 GHz at 450 nm. The middle
// of the 5 GHz band is 75% of the way up, at 489 nm, so it is cyan and close to 6 GHz, as in the air.
const spectrum = { name: 'True spectrum', none: '#12141c', all: '#ffffff', one: ['#ff2d1f', '#00e5f2', '#2b45ff'], two: ['#c8e83a', '#d93cf0', '#1596ff'] };
const plain = { name: 'Red, green, blue', none: '#000000', all: '#ffffff', one: ['#ff0000', '#00ff00', '#0000ff'], two: ['#ffff00', '#ff00ff', '#00ffff'] };
// Ink on paper cannot blend by averaging without going brown. Hue follows the strongest band,
// depth follows strength, and colour drains to dark ink only as all three become equal.
const ink = { name: 'Ink', none: '#edebe6', blend(t) {
  const hi = Math.max(...t), lo = Math.min(...t); if (!hi) return rgb(ink.none);
  let x = 0, y = 0; [70, 200, 292].forEach((h, i) => { x += t[i] ** 3 * Math.cos(h * Math.PI / 180); y += t[i] ** 3 * Math.sin(h * Math.PI / 180); });
  return oklch(0.94 - 0.32 * hi - 0.36 * lo ** 1.2, 0.155 * hi ** 0.85 * (1 - (lo / hi) ** 1.6), Math.atan2(y, x));
} };
function oklch(L, C, h) {
  for (; ; C *= 0.95) {   // drop colour until the screen can show it
    const a = C * Math.cos(h), b = C * Math.sin(h), l = (L + .3963377774 * a + .2158037573 * b) ** 3, m = (L - .1055613458 * a - .0638541728 * b) ** 3, s = (L - .0894841775 * a - 1.291485548 * b) ** 3;
    const c = [4.0767416621 * l - 3.3077115913 * m + .2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - .3413193965 * s, -.0041960863 * l - .7034186147 * m + 1.707614701 * s];
    if (C < .001 || c.every(v => v > -.001 && v < 1.001)) return c.map(v => { v = Math.min(1, Math.max(0, v)); return 255 * (v <= .0031308 ? 12.92 * v : 1.055 * v ** (1 / 2.4) - .055); });
  }
}
Object.assign(ink, { one: [[1, 0, 0], [0, 1, 0], [0, 0, 1]].map(t => hex(ink.blend(t))), two: [[1, 1, 0], [1, 0, 1], [0, 1, 1]].map(t => hex(ink.blend(t))), all: hex(ink.blend([1, 1, 1])) });

// Combined, white is best and a tint shows which band leads. One band alone is drawn in ink.
const water = { name: 'Watercolor', alone: ink, none: '#a39f96', all: '#ffffff', one: ['#f0a028', '#2fb3c2', '#8268ea'], two: ['#86cf72', '#f2808c', '#5a9cf2'] };

/** Two looks. `dark` glows: more signal is lighter. `paper` is ink: more signal is darker. */
export const LOOKS = {
  dark: {
    name: 'Dark', palettes: { soft, spectrum, rgb: plain },
    good: ['#222939', '#24504f', '#2e8377', '#46b8a0', '#8af0d2'], bad: ['#222939', '#563a37', '#97523b', '#da7846', '#ffb784'],
    back: '#101419', slab: '#2b343f', wall: '#c2d0de', wallAt: .055, edge: '#c2d0de', edgeAt: .26, mark: '#ffffff', rim: '#101419', things: '#c2d0de', gap: [[33, 40, 48], [41, 49, 58]], line: 225,
    floors: ['#f4f8ff', '#a9b8c8', '#7f90a3'], grid: '#2a323b', other: '#8d9aa8',
  },
  paper: {
    name: 'Paper', palettes: { water, ink, spectrum: { ...spectrum, none: '#edebe6', all: '#20262e', one: ['#e8321f', '#00a9b8', '#2f48e6'], two: ['#8fae12', '#b52fc9', '#0f7fe0'] }, rgb: plain },
    good: ['#edebe6', '#b4dcd4', '#68b9ac', '#258a80', '#0b5a55'], bad: ['#edebe6', '#f0cfa6', '#e29a55', '#c05f1e', '#7f3208'],
    back: '#f5f4f0', slab: '#d5d1c6', wall: '#8c94a0', wallAt: .07, edge: '#5f6874', edgeAt: .38, mark: '#1e232b', rim: '#ffffff', things: '#8a919c', gap: [[226, 223, 215], [217, 213, 204]], line: 40,
    floors: ['#1e232b', '#6f7986', '#9aa3ae'], grid: '#e2dfd7', other: '#7d8692',
  },
};

// At home all three bands are usually usable, which would wash the map out. The curve
// widens the differences between them; the ends stay put.
const CURVE = 1.8;
const share = (v, lo, hi) => Number.isFinite(v) ? Math.min(1, Math.max(0, (v - lo) / (hi - lo))) : 0;

const parsed = new WeakMap();   // hex colours as numbers, because this runs for every pixel
/** One colour for three signals. One strong band gives its own colour, two give the pair's, three give `all`. */
export function mix(p, v, lo, hi, out = [0, 0, 0]) {
  if (p.blend) { const c = p.blend(v.map(x => share(x, lo, hi))); for (let n = 0; n < 3; n++) out[n] = c[n]; return out; }
  let c = parsed.get(p); if (!c) parsed.set(p, c = { none: rgb(p.none), all: rgb(p.all), one: p.one.map(rgb), two: p.two.map(rgb) });
  const a = share(v[0], lo, hi) ** CURVE, b = share(v[1], lo, hi) ** CURVE, d = share(v[2], lo, hi) ** CURVE;
  // The strongest band, and the weakest, which names the pair left over.
  const i = a >= b && a >= d ? 0 : b >= d ? 1 : 2, k = d <= a && d <= b && i !== 2 ? 2 : b <= a && i !== 1 ? 1 : 0;
  const top = i === 0 ? a : i === 1 ? b : d, low = k === 0 ? a : k === 1 ? b : d, mid = a + b + d - top - low;
  for (let n = 0; n < 3; n++) out[n] = (1 - top) * c.none[n] + (top - mid) * c.one[i][n] + (mid - low) * c.two[2 - k][n] + low * c.all[n];
  return out;
}
