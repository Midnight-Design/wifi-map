// Paints the heat maps on the graphics chip. The maths in field.js stays the one source of values.
import * as THREE from 'three';
import { soften, CELL } from './field.js';
import { rgb, CURVE } from './palettes.js';

const S = 8;   // image pixels per map cell

const FRAGMENT = `
precision highp float; precision highp int; precision highp sampler2D;
uniform sampler2D cells, outline;   // a cell is: value, confidence, 1 where the value is known, 1 where the map covers it
uniform ivec2 size;                 // of the grid, in cells
uniform bool trimmed, mixed, heat;
uniform bvec3 heard;
uniform float scale, start, line;
uniform vec3 gap[2], ramp[9], none, full, one[3], two[3];
uniform int stops;
out vec4 color;

vec4 cell(ivec2 at, int band) { return texelFetch(cells, ivec2(at.x + band * size.x, at.y), 0); }
/** Smoothed value and confidence at an image pixel. The last number is 0 where nothing is known. */
vec3 smoothed(ivec2 p, int band) {
  vec2 f = (vec2(p) + .5) / ${S}. - .5; ivec2 o = ivec2(floor(f)); f -= vec2(o);
  float sw = 0., sv = 0., sc = 0.;
  for (int n = 0; n < 4; n++) {
    ivec2 d = ivec2(n & 1, n >> 1), at = o + d; if (any(lessThan(at, ivec2(0))) || any(greaterThanEqual(at, size))) continue;
    vec4 c = cell(at, band); if (c.z == 0.) continue;
    float w = (d.x == 1 ? f.x : 1. - f.x) * (d.y == 1 ? f.y : 1. - f.y); sw += w; sv += w * c.x; sc += w * c.y;
  }
  return sw > .01 ? vec3(sv / sw, min(1., sc / sw * 1.25), 1.) : vec3(0);
}
bool covered(ivec2 p) { return cell(p / ${S}, 0).w > 0.; }

/** Whether the value passes the trouble threshold, which is 0 here, between this pixel and the next one right or down. */
bool side(ivec2 p, out bool below) { vec3 s = smoothed(p, 0); below = s.x < 0.; return covered(p) && s.z > 0. && s.y > .15; }
bool turns(ivec2 p) {
  if (any(lessThan(p, ivec2(1))) || any(greaterThanEqual(p, size * ${S} - 1))) return false;
  bool a, b; if (!side(p, a)) return false;
  return side(p + ivec2(1, 0), b) && a != b || side(p + ivec2(0, 1), b) && a != b;
}

// The two functions below are palettes.js again, for the graphics chip. Change them together.
vec3 along(float t) { float f = clamp(t, 0., 1.) * float(stops - 1); int i = min(stops - 2, int(f)); return mix(ramp[i], ramp[i + 1], f - float(i)); }
vec3 blend(vec3 t) {
  if (heat) return along(max(t.x, max(t.y, t.z)));
  t = vec3(t.x > 0. ? pow(t.x, ${CURVE}) : 0., t.y > 0. ? pow(t.y, ${CURVE}) : 0., t.z > 0. ? pow(t.z, ${CURVE}) : 0.);
  int i = t.x >= t.y && t.x >= t.z ? 0 : t.y >= t.z ? 1 : 2, k = t.z <= t.x && t.z <= t.y && i != 2 ? 2 : t.y <= t.x && i != 1 ? 1 : 0;
  float top = t[i], low = t[k], mid = t.x + t.y + t.z - top - low;
  return (1. - top) * none + (top - mid) * one[i] + (mid - low) * two[2 - k] + low * full;
}

void main() {
  ivec2 p = ivec2(gl_FragCoord.xy); p.y = size.y * ${S} - 1 - p.y;   // images count rows from the top
  float a = trimmed ? texelFetch(outline, p, 0).a : 1.;
  color = vec4(0); if (a == 0. || !covered(p)) return;
  vec3 hatch = gap[(p.x + p.y) % 24 < 3 ? 1 : 0], c = hatch;
  if (mixed) {
    vec3 t = vec3(0); float q = any(heard) ? 1. : 0.;
    for (int b = 0; b < 3; b++) if (heard[b]) { vec3 s = smoothed(p, b); q = min(q, s.y); if (s.z > 0.) t[b] = clamp(s.x * scale + start, 0., 1.); }
    c = blend(t) * q + hatch * (1. - q);
  } else {
    vec3 s = smoothed(p, 0);
    if (s.z > 0.) c = along(s.x * scale + start) * s.y + hatch * (1. - s.y);
    if (turns(p) || turns(p - ivec2(1, 0)) || turns(p - ivec2(0, 1))) c = vec3(line);
  }
  // The texture stores screen colours and encodes them itself, so hand it light.
  c = floor(c + .5) / 255.;
  color = vec4(mix(pow((c + .055) / 1.055, vec3(2.4)), c / 12.92, vec3(lessThanEqual(c, vec3(.04045)))), a);
}`;

const three = () => [0, 0, 0].map(() => new THREE.Vector3());
const u = Object.fromEntries(Object.entries({
  cells: null, outline: null, size: new THREE.Vector2(), trimmed: false, mixed: false, heat: false, heard: new THREE.Vector3(), scale: 0, start: 0, line: 0,
  gap: three().slice(1), ramp: [...three(), ...three(), ...three()], none: new THREE.Vector3(), full: new THREE.Vector3(), one: three(), two: three(), stops: 0,
}).map(([k, value]) => [k, { value }]));
const page = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.ShaderMaterial({
  glslVersion: THREE.GLSL3, uniforms: u, blending: THREE.NoBlending, depthTest: false, depthWrite: false,
  vertexShader: 'void main() { gl_Position = vec4(position.xy, 0., 1.); }', fragmentShader: FRAGMENT,
}));
page.frustumCulled = false;
const camera = new THREE.Camera();
let painted = false;

/** An empty picture for one floor, good until the house changes. */
export function sheet() {
  return new THREE.WebGLRenderTarget(1, 1, { colorSpace: THREE.SRGBColorSpace, depthBuffer: false, generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, anisotropy: 8 });
}
/** Gets the graphics chip ready while the walk is still being read, because preparing the shader can take longer than
 *  painting. The chip only finishes that at the first drawing, so this draws one pixel nobody sees. */
export async function warm(renderer) {
  const t = sheet(), into = to => renderer.setRenderTarget(to);
  into(t); const ready = renderer.compileAsync(page, camera); into(null); await ready;
  if (!painted) { into(t); renderer.render(page, camera); into(null); }
  t.dispose();
}

/** The floor's exact outline, for trimming the map to it. Drawn once per sheet, and freed with it. */
const outlines = new WeakMap();
function outline(target, l, box) {
  if (outlines.has(target) || !l.floors.length) return outlines.get(target) ?? null;
  const c = Object.assign(document.createElement('canvas'), { width: target.width, height: target.height }), x = c.getContext('2d'); x.beginPath();
  for (const f of l.floors) f.forEach(([a, b], i) => x[i ? 'lineTo' : 'moveTo']((a - box.x0) / CELL * S, (b - box.z0) / CELL * S));
  x.fill('nonzero');
  const t = new THREE.CanvasTexture(c); t.flipY = false; t.generateMipmaps = false; t.minFilter = t.magFilter = THREE.NearestFilter;
  const drop = () => { t.dispose(); outlines.delete(target); target.removeEventListener('dispose', drop); };
  outlines.set(target, t); target.addEventListener('dispose', drop); return t;
}

/** The softened grids side by side as one image, values counted from `zero`. */
function packed(grids, zero, cover) {
  const { nx, nz } = grids[0], wide = nx * grids.length, out = new Float32Array(wide * nz * 4);
  grids.forEach((g, b) => {
    const s = soften(g);
    for (let j = 0, k = 0; j < nz; j++) for (let i = 0, o = (j * wide + b * nx) * 4; i < nx; i++, k++, o += 4) {
      if (s.v[k] === s.v[k]) { out[o] = s.v[k] - zero; out[o + 1] = s.c[k]; out[o + 2] = 1; } out[o + 3] = cover.in[k] ? 1 : 0;
    }
  });
  const t = new THREE.DataTexture(out, wide, nz, THREE.RGBAFormat, THREE.FloatType); t.needsUpdate = true; return t;
}

/** Paints one floor on its own sheet. `grids` is one grid with `m.ramp`, or all three bands with a palette `p`; `heard` says which of those have readings.
 *  The picture covers the cells that `cover` does.
 *  Unknown places are hatched. One grid also gets a line at the trouble threshold. */
export function paint(renderer, target, { grids, cover, heard, p, m, look, level, box }) {
  // Counting from the threshold keeps a flat patch exactly on it at exactly 0, so rounding cannot scatter bits of line over it.
  const { nx, nz } = grids[0], zero = p ? m.lo : m.edge ?? m.lo - 60, set = (v, c) => v.set(...c);
  target.setSize(nx * S, nz * S); const trim = outline(target, level, box);
  u.cells.value = packed(grids, zero, cover); u.outline.value = trim; u.trimmed.value = !!trim; u.size.value.set(nx, nz);
  u.mixed.value = !!p; u.scale.value = 1 / (m.hi - m.lo); u.start.value = (zero - m.lo) / (m.hi - m.lo); u.line.value = look.line; look.gap.forEach((c, i) => set(u.gap.value[i], c));
  const ramp = p ? p.ramp : m.ramp; u.heat.value = !!p?.ramp;
  if (ramp) { u.stops.value = ramp.length; ramp.forEach((c, i) => set(u.ramp.value[i], rgb(c))); }
  else { set(u.none.value, rgb(p.none)); set(u.full.value, rgb(p.all)); p.one.forEach((c, i) => set(u.one.value[i], rgb(c))); p.two.forEach((c, i) => set(u.two.value[i], rgb(c))); }
  if (p) u.heard.value.set(...heard.map(Number));
  renderer.setRenderTarget(target); renderer.render(page, camera); renderer.setRenderTarget(null);
  u.cells.value.dispose(); u.cells.value = u.outline.value = null; painted = true;
}
