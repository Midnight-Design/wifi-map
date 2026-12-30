// Colours for the three bands, alone and combined. No DOM, so it runs under node --test.

export const rgb = h => [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16));
export const hex = c => '#' + c.map(v => Math.round(v).toString(16).padStart(2, '0')).join('');

/** `one` is each band alone, in the order 2.4, 5, 6. `two` is 2.4+5, 2.4+6, 5+6. Pairs are
 *  picked by hand, because averaging two hues gives brown or grey. */
// Like a heat camera: one scale from cold to hot. With all bands on, it shows the strongest one. `one` only tells the bands apart in charts.
const heat = ['#0d0b33', '#2b0b6e', '#650f94', '#a01b8e', '#d6365f', '#f0642c', '#fb9a13', '#fdd042', '#fffbe3'];
const thermal = { name: 'Thermal', ramp: heat, one: ['#ffc53d', '#ff6a3d', '#c86bff'] };
// The real frequencies stretched onto visible light: 2.4 GHz at 666 nm, 6 GHz at 450 nm. The middle
// of the 5 GHz band is 75% of the way up, at 489 nm, so it is cyan and close to 6 GHz, as in the air.
const spectrum = { name: 'True spectrum', none: '#12141c', all: '#ffffff', one: ['#ff2d1f', '#00e5f2', '#2b45ff'], two: ['#c8e83a', '#d93cf0', '#1596ff'] };
const plain = { name: 'Red, green, blue', none: '#000000', all: '#ffffff', one: ['#ff0000', '#00ff00', '#0000ff'], two: ['#ffff00', '#ff00ff', '#00ffff'] };
/** The viewer's colours. More signal is lighter. */
export const LOOK = {
  palettes: { thermal, spectrum, rgb: plain },
  good: ['#222939', '#24504f', '#2e8377', '#46b8a0', '#8af0d2'], bad: ['#222939', '#563a37', '#97523b', '#da7846', '#ffb784'],
  back: '#101419', slab: '#2b343f', wall: '#c2d0de', wallAt: .055, edge: '#c2d0de', edgeAt: .26, mark: '#ffffff', rim: '#101419', things: '#c2d0de', gap: [[33, 40, 48], [41, 49, 58]], line: 225,
  floors: ['#f4f8ff', '#a9b8c8', '#7f90a3'], grid: '#2a323b', other: '#8d9aa8',
};

// At home all three bands are usually usable, which would wash the map out. The curve
// widens the differences between them; the ends stay put.
export const CURVE = 1.8;
const share = (v, lo, hi) => Number.isFinite(v) ? Math.min(1, Math.max(0, (v - lo) / (hi - lo))) : 0;

/** The colour at `t`, from 0 to 1, along a list of evenly spaced ones. */
export function along(ramp, t) {
  const f = Math.min(1, Math.max(0, t)) * (ramp.length - 1), i = Math.min(ramp.length - 2, Math.floor(f)), a = rgb(ramp[i]), b = rgb(ramp[i + 1]);
  return a.map((v, k) => v + (b[k] - v) * (f - i));
}

/** paint.js does the same on the graphics chip; change them together.
 *  One colour for three signals. One strong band gives its own colour, two give the pair's, three give `all`. */
export function mix(p, v, lo, hi, out = [0, 0, 0]) {
  if (p.ramp) { const c = along(p.ramp, Math.max(...v.map(x => share(x, lo, hi)))); for (let n = 0; n < 3; n++) out[n] = c[n]; return out; }
  const c = { none: rgb(p.none), all: rgb(p.all), one: p.one.map(rgb), two: p.two.map(rgb) };
  const a = share(v[0], lo, hi) ** CURVE, b = share(v[1], lo, hi) ** CURVE, d = share(v[2], lo, hi) ** CURVE;
  // The strongest band, and the weakest, which names the pair left over.
  const i = a >= b && a >= d ? 0 : b >= d ? 1 : 2, k = d <= a && d <= b && i !== 2 ? 2 : b <= a && i !== 1 ? 1 : 0;
  const top = i === 0 ? a : i === 1 ? b : d, low = k === 0 ? a : k === 1 ? b : d, mid = a + b + d - top - low;
  for (let n = 0; n < 3; n++) out[n] = (1 - top) * c.none[n] + (top - mid) * c.one[i][n] + (mid - low) * c.two[2 - k][n] + low * c.all[n];
  return out;
}
