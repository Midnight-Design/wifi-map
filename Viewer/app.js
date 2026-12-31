import * as THREE from 'three';
import { OrbitControls } from './vendor/OrbitControls.js';
import { storeys, levelOf, bounds, grid, estimate, inside, CELL } from './field.js';
import { trend } from './trend.js';
import { LOOK, mix, hex, along } from './palettes.js';
import { paint, sheet, warm } from './paint.js';
import { span, splitOwn, interference, advise, tag, sources, without, HIDDEN } from './channels.js';
import { roams, combine } from './roam.js';
import { devices, along as wentAlong, itself, match, locate, busy } from './heard.js';
import { demoData } from './demo.js';
import { plan, lined, move, back as unturned } from './align.js';

const $ = id => document.getElementById(id);
const el = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
const svg = (tag, at = {}, text) => { const e = document.createElementNS('http://www.w3.org/2000/svg', tag); for (const k in at) e.setAttribute(k, at[k]); if (text != null) e.textContent = text; return e; };

const best = nets => nets.length ? nets.reduce((a, b) => a.rssi > b.rssi ? a : b) : null;
const own = (s, st, band) => best(splitOwn(st.nets, s.ownNames).own.filter(n => n.band === band && s.ownNames.includes(n.ssid)));
const BANDS = ['2.4', '5', '6'];
const METRICS = {
  signal: { name: 'Signal', unit: 'dBm', band: true, fit: trend, good: true, lo: -85, hi: -40, edge: -67, edgeText: 'Weak past −67', from: (s, b) => [
    ...s.live.filter(q => q.p && q.band === b).map(q => [q.p, q.rssi]), ...s.stops.map(t => [t.p, own(s, t, b)?.rssi]),
    // The adapter also hears our other bands, but only counts where it could be matched to the Mac.
    ...s.sweeps.map(t => own(s, t, b)).filter(n => n?.fit).map(n => [n.p, n.rssi])] },
  lag: { name: 'Lag', unit: 'ms', lo: 0, hi: 60, edge: 30, edgeText: 'Calls suffer past 30', from: s => s.live.map(q => [q.p, q.rtt]) },
  loss: { name: 'Dropouts', unit: '%', lo: 0, hi: 10, edge: 2, edgeText: 'Noticeable past 2%', from: s => s.live.map(q => [q.p, q.sent ? 100 * q.lost / q.sent : null]) },
  speed: { name: 'Speed', unit: 'Mbps', good: true, lo: 0, hi: 1000, edge: 100, edgeText: 'Under 100', from: s => s.stops.map(t => [t.p, t.down]) },
  neighbors: { name: 'Interference', unit: 'dBm', band: true, lo: -95, hi: -50, edge: -75, edgeText: 'In the way past −75', from: (s, b) => { let u; return [...s.stops.filter(t => t.nets.length && macHears(s, b)), ...on(s.sweeps, b)].map(t => {
    const o = own(s, t, b) ?? (u === undefined ? u = usual(s, b) : u); return [t.p, o ? interference(o, splitOwn(t.nets, s.ownNames).others) : null]; }); } },
};
/** One network or device, picked from a panel or the menu. */
METRICS.one = { name: 'One network', unit: 'dBm', band: true, fit: trend, good: true, lo: -90, hi: -40, from: (s, b) => {
  const k = state.one; if (!k) return [];
  if (k.startsWith('device:')) return s.found.find(d => d.key === k.slice(7))?.at.filter(h => h.band === b).map(h => [h.p, h.rssi]) ?? [];
  const pick = t => best(t.nets.filter(n => n.box === k && n.band === b)), at = [...s.stops, ...s.sweeps].map(t => [t.p, pick(t)]).filter(([, n]) => n);
  // Every scan covers all bands the Mac has, so where one did not hear it, it was too weak. Not if it was fine close by: see bandPoints.
  const mac = macHears(s, b), fine = t => at.some(([p, n]) => { const q = n.p ?? p; return n.rssi > -72 && levelOf(levels, q[1]) === levelOf(levels, t.p[1]) && Math.hypot(q[0] - t.p[0], q[2] - t.p[2]) < 4; });
  return at.length ? [...at.map(([p, n]) => [n.p ?? p, n.rssi]), ...s.stops.filter(t => mac && t.nets.length && !pick(t) && !fine(t)).map(t => [t.p, METRICS.one.lo])] : [];
} };
/** A round that heard nothing on a band says nothing about it: the adapter may not have that band. */
const on = (sweeps, b) => sweeps.filter(t => t.nets.some(n => n.band === b));
/** Some Macs have no 6 GHz. Their scans then say nothing about it. */
const macHears = (s, b) => s.stops.some(t => t.nets.some(n => n.band === b));
/** Our channel on a band, from anywhere it was heard. */
const usual = (s, b) => best([...s.stops, ...s.sweeps].flatMap(t => splitOwn(t.nets, s.ownNames).own.filter(n => n.band === b)));

const state = { metric: 'signal', band: 'rgb', level: -1, cut: false, axis: 0, path: false, spots: true, names: true, stuff: false, chan: false, nets: false, roam: false, devs: false, dev: '', devices: false, one: '', moves: true, centre: true, deep: false, lineup: true, palette: '' };
try { state.palette = JSON.parse(localStorage.palette ?? '{}').dark; state.centre = localStorage.centre !== 'false'; state.deep = localStorage.deep === 'true'; state.lineup = localStorage.lineup !== 'false'; } catch {}
const pal = () => LOOK.palettes[state.palette] ?? Object.values(LOOK.palettes)[0];
/** Sources switched off by the user, kept between walks and launches. */
const off = { boxes: new Set(), names: new Set() };
try { const o = JSON.parse(localStorage.off ?? '{}'); off.boxes = new Set(o.boxes); off.names = new Set(o.names); } catch {}
/** What the user decided about devices: markers switched off, and whether one was along on the walk. */
const picked = { off: new Set(), say: {} };
try { const o = JSON.parse(localStorage.picked ?? '{}'); picked.off = new Set(o.off); picked.say = o.say ?? {}; } catch {}
const keep = () => { try { localStorage.picked = JSON.stringify({ off: [...picked.off], say: picked.say }); } catch {} };
let data, whole, survey, levels, box, fields = [], groups = [], maps = [], pins = [], moves = [], touched = false;

const renderer = new THREE.WebGLRenderer({ canvas: $('view'), antialias: true });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.localClippingEnabled = true;
const scene = new THREE.Scene(); scene.background = new THREE.Color('#101419');
/** The flat camera zooms instead of moving, so it waits well outside any house. */
const deep = new THREE.PerspectiveCamera(38, 1, 0.1, 3000), flat = new THREE.OrthographicCamera(-1, 1, 1, -1, 0.1, 1000), AWAY = 500;
const TAN = Math.tan(deep.fov * Math.PI / 360);
let camera = state.deep ? deep : flat;
const orbit = new OrbitControls(camera, $('view'));
orbit.enableDamping = true; orbit.maxPolarAngle = Math.PI * 0.49;
// The same zoom limits in both views, so a switch never lands where the other camera cannot see the house.
orbit.minDistance = 3; orbit.maxDistance = 2500; orbit.minZoom = 1 / (2500 * TAN); orbit.maxZoom = 1 / (3 * TAN);
scene.add(new THREE.HemisphereLight('#ffffff', '#3a4048', 2.4));
const sun = new THREE.DirectionalLight('#ffffff', 1.4); sun.position.set(6, 14, 4); scene.add(sun);
const plane = new THREE.Plane(new THREE.Vector3(-1, 0, 0), 1e6);
const mat = (T, o) => new T({ clippingPlanes: [plane], ...o });

/** All three bands at once, as red, green and blue. Only signal has a value for every band. */
const mixed = () => state.band === 'rgb' && state.metric === 'signal';
const band = () => state.band === 'rgb' ? '6' : state.band;

/** What the sidebar can show, and which of it is showing. */
const PANELS = { devs: 'Devices', chan: 'Channels', nets: 'Networks', roam: 'Roaming' }, panel = () => Object.keys(PANELS).find(k => state[k]);
/** Whether the sidebar takes the right side. On a phone it comes up from the bottom, over the map. */
const side = () => innerWidth > 600 && !!panel();
let dirty = true;
const redraw = () => { dirty = true; };
orbit.addEventListener('change', redraw); orbit.addEventListener('start', () => { touched = true; });
function size() { const w = innerWidth, h = innerHeight; renderer.setSize(w, h, false); flat.right = w / h; flat.left = -flat.right;
  // Centre the house in the space the panels leave free.
  for (const c of [deep, flat]) c.setViewOffset(w, h, side() ? 180 : 0, state.cut ? 90 : 8, w, h); if (!touched && levels) fit(); redraw(); }
addEventListener('resize', size);
// iOS takes the graphics memory away in the background. three.js rebuilds everything but the painted maps.
$('view').addEventListener('webglcontextrestored', () => { if (levels) paintAll(); redraw(); });
renderer.setAnimationLoop(() => { orbit.update(); glide(); if (dirty) { dirty = false; renderer.render(scene, camera); placeLabels(); } });

const norm = (m, v) => (v - m.lo) / (m.hi - m.lo);

/** Cuts door and window holes out of a wall, returning upright boxes. */
function wallPieces(w, gaps) {
  const len = Math.hypot(w.b[0] - w.a[0], w.b[1] - w.a[1]); if (len < 0.05) return [];
  const u = [(w.b[0] - w.a[0]) / len, (w.b[1] - w.a[1]) / len], along = p => (p[0] - w.a[0]) * u[0] + (p[1] - w.a[1]) * u[1];
  const off = p => Math.abs((p[0] - w.a[0]) * -u[1] + (p[1] - w.a[1]) * u[0]);
  const holes = gaps.filter(g => off(g.a) < .3 && off(g.b) < .3).map(g => ({ s: Math.max(0, Math.min(along(g.a), along(g.b))), e: Math.min(len, Math.max(along(g.a), along(g.b))), g })).filter(h => h.e - h.s > .1).sort((a, b) => a.s - b.s);
  const out = [], add = (s, e, y0, y1) => { if (e - s > .02 && y1 - y0 > .02) out.push({ x: w.a[0] + u[0] * (s + e) / 2, z: w.a[1] + u[1] * (s + e) / 2, y: (y0 + y1) / 2, w: e - s, h: y1 - y0, r: -Math.atan2(u[1], u[0]) }); };
  let at = 0;
  for (const h of holes) { if (h.s < at) h.s = at; if (h.e <= h.s) continue; add(at, h.s, w.y0, w.y1); add(h.s, h.e, w.y0, h.g.y0); add(h.s, h.e, h.g.y1, w.y1); at = h.e; }
  add(at, len, w.y0, w.y1);
  return out;
}

function clear() {
  for (const g of groups) { scene.remove(g); g.traverse(o => { o.geometry?.dispose(); o.material?.dispose(); o.userData.sheet?.dispose(); }); }
  groups = []; maps = []; labels.length = 0; $('labels').replaceChildren();
}
function build() {
  const k = LOOK; scene.background = new THREE.Color(k.back); clear();
  levels.forEach((l, n) => {
    const g = new THREE.Group(); groups.push(g); scene.add(g);
    const walls = mat(THREE.MeshBasicMaterial, { color: k.wall, transparent: true, opacity: k.wallAt, depthWrite: false, side: THREE.DoubleSide });
    for (const w of l.walls) for (const p of wallPieces(w, l.gaps)) {
      const mesh = new THREE.Mesh(new THREE.BoxGeometry(p.w, p.h, .05), walls); mesh.position.set(p.x, p.y, p.z); mesh.rotation.y = p.r; g.add(mesh);
    }
    // Only the top of each wall and one line per corner, so the shape reads without a cage of edges.
    const edge = [], corners = [];
    for (const { a, b, y0, y1 } of l.walls) {
      edge.push(a[0], y1, a[1], b[0], y1, b[1]);
      for (const [x, z] of [a, b]) if (!corners.some(c => Math.hypot(c[0] - x, c[1] - z) < .35)) { corners.push([x, z]); edge.push(x, y0, z, x, y1, z); }
    }
    g.add(new THREE.LineSegments(new THREE.BufferGeometry().setAttribute('position', new THREE.Float32BufferAttribute(edge, 3)), mat(THREE.LineBasicMaterial, { color: k.edge, transparent: true, opacity: k.edgeAt, depthWrite: false })));
    for (const f of l.floors) {
      const shape = new THREE.Shape(f.map(([x, z]) => new THREE.Vector2(x, z))), slab = new THREE.Mesh(new THREE.ExtrudeGeometry(shape, { depth: .1, bevelEnabled: false }), mat(THREE.MeshBasicMaterial, { color: k.slab, side: THREE.DoubleSide }));
      slab.rotation.x = Math.PI / 2; slab.position.y = l.y - .01; g.add(slab);
    }
    const stuff = mat(THREE.MeshStandardMaterial, { color: k.things, transparent: true, opacity: .2, depthWrite: false }), things = new THREE.Group(); things.name = 'stuff'; g.add(things);
    for (const f of l.furniture) { const o = new THREE.Mesh(new THREE.BoxGeometry(...f.size), stuff); o.applyMatrix4(new THREE.Matrix4().fromArray(f.m)); things.add(o); }
    const w = Math.ceil((box.x1 - box.x0) / CELL) * CELL, d = Math.ceil((box.z1 - box.z0) / CELL) * CELL;
    // See-through things are drawn far to near, and that order changes as the view turns. The map hides what is under it,
    // so it always goes first, or furniture and walls would vanish from some sides.
    const map = new THREE.Mesh(new THREE.PlaneGeometry(w, d), mat(THREE.MeshBasicMaterial, { transparent: true, alphaTest: .5, side: THREE.DoubleSide }));
    map.renderOrder = -2; map.rotation.x = -Math.PI / 2; map.position.set(box.x0 + w / 2, l.y + .02, box.z0 + d / 2); map.userData = { level: n, sheet: sheet() }; map.material.map = map.userData.sheet.texture; g.add(map); maps.push(map);
    for (const r of l.rooms) rename(label(r.name, g, new THREE.Vector3(r.x, l.y + .1, r.z), n, 'room'), r);
  });
  for (const a of survey?.aps ?? []) {
    const n = levelOf(levels, a.p[1]), m = new THREE.Mesh(new THREE.SphereGeometry(.1, 24, 16), mat(THREE.MeshBasicMaterial, { color: k.mark, depthTest: false, transparent: true }));
    m.position.set(...a.p); const ring = new THREE.Mesh(new THREE.TorusGeometry(.24, .014, 8, 48), mat(THREE.MeshBasicMaterial, { color: k.mark, depthTest: false, transparent: true, opacity: .8 })); m.renderOrder = ring.renderOrder = 10; ring.rotation.x = Math.PI / 2; m.add(ring); groups[n].add(m);
    label(a.name, groups[n], new THREE.Vector3(a.p[0], a.p[1] + .8, a.p[2]), n, 'ap');
  }
  for (const g of guesses()) {
    const n = levelOf(levels, g.p[1]), m = new THREE.Mesh(new THREE.OctahedronGeometry(.13), mat(THREE.MeshBasicMaterial, { color: '#5cc8ff', depthTest: false, transparent: true })); m.renderOrder = 10; m.position.set(...g.p);
    const ring = new THREE.Mesh(new THREE.RingGeometry(g.within - .03, g.within, 64), mat(THREE.MeshBasicMaterial, { color: '#5cc8ff', transparent: true, opacity: .5, side: THREE.DoubleSide, depthWrite: false }));
    ring.rotation.x = -Math.PI / 2; ring.position.set(g.p[0], levels[n].y + .04, g.p[2]); groups[n].add(m, ring);
    const e = label(g.name, groups[n], new THREE.Vector3(g.p[0], g.p[1] + .4, g.p[2]), n, 'ap');
    if (g.key.startsWith('device:')) { e.style.pointerEvents = 'auto'; e.style.cursor = 'pointer'; e.title = 'Click for details'; e.onclick = () => inspect(g.key.slice(7)); if (g.key.slice(7) === state.dev && state.devs) { m.material.color.set('#ffffff'); m.scale.setScalar(1.5); ring.material.opacity = 1; } }
  }
  pins = (survey?.stops ?? []).map((s, i) => {
    const n = levelOf(levels, s.p[1]), m = new THREE.Mesh(new THREE.SphereGeometry(.065, 16, 12), mat(THREE.MeshBasicMaterial, { color: k.mark }));
    const rim = new THREE.Mesh(new THREE.TorusGeometry(.08, .022, 8, 28), mat(THREE.MeshBasicMaterial, { color: k.rim })); rim.rotation.x = Math.PI / 2; m.add(rim);
    m.position.set(s.p[0], levels[n].y + .06, s.p[2]); m.userData = { stop: s, i }; groups[n].add(m); return m;
  });
  // A diamond where the device changed band, larger and coloured where it changed access point.
  moves = (whole?.roams ?? []).map(r => {
    const n = levelOf(levels, r.p[1]), ap = r.kind === 'ap', m = new THREE.Mesh(new THREE.OctahedronGeometry(ap ? .17 : .12), mat(THREE.MeshBasicMaterial, { color: ap ? '#f08a4b' : k.mark }));
    const rim = new THREE.LineSegments(new THREE.EdgesGeometry(m.geometry), mat(THREE.LineBasicMaterial, { color: k.rim })); m.add(rim);
    m.position.set(r.p[0], levels[n].y + .3, r.p[2]); m.userData = { roam: r }; groups[n].add(m); return m;
  });
  const dots = levels.map(() => []);
  for (const p of survey?.path ?? []) dots[levelOf(levels, p[1])].push(...p);
  dots.forEach((v, n) => { const o = new THREE.Points(new THREE.BufferGeometry().setAttribute('position', new THREE.Float32BufferAttribute(v, 3)), mat(THREE.PointsMaterial, { color: k.mark, size: .045, transparent: true, opacity: .7 })); o.name = 'path';
    // three.js only scales points with distance in perspective. In the flat view the size is in screen pixels.
    o.onBeforeRender = () => { o.material.size = .045 * (camera === flat ? innerHeight / 2 * flat.zoom * TAN : 1); }; groups[n].add(o); });
}

/** The blue dot: where the phone is now. It lives outside the floors so a rebuild does not blink it. */
const me = new THREE.Mesh(new THREE.SphereGeometry(.16, 24, 16), new THREE.MeshBasicMaterial({ color: '#338ced', depthTest: false, transparent: true }));
const halo = new THREE.Mesh(new THREE.TorusGeometry(.2, .035, 8, 40), new THREE.MeshBasicMaterial({ color: '#ffffff', depthTest: false, transparent: true }));
halo.rotation.x = Math.PI / 2; me.add(halo); me.renderOrder = 20; halo.renderOrder = 21; me.visible = false; scene.add(me);
let at = null; const goal = new THREE.Vector3();
function glide() {
  const n = at && levels ? levelOf(levels, at[1]) : -1, seen = n >= 0 && (state.level < 0 || state.level === n);
  if (me.visible !== seen) { me.visible = seen; if (seen) me.position.set(at[0], levels[n].y + .2 + n * +$('spread').value, at[2]); dirty = true; }
  if (!seen) return;
  goal.set(at[0], levels[n].y + .2 + n * +$('spread').value, at[2]);
  if (me.position.distanceToSquared(goal) > 1e-5) { me.position.lerp(goal, .18); dirty = true; }
}
/** The Mac app calls this a few times a second. Null means the phone has lost its place. */
window.here = p => { sent = p; at = p && data?.turns ? move(data.turns, p) : p; };
let sent = null;   // as the phone sent it

const labels = [];
function label(text, parent, at, level, cls = '') { const e = el('span', { textContent: text, className: cls }); e.style.display = 'none'; $('labels').append(e); labels.push({ e, parent, at, level, cls }); return e; }
/** Click a name to change it. `save` gets the new one. */
function edit(e, what, get, save) {
  e.title = 'Click to rename';
  e.onclick = () => {
    const i = el('input', { value: get(), maxLength: 40 }); i.setAttribute('aria-label', what); let over = false;
    const end = keep => { if (over) return; over = true; const name = i.value.trim(); if (keep && name && name !== get()) save(name); e.textContent = get(); redraw(); };
    i.onkeydown = k => { k.stopPropagation(); if (k.key === 'Enter') end(true); if (k.key === 'Escape') end(false); }; i.onblur = () => end(true); i.onclick = k => k.stopPropagation();
    e.replaceChildren(i); i.focus(); i.select();
  };
}
/** The Mac app keeps the name with the house. */
const rename = (e, r) => edit(e, 'Room name', () => r.name, name => {
  r.name = name; data.house.names = [...(data.house.names ?? []).filter(n => Math.hypot(...n.p.map((v, k) => v - r.p[k])) > .5), { p: r.p, name }];
  const names = data.turns ? data.house.names.map(n => ({ ...n, p: unturned(data.turns, n.p, .3) })) : data.house.names;   // where the scan has them
  if (data.saved) data.saved.house.names = names;
  window.webkit?.messageHandlers?.names?.postMessage(JSON.stringify({ house: data.house.id, names }));
});
/** Whether a floor above hides this point. */
function covered(p, level) {
  // Without perspective every point is seen from the same direction.
  const to = v3c.copy(camera.position).sub(camera === flat ? orbit.target : p); if (to.y <= 0) return false;
  for (let k = level + 1; k < levels.length; k++) {
    if (!groups[k].visible) continue;
    const y = levels[k].y + groups[k].position.y, t = (y - p.y) / to.y; if (t <= 0 || t >= 1) continue;
    const x = p.x + to.x * t, z = p.z + to.z * t;
    if (plane.distanceToPoint(v3b.set(x, y, z)) >= 0 && levels[k].floors.some(f => inside(f, x, z))) return true;
  }
  return false;
}
const v3b = new THREE.Vector3(), v3c = new THREE.Vector3();
const v3 = new THREE.Vector3();
function placeLabels() {
  const taken = [];
  for (const l of [...labels].sort((a, b) => (b.e.className === 'ap') - (a.e.className === 'ap'))) {
    v3.copy(l.at); const cutOff = plane.distanceToPoint(v3) < 0; v3.add(l.parent.position); const under = l.cls === 'room' && covered(v3, l.level); v3.project(camera);
    const x = (v3.x + 1) / 2 * innerWidth, y = (1 - v3.y) / 2 * innerHeight, w = l.e.textContent.length * 6.5 + 14;
    const hit = taken.some(t => Math.abs(t[0] - x) < (t[2] + w) / 2 + 4 && Math.abs(t[1] - y) < 24);
    const show = l.parent.visible && !cutOff && !under && state.names && v3.z < 1 && !hit; l.e.style.display = show ? '' : 'none';
    if (show) { taken.push([x, y, w]); l.e.style.transform = `translate(${Math.round(x)}px,${Math.round(y)}px) translate(-50%,-50%)`; }
  }
}

/** Where a network or device probably is. Slow to work out, and a walk in progress loads again every few seconds,
 *  so an answer is kept until there are a tenth more readings. */
const places = new Map();
function placeOf(key) {
  const at = key.startsWith('device:') ? whole.found.find(d => d.key === key.slice(7))?.at ?? []
    : [...whole.stops, ...whole.sweeps].flatMap(t => t.nets.filter(n => n.box === key).map(n => ({ p: n.p ?? t.p, rssi: n.rssi, band: n.band })));
  const id = `${whole.id} ${key} ${JSON.stringify(data.turns?.turns)}`, k = places.get(id); if (k && at.length >= k.n && at.length <= k.n * 1.1) return k.place;
  const place = locate(at); places.set(id, { n: at.length, place }); return place;
}
/** Devices in the house, without the ones the user had along. The panel shows them on the map too. */
const inHouse = () => whole.found.filter(d => !d.carried), shown = () => state.devices || state.devs;
/** What gets a marker: every device that is switched on while they are shown, and the network that was picked. */
function guesses() {
  if (!whole) return [];
  const keys = [...(shown() ? inHouse().filter(d => !picked.off.has(d.key)).map(d => 'device:' + d.key) : []), ...(state.metric === 'one' && state.one && !state.one.startsWith('device:') ? [state.one] : [])];
  return keys.map(k => ({ ...placeOf(k), key: k, name: titleOf(k) })).filter(g => g.p);
}
function titleOf(key) {
  if (key.startsWith('device:')) return whole.found.find(d => d.key === key.slice(7))?.name ?? 'Device';
  const b = sources(whole).boxes.find(b => b.key === key); return b ? boxName(b) : 'Network';
}
const boxName = b => [...b.names].join(', ') || 'Hidden network';
/** Shows the map of one network or device. */
function only(key) { state.metric = 'one'; state.one = key; land(); build(); refresh('metric'); }

/** Readings for a view, by floor. */
function points(m, band) {
  const out = levels.map(() => []);
  for (const [p, v] of m.from(survey, band)) if (p && Number.isFinite(v)) out[levelOf(levels, p[1])].push({ x: p[0], z: p[2], v });
  return out;
}
/** One band from nothing to full strength, exactly as the combined view draws it. */
const ramp = i => Array.from({ length: 9 }, (_, n) => hex(mix(pal(), BANDS.map((_, b) => b === i ? n / 8 : 0), 0, 1)));
function metric() {
  const m = METRICS[state.metric];
  if (state.metric === 'signal') return { ...m, ramp: ramp(BANDS.indexOf(band())) };
  if (state.metric === 'one') return { ...m, name: titleOf(state.one), ramp: LOOK.good };
  if (state.metric !== 'speed') return { ...m, ramp: LOOK.bad };
  const top = Math.max(200, ...survey.stops.map(s => s.down ?? 0)); return { ...m, ramp: LOOK.good, hi: Math.ceil(top / 100) * 100 };
}

/** Every scan covers all bands, so a band missing from one was too weak there. The exception is a band
 *  that is fine close by: macOS sometimes misses one, and that says nothing about the signal. */
function bandPoints(m, b, n, heard) {
  const pts = [...heard];
  for (const t of survey.stops) if (t.nets.length && levelOf(levels, t.p[1]) === n && !own(survey, t, b) && !heard.some(p => p.v > -72 && Math.hypot(p.x - t.p[0], p.z - t.p[2]) < 4)) pts.push({ x: t.p[0], z: t.p[2], v: m.lo });
  return pts;
}
/** Fields already worked out for this walk, so going back to a view only repaints it. A new walk or a switched-off network is a new `survey`. */
const done = new WeakMap();
function fieldsOf(m, mx) {
  if (!done.has(whole)) done.set(whole, new Map());
  const seen = done.get(whole), key = JSON.stringify([state.metric, state.metric === 'one' && state.one, mx ? 'rgb' : m.band && band(), [...off.boxes].sort(), [...off.names].sort()]);
  if (!seen.has(key)) {
    if (seen.size >= 16) seen.delete(seen.keys().next().value);
    const by = (mx ? BANDS : [band()]).map(b => points(m, b)), heard = by.map(f => f.some(pts => pts.length));
    seen.set(key, levels.map((l, n) => {
      if (!mx) { const g = grid(l, by[0][n], box, m.fit); return { pts: g.pts, g }; }
      const bands = BANDS.map((b, i) => { const g = grid(l, heard[i] ? bandPoints(m, b, n, by[i][n]) : [], box, m.fit); return { heard: heard[i], pts: g.pts, g }; });
      return { bands, pts: bands.flatMap(b => b.pts), g: (bands.find(b => b.heard) ?? bands[0]).g };
    }));
  }
  return seen.get(key);
}
function paintAll() {
  const m = metric(), p = mixed() ? pal() : null;
  fields.forEach((f, n) => paint(renderer, maps[n].userData.sheet, { ...(p ? { grids: f.bands.map(b => b.g), heard: f.bands.map(b => b.heard), p } : { grids: [f.g] }), cover: f.g, m, look: LOOK, level: levels[n], box }));
}
function recolor() {
  const m = metric(), mx = mixed();
  fields = fieldsOf(m, mx);
  paintAll();
  if (mx) legendMix(m, fields[0].bands.map(b => b.heard)); else legend(m, fields.some(f => f.pts.length));
  arrange();
}

const notes = m => [el('div', { className: 'key' }, el('i', { className: 'unk' }), 'Not measured', ...(m?.edge != null ? [el('i', { className: 'edge' }), m.edgeText] : [])),
  ...(hiddenHere() ? [el('div', { className: 'key' }, `${hiddenHere()} switched off in Networks`)] : [])];
const nothing = () => el('p', { textContent: hiddenHere() ? 'Nothing left to show here with these networks off.' : 'This walk has no readings for this view.' });
const ends = m => el('div', { className: 'ends' }, el('span', { textContent: `${m.lo}` }), el('span', { textContent: `${m.hi} ${m.unit}` }));
/** Colour choices, for the views that show bands. */
function choose() {
  const s = el('select', { onchange: () => { state.palette = s.value; try { localStorage.palette = JSON.stringify({ dark: s.value }); } catch {} recolor(); channels(); } }, ...Object.entries(LOOK.palettes).map(([k, p]) => el('option', { value: k, textContent: p.name, selected: p === pal() })));
  s.setAttribute('aria-label', 'Colors'); return s;
}
const bar = colors => { const i = el('i', { className: 'bar' }); i.style.background = `linear-gradient(90deg, ${colors.join()})`; return i; };
function legendMix(m, heard) {
  const p = pal(), dot = (c, t) => { const i = el('i', { className: 'dot' }); i.style.background = c; return el('span', {}, i, t); };
  $('legend').replaceChildren(el('div', { className: 'top' }, el('b', { textContent: 'Signal' }), choose()),
    ...(p.ramp && heard.some(Boolean) ? [bar(p.ramp), ends(m), el('p', { textContent: 'The strongest band at each spot' })] : heard.some(Boolean) ? [...BANDS.map((b, i) => el('div', { className: 'row' }, el('span', { textContent: `${b} GHz` }), heard[i] ? bar(ramp(i)) : 'not heard')),
      el('div', { className: 'row' }, el('span'), ends(m)),
      el('div', { className: 'dots' }, dot(p.two[0], '2.4 + 5'), dot(p.two[1], '2.4 + 6'), dot(p.two[2], '5 + 6'), dot(p.all, 'All'))] : [nothing()]), ...notes());
}
function legend(m, any) {
  $('legend').replaceChildren(el('div', { className: 'top' }, el('b', { textContent: m.name + (m.band ? `, ${band()} GHz` : '') }), ...(state.metric === 'signal' ? [choose()] : [el('span', { textContent: `brighter is ${state.metric === 'one' ? 'stronger' : m.good ? 'better' : 'worse'}` })])),
    ...(any ? [bar(m.ramp), ends(m)] : [nothing()]), ...notes(any ? m : null));
}

let ribbon;
function arrange() {
  const spread = +$('spread').value;
  groups.forEach((g, n) => { g.position.y = n * spread; g.visible = state.level < 0 || state.level === n; g.getObjectByName('path').visible = state.path; g.getObjectByName('stuff').visible = state.stuff; });
  for (const p of pins) p.visible = state.spots;
  for (const m of moves) m.visible = state.moves;
  const ax = state.axis, lo = ax ? box.z0 : box.x0, hi = ax ? box.z1 : box.x1, at = lo + (hi - lo) * +$('cutpos').value;
  plane.normal.set(ax ? 0 : -1, 0, ax ? -1 : 0); plane.constant = state.cut ? at : 1e6;
  if (ribbon) { for (const r of ribbon) { r.parent?.remove(r); r.geometry.dispose(); r.material.dispose(); } ribbon = null; }
  $('section').hidden = !state.cut; $('cutrow').hidden = !state.cut; $('axis').hidden = !state.cut;
  if (state.cut) section(at);
  centre(); redraw();
}

/** Colours the cut face and charts each floor along it. */
function section(at) {
  const m = metric(), ax = state.axis, a0 = ax ? box.x0 : box.z0, a1 = ax ? box.x1 : box.z1, N = 90, rows = [], mx = mixed();
  ribbon = [];
  levels.forEach((l, n) => {
    const parts = mx ? fields[n].bands : [fields[n]], use = mx ? parts.filter(b => b.heard).length : 1, row = [], pos = [], col = [];
    for (let i = 0; i <= N; i++) {
      const s = a0 + (a1 - a0) * i / N, x = ax ? s : at, z = ax ? at : s;
      const indoors = !l.floors.length || l.floors.some(f => inside(f, x, z)), es = parts.map(f => indoors ? estimate(l, f.pts, x, z) : null).map(e => e && e.c > .15 ? e.v : null);
      row.push({ s: s - a0, all: es, v: use && es.filter(v => v != null).length === use ? es.find(v => v != null) : null });
    }
    for (let i = 0; i < N; i++) {
      if (row[i].v == null || row[i + 1].v == null) continue;
      const P = (r, y) => ax ? [r.s + a0, y, at - .02] : [at - .02, y, r.s + a0];
      const q = [P(row[i], l.y), P(row[i + 1], l.y), P(row[i + 1], l.top), P(row[i], l.y), P(row[i + 1], l.top), P(row[i], l.top)];
      const c = new THREE.Color().setRGB(...(mx ? mix(pal(), row[i].all, m.lo, m.hi) : along(m.ramp, norm(m, row[i].v))).map(k => k / 255), THREE.SRGBColorSpace);
      for (const v of q) { pos.push(...v); col.push(c.r, c.g, c.b); }
    }
    const geo = new THREE.BufferGeometry(); geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3)); geo.setAttribute('color', new THREE.Float32BufferAttribute(col, 3));
    const mesh = new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ vertexColors: true, side: THREE.DoubleSide, transparent: true, opacity: .82 }));
    mesh.renderOrder = -1; groups[n].add(mesh); ribbon.push(mesh); rows.push(row);
  });
  // One line per floor, or per band and floor. Upper floors are dashed when colour is taken by the band.
  const lines = !mx ? rows.map((row, n) => ({ row, name: levelName(n), color: LOOK.floors[n % 3], dash: n > 0 }))
    : rows.flatMap((row, n) => state.level >= 0 && state.level !== n ? [] : BANDS.flatMap((b, i) => fields[n].bands[i].heard ? [{ row: row.map(q => ({ s: q.s, v: q.all[i] })), name: `${b} ${levels.length > 1 ? levelName(n).toLowerCase() : 'GHz'}`, color: pal().one[i], dash: n > 0 }] : []));
  sectionChart(m, lines, a1 - a0, mx);
}

const levelName = n => levels.length === 1 ? 'House' : n === 0 ? 'Downstairs' : n === levels.length - 1 ? 'Upstairs' : `Floor ${n + 1}`;
function sectionChart(m, lines, len, mx) {
  const rows = lines.map(l => l.row), W = Math.max(360, $('section').clientWidth - 32), H = 150, L = 38, R = mx ? 108 : 82, T = 8, B = 22, X = s => L + (W - L - R) * s / len, Y = v => T + (H - T - B) * (1 - Math.min(1, Math.max(0, norm(m, v))));
  const s = svg('svg', { viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': `${m.name} along the cut, by floor` });
  for (const v of [m.lo, (m.lo + m.hi) / 2, m.hi]) { s.append(svg('line', { x1: L, x2: W - R, y1: Y(v), y2: Y(v), stroke: LOOK.grid }), svg('text', { x: L - 6, y: Y(v) + 4, 'text-anchor': 'end' }, Math.round(v))); }
  for (let d = 0; d <= len; d += 2) s.append(svg('text', { x: X(d), y: H - 5, 'text-anchor': 'middle' }, d + (d ? '' : ' m')));
  const ends = [];
  rows.forEach((r, n) => {
    let d = '', pen = false; for (const q of r) { if (q.v == null) { pen = false; continue; } d += `${pen ? 'L' : 'M'}${X(q.s).toFixed(1)},${Y(q.v).toFixed(1)}`; pen = true; }
    s.append(svg('path', { d, fill: 'none', stroke: lines[n].color, 'stroke-dasharray': lines[n].dash ? '5 4' : 'none', 'stroke-width': 2, 'stroke-linejoin': 'round' }));
    const e = r.findLast(q => q.v != null); if (e) ends.push({ n, x: X(e.s), y: Y(e.v) });
  });
  ends.sort((a, b) => a.y - b.y).forEach((e, i) => { if (i && e.y - ends[i - 1].y < 14) e.y = ends[i - 1].y + 14; const t = svg('text', { x: W - R + 6, y: e.y + 4 }, lines[e.n].name); t.style.fill = 'var(--ink)'; s.append(svg('circle', { cx: e.x, cy: e.y, r: 0 }), svg('rect', { x: W - R + 0, y: e.y - 1, width: 4, height: 3, fill: lines[e.n].color }), t); });
  const hair = svg('line', { y1: T, y2: H - B, stroke: 'var(--ink)', visibility: 'hidden' }); s.append(hair);
  s.addEventListener('pointermove', ev => {
    const b = s.getBoundingClientRect(), d = ((ev.clientX - b.left) / b.width * W - L) / (W - L - R) * len; if (d < 0 || d > len || !rows.length) return leave();
    hair.setAttribute('x1', X(d)); hair.setAttribute('x2', X(d)); hair.setAttribute('visibility', 'visible');
    const i = Math.round(d / len * (rows[0].length - 1)); tip(ev, `${d.toFixed(1)} m along`, rows.map((r, n) => `${lines[n].name}: ${r[i].v == null ? 'not measured' : fmt(m, r[i].v)}`));
  });
  const leave = () => { hair.setAttribute('visibility', 'hidden'); $('tip').hidden = true; }; s.addEventListener('pointerleave', leave);
  let say = `${m.name} along the cut${mx ? ', by band' : ''}`;
  if (rows.length > 1 && !mx) {
    const diff = rows[0].map((q, i) => q.v != null && rows.at(-1)[i].v != null ? rows.at(-1)[i].v - q.v : null).filter(v => v != null).sort((a, b) => a - b), md = diff[diff.length >> 1];
    if (md != null) say = `Along this cut, upstairs is ${Math.abs(md).toFixed(0)} ${m.unit === 'dBm' ? 'dB' : m.unit} ${md < 0 ? 'lower' : 'higher'} than downstairs`;
  }
  $('section').replaceChildren(el('h2', { textContent: say }), s);
}
const fmt = (m, v) => `${v.toFixed(m.unit === '%' ? 1 : 0)} ${m.unit}`;

function tip(ev, head, lines) {
  const t = $('tip'); t.replaceChildren(el('b', { textContent: head }), ...lines.map(x => el('div', { textContent: x }))); t.hidden = false;
  t.style.left = Math.min(ev.clientX + 14, innerWidth - t.offsetWidth - 8) + 'px'; t.style.top = Math.min(ev.clientY + 14, innerHeight - t.offsetHeight - 8) + 'px';
}
const ray = new THREE.Raycaster();
$('view').addEventListener('pointermove', ev => {
  if (ev.buttons || !survey) { $('tip').hidden = true; return; }
  ray.setFromCamera(new THREE.Vector2(ev.clientX / innerWidth * 2 - 1, 1 - ev.clientY / innerHeight * 2), camera);
  const move = state.moves && ray.intersectObjects(moves.filter(p => p.parent.visible), false).find(h => plane.distanceToPoint(h.point) >= 0);
  if (move) return tip(ev, moved(move.object.userData.roam), cost(move.object.userData.roam));
  const m = metric(), pin = state.spots && ray.intersectObjects(pins.filter(p => p.parent.visible), false).find(h => plane.distanceToPoint(h.point) >= 0);
  if (pin) {
    const { stop, i } = pin.object.userData, bands = ['2.4', '5', '6'].map(b => [b, own(survey, stop, b)]).filter(([, n]) => n).map(([b, n]) => `${b} GHz: ${n.rssi} dBm`);
    return tip(ev, `Scan spot ${i + 1}`, [...(bands.length ? bands : stop.nets.length ? ['Your network was not heard here'] : []), ...(stop.down ? [`${Math.round(stop.down)} Mbps`] : [])]);
  }
  for (const h of ray.intersectObjects(maps.filter((_, n) => groups[n].visible))) {
    if (plane.distanceToPoint(h.point) < 0) continue;
    const n = h.object.userData.level, g = fields[n].g, i = Math.floor((h.point.x - box.x0) / CELL), j = Math.floor((h.point.z - box.z0) / CELL), k = j * g.nx + i;
    if (i < 0 || j < 0 || i >= g.nx || j >= g.nz || !g.in[k]) continue;
    if (mixed()) return tip(ev, levelName(n), BANDS.map((b, x) => { const f = fields[n].bands[x], v = f.g.v[k]; return `${b} GHz: ${!f.heard || Number.isNaN(v) ? 'not measured' : v <= m.lo ? `${m.lo} ${m.unit} or weaker` : fmt(m, v)}`; }));
    return Number.isNaN(g.v[k]) ? tip(ev, 'Not measured', [levelName(n)]) : tip(ev, fmt(m, g.v[k]), [levelName(n), g.c[k] > .95 ? 'Measured here' : 'Estimated from nearby readings']);
  }
  $('tip').hidden = true;
});
$('view').addEventListener('pointerleave', () => { $('tip').hidden = true; });

/** One hump per network, as wide as its channel. */
function channelChart(band, nets, names) {
  const W = 324, H = 110, B = 18, T = 14, [f0, f1] = { '2.4': [2400, 2485], '5': [5160, 5900], '6': [5945, 7125] }[band];
  const X = f => (f - f0) / (f1 - f0) * W, Y = r => T + (H - B - T) * (1 - Math.min(1, Math.max(0, (r + 95) / 65)));
  const s = svg('svg', { viewBox: `0 0 ${W} ${H}`, role: 'img', 'aria-label': `Networks on ${band} GHz` });
  s.append(svg('line', { x1: 0, x2: W, y1: H - B, y2: H - B, stroke: LOOK.grid }));
  const ticks = { '2.4': [1, 6, 11], '5': [36, 64, 100, 132, 161], '6': [1, 37, 69, 101, 133, 165, 197, 229] }[band];
  for (const c of ticks) { const [a, b] = span({ band, ch: c }); s.append(svg('text', { x: Math.min(W - 11, Math.max(8, X((a + b) / 2))), y: H - 4, 'text-anchor': 'middle' }, c)); }
  const mine = new Set(splitOwn(nets, names).own), tint = pal().one[BANDS.indexOf(band)];
  for (const n of [...nets].filter(n => n.band === band).sort((a, b) => mine.has(a) - mine.has(b))) {
    const [a, b] = span(n), x0 = X(a), x1 = X(b), k = (x1 - x0) * .15, y = Y(n.rssi), me = mine.has(n);
    const p = svg('path', { d: `M${x0},${H - B}Q${x0},${y} ${x0 + k},${y}L${x1 - k},${y}Q${x1},${y} ${x1},${H - B}Z`, fill: me ? tint : LOOK.other, 'fill-opacity': me ? .35 : .1, stroke: me ? tint : LOOK.other, 'stroke-opacity': me ? 1 : .45, 'stroke-width': me ? 1.5 : 1 });
    const title = n.ssid || 'Hidden network'; p.addEventListener('pointermove', e => tip(e, title, [`Channel ${n.ch}, ${n.width} MHz wide`, `${n.rssi} dBm at its strongest`])); p.addEventListener('pointerleave', () => { $('tip').hidden = true; });
    s.append(p);
    if (me && n.ssid && names.includes(n.ssid)) { const t = svg('text', { x: Math.min(W - 24, Math.max(24, (x0 + x1) / 2)), y: y - 4, 'text-anchor': 'middle' }, 'Yours'); t.style.fill = 'var(--ink)'; s.append(t); }
  }
  return s;
}

/** Hides a panel that is not the one on show. On the way out the last one stays, or the sidebar would slide away empty. */
const away = (box, k) => { if (panel()) box.hidden = !state[k]; return !state[k]; };
function channels() {
  const box = $('channels'); if (away(box, 'chan')) return;
  const at = [...survey.stops, ...survey.sweeps].filter(s => s.nets.length).filter(s => state.level < 0 || levelOf(levels, s.p[1]) === state.level), kids = [];
  if (!at.length) { box.replaceChildren(...kids, el('p', { textContent: 'Hold still for a scan during a walk to see your neighbors here.' })); return; }
  kids.push(el('p', { textContent: `${state.level < 0 ? 'Whole house' : levelName(state.level)}, from ${at.length} scan${at.length > 1 ? 's' : ''}. Each network is shown at its strongest.` }));
  const top = new Map(); for (const n of at.flatMap(s => s.nets)) { const k = (n.bssid ?? n.ssid) + n.band; if (!top.has(k) || top.get(k).rssi < n.rssi) top.set(k, n); }
  const nets = [...top.values()];
  for (const band of ['2.4', '5', '6']) {
    kids.push(el('h3', { textContent: `${band} GHz` }));
    const cur = best(splitOwn(nets, survey.ownNames).own.filter(n => n.band === band));
    if (cur) {
      // The Mac's scans cover every channel each time. The adapter mostly visits the ones in use, so it only fills in without them.
      const full = macHears(survey, band) ? at.filter(t => !t.sweep) : [], a = advise(band, cur, full.length ? full : on(at, band), survey.ownNames), quiet = v => v <= -90;
      kids.push(el('p', { className: 'say', textContent: a.move ? `Try channel ${a.best.ch} instead of ${cur.ch}. Neighbors are about ${Math.round(a.now.level - a.best.level)} dB quieter there.`
        : quiet(a.now.level) ? `Channel ${cur.ch} is clear. Keep it.` : `Channel ${cur.ch} is about as good as any. Keep it.` }));
      const use = busy(survey.sweeps, cur.bssid, band); if (use != null) kids.push(el('p', { textContent: `Your access point says this channel is in use ${use}% of the time${use >= 50 ? ', which is a lot' : ''}.` }));
    } else kids.push(el('p', { textContent: 'Your network was not heard on this band.' }));
    kids.push(channelChart(band, nets, survey.ownNames));
    const mine = new Set(splitOwn(nets, survey.ownNames).own), rows = nets.filter(n => n.band === band).sort((a, b) => b.rssi - a.rssi), told = rows.some(n => busy(survey.sweeps, n.bssid, band) != null);
    if (rows.length) kids.push(el('details', {}, el('summary', { textContent: `List ${rows.length} network${rows.length > 1 ? 's' : ''}` }), el('table', {}, el('tr', {}, ...['Network', '', 'Channel', 'Width', ...(told ? ['In use'] : []), 'Strongest'].map(t => el('th', { textContent: t }))),
      ...rows.map(n => el('tr', {}, ...[n.ssid || 'Hidden', mine.has(n) ? 'yours' : '', n.ch, `${n.width ?? 20} MHz`, ...(told ? [(u => u == null ? '' : `${u}%`)(busy(survey.sweeps, n.bssid, band))] : []), `${n.rssi} dBm`].map(t => el('td', { textContent: t })))))));
  }
  box.replaceChildren(...kids);
}

const hiddenHere = () => { const s = sources(whole); return s.boxes.filter(b => off.boxes.has(b.key)).length + s.names.filter(n => off.names.has(n.key)).length; };
const nameOf = n => n.key === HIDDEN ? 'Networks with no name' : n.key;
/** Where a source was loudest, which is the best clue to which box it is. */
function near(p) {
  const n = levelOf(levels, p[1]), room = levels[n].rooms.map(r => ({ r, d: Math.hypot(r.x - p[0], r.z - p[2]) })).sort((a, b) => a.d - b.d)[0];
  return room && room.d < 4 ? `near ${room.r.name.toLowerCase()}, ${levelName(n).toLowerCase()}` : levelName(n).toLowerCase();
}
function networks() {
  const box = $('networks'); if (away(box, 'nets')) return;
  const { boxes, names } = sources(whole), scroll = box.scrollTop, left = new Set(sources(survey).boxes.map(b => b.key));
  if (!boxes.length) { box.replaceChildren(el('p', { textContent: 'Hold still for a scan during a walk to list networks here.' })); return; }
  const row = (set, key, title, detail, rssi) => {
    const c = el('input', { type: 'checkbox', checked: !set.has(key), onchange: () => { c.checked ? set.delete(key) : set.add(key); apply(); } });
    c.dataset.key = key; const small = el('small', { textContent: detail });
    if (set === off.boxes && left.has(key) && whole.sweeps.length) small.append(' ', el('button', { textContent: 'Show its map', onclick: e => { e.preventDefault(); only(key); } }));
    return el('label', { className: c.checked ? '' : 'off' }, c, el('span', { textContent: title }), `${rssi} dBm`, small);
  };
  const ghz = e => [...e.bands].sort((a, b) => a - b).join(', ') + ' GHz';
  const all = fn => () => { off.boxes.clear(); off.names.clear(); fn?.(); apply(); };
  const one = boxes.filter(b => b.mine).length === 1; let count = 0;
  box.replaceChildren(el('p', { textContent: 'Switch one off to see the maps and channel advice without it.' }),
    el('div', { className: 'group' }, el('button', { textContent: 'Show all', onclick: all() }), el('button', { textContent: 'Only mine', onclick: all(() => boxes.filter(b => !b.mine).forEach(b => off.boxes.add(b.key))) })),
    el('h3', { textContent: 'Access points' }),
    ...boxes.map(b => row(off.boxes, b.key, b.mine ? (one ? 'Your access point' : `Your access point ${++count}`) : [...b.names].join(', ') || 'No name', `${ghz(b)}, strongest ${near(b.at)}${b.key.startsWith('name:') ? '' : `, ID ${b.key.slice(-5)}`}`, b.rssi)),
    el('h3', { textContent: 'Network names' }),
    ...names.map(n => row(off.names, n.key, nameOf(n), `${n.mine ? 'Yours, ' : ''}${ghz(n)}`, n.rssi)));
  box.scrollTop = scroll;
}
/** The devices the adapter heard: the ones in the house, then the ones the user had along. One of them has a page of its own. */
function devs() {
  const box = $('devs'); if (away(box, 'devs')) return;
  if (document.activeElement?.matches('#devs h2 input')) return;   // a walk in progress loads again while the user types
  const one = whole.found.find(d => d.key === state.dev); if (one) return about(one, box);
  const scroll = box.dataset.of ? 0 : box.scrollTop, focus = box.contains(document.activeElement) && document.activeElement.dataset.key; delete box.dataset.of;
  const wide = box.querySelector('details')?.open, again = () => { keep(); build(); recolor(); buttons(); devs(); };
  const all = inHouse().map(d => ({ d, at: placeOf('device:' + d.key) })), placed = all.filter(a => a.at), lost = all.filter(a => !a.at), gone = whole.found.filter(d => d.carried);
  const row = ({ d, at }, note) => {
    const tick = at && el('input', { type: 'checkbox', checked: !picked.off.has(d.key), onchange: () => { tick.checked ? picked.off.delete(d.key) : picked.off.add(d.key); again(); } }); if (tick) { tick.setAttribute('aria-label', `Show ${d.name} on the map`); tick.title = 'Show on the map'; tick.dataset.key = d.key; }
    return el('div', { className: 'dev' }, ...(tick ? [el('label', {}, tick)] : []), el('button', { onclick: () => inspect(d.key) }, el('b', { textContent: d.name }), el('span', { textContent: `${d.top.rssi} dBm` }), el('small', { textContent: note ?? (at ? `Probably ${near(at.p)}` : `Loudest ${near(d.top.p)}`) })));
  };
  box.replaceChildren(el('p', { textContent: all.length ? 'Heard on your network. Quiet ones may be missing. Choose one to see more or to name it.' : 'Nothing else was heard on your network.' }),
    ...(placed.length ? [el('div', { className: 'group' }, el('button', { textContent: 'Show all', onclick: () => { picked.off.clear(); again(); } }), el('button', { textContent: 'Show none', onclick: () => { for (const { d } of placed) picked.off.add(d.key); again(); } })), ...placed.map(a => row(a))] : []),
    ...(lost.length ? [el('h3', { textContent: 'Heard, but too little to place' }), ...lost.map(a => row(a))] : []),
    ...(gone.length ? [el('details', { open: wide ?? false }, el('summary', { textContent: `Left out: ${gone.length} you had with you` }), ...gone.map(d => row({ d }, WHY[d.why])))] : []));
  box.scrollTop = scroll; if (focus) box.querySelector(`input[data-key="${focus}"]`)?.focus();
}
const WHY = { mac: 'It switched networks whenever this Mac did', near: 'Just as loud wherever you went', said: 'You said it was with you' };
/** Everything known about one device. */
function about(d, box) {
  const key = 'device:' + d.key, on = state.metric === 'one' && state.one === key, at = d.carried ? null : placeOf(key), name = el('h2', { textContent: d.name }), levelsOf = d.at.map(h => h.rssi).sort((a, b) => a - b);
  edit(name, 'Device name', () => d.name, v => { for (const t of [d, whole.found.find(o => o.key === d.key)]) if (t) { t.name = v; t.named = true; } (data.devices ??= {})[d.key] = v; for (const [k, t] of tagged) if (t !== whole) tagged.delete(k); window.webkit?.messageHandlers?.names?.postMessage(JSON.stringify({ device: d.key, name: v })); build(); buttons(); recolor(); });
  // The usual strength in each room the user passed through.
  const rooms = new Map(); for (const h of d.at) { const r = near(h.p), l = rooms.get(r) ?? []; l.push(h.rssi); rooms.set(r, l); }
  const loud = [...rooms].map(([r, l]) => [r, l.sort((a, b) => a - b)[l.length >> 1]]).sort((a, b) => b[1] - a[1]).slice(0, 4), through = [...new Set(d.at.map(h => h.bssid))], walks = data.surveys.filter(s => s.heard?.some(h => h.device === d.key)).length;
  const facts = [
    ['Where', d.carried ? `${WHY[d.why]}, so it is left off the map` : at ? `Probably ${near(at.p)}, give or take ${Math.round(at.within)} m${at.level || levels.length < 2 ? '' : ', maybe on another floor'}` : 'Not enough readings to tell'],
    ['Signal', `${levelsOf[0]} to ${levelsOf.at(-1)} dBm, usually ${levelsOf[levelsOf.length >> 1]}`],
    ['Bands', d.bands.map(b => `${b} GHz`).join(', ')],
    ['Access point', through.map(b => `ID ${b.slice(-5)}`).join(', ')],
    ['Heard', `${d.at.length} times${data.surveys.length > 1 ? `, on ${walks} of ${data.surveys.length} walks` : ''}`],
    // The second digit of an address says whether the device made it up.
    ['Address', d.key], ['Address type', '26ae'.includes(d.key[1]) ? 'Private. The device made it up, so it says nothing about the maker, and it can change' : 'Built in, so it stays the same'],
  ];
  const say = v => { picked.say[d.key] = v; if (v && state.one === key) state.one = ''; keep(); tagged.clear(); survey = pick(whole.id); setup(false); };
  const scroll = box.dataset.of === d.key ? box.scrollTop : 0; box.dataset.of = d.key;
  box.replaceChildren(el('button', { className: 'up', textContent: '\u2039 All devices', onclick: () => inspect('') }), name,
    el('div', { className: 'does' }, el('button', { textContent: on ? 'Hide its signal' : 'Show its signal', onclick: () => { if (on) { state.one = ''; state.metric = 'signal'; land(); build(); refresh('metric'); } else only(key); } }), el('button', { textContent: 'Rename', onclick: () => name.click() }), el('button', { textContent: d.carried ? 'It was not with me' : 'I had it with me', onclick: () => say(!d.carried) })),
    el('dl', {}, ...facts.flatMap(([k, v]) => [el('dt', { textContent: k }), el('dd', { textContent: v })])),
    el('h3', { textContent: 'Loudest' }), ...loud.map(([r, v]) => { const bar = el('i'); bar.style.width = `${Math.max(4, Math.min(100, (v + 95) / .65))}%`; return el('div', { className: 'loud' }, el('span', { textContent: r[0].toUpperCase() + r.slice(1) }), el('span', { textContent: `${v} dBm` }), bar); }));
  box.scrollTop = scroll;
}
const moved = r => r.kind === 'band' ? `Switched from ${r.from.band} to ${r.to.band} GHz` : `${r.sure ? 'Moved' : 'Probably moved'} to another access point`;
const cost = r => [`Signal ${r.from.rssi ?? '?'} before, ${r.to.rssi ?? '?'} dBm after`, ...(r.kind === 'ap' && r.sure ? [`${r.from.bssid.slice(-5)} to ${r.to.bssid.slice(-5)}, now ${r.to.band} GHz`] : []), r.lost ? `${r.lost} ping${r.lost > 1 ? 's' : ''} lost` : 'No dropout'];
function roaming() {
  const box = $('roaming'); if (away(box, 'roam')) return;
  const list = whole.roams.filter(r => state.level < 0 || levelOf(levels, r.p[1]) === state.level), ap = list.filter(r => r.kind === 'ap');
  // Holding on past this point means a device stays on a far access point when a nearer one would do.
  const late = ap.filter(r => r.from.rssi < -75).length;
  box.replaceChildren(el('p', { textContent: `${ap.length} move${ap.length === 1 ? '' : 's'} between access points, ${list.length - ap.length} between bands.` }),
    ...(late ? [el('p', { className: 'say', textContent: `${late} time${late > 1 ? 's' : ''} it held on until the signal was below −75 dBm. Lowering the access points' power, or turning on 802.11k and 802.11v, helps it move sooner.` })] : []),
    ...list.map(r => el('div', { className: 'move' }, el('b', { textContent: moved(r) }), el('small', { textContent: `${near(r.p)}. ${cost(r).join('. ')}.` }))));
}
function apply() {
  try { localStorage.off = JSON.stringify({ boxes: [...off.boxes], names: [...off.names] }); } catch {}
  const focus = document.activeElement?.dataset?.key, list = [...document.querySelectorAll('#networks input')].indexOf(document.activeElement);
  survey = without(whole, off); if (state.one) { if (!state.one.startsWith('device:') && !BANDS.some(b => some('one', b))) state.one = ''; if (state.metric === 'one') land(); build(); buttons(); } recolor(); channels(); networks();
  if (focus != null) document.querySelectorAll('#networks input')[list]?.focus();
}

const TOGGLES = ['path', 'spots', 'moves', 'names', 'stuff', 'devices', 'centre', 'deep', 'lineup'];
const some = (k, b) => METRICS[k].from(survey, b).some(([p, v]) => p && Number.isFinite(v));
/** Views and bands this walk has readings for. While there are none yet, all of them. */
const views = () => { const l = Object.keys(METRICS).filter(k => METRICS[k].band ? BANDS.some(b => some(k, b)) : some(k)); return l.length ? l : Object.keys(METRICS).filter(k => k !== 'one'); };
/** All bands together only means something where they were measured together: at all-band scans, or in joined walks. */
const mixes = () => heardOn().length > 1 && (survey.id === 'all' || survey.matched?.length > 1 || survey.stops.some(s => s.nets.length) || !survey.live.length);
const busiest = l => l.map(b => [survey.live.filter(q => q.band === b).length, b]).sort((a, b) => b[0] - a[0])[0][1];
const heardOn = () => { const l = BANDS.filter(b => some(state.metric, b)); return l.length ? l : BANDS; };
function buttons() {
  const options = (id, list, value) => $(id).replaceChildren(...list.map(([v, t]) => el('option', { value: v, textContent: t, selected: v === value })));
  // The view on show stays listed even when switching networks off emptied it, so the menu never names another one.
  options('metric', Object.keys(METRICS).filter((v => k => v.includes(k) || k === state.metric)(views())).map(k => [k, k === 'one' ? titleOf(state.one) : METRICS[k].name]), state.metric);
  // Each device has a map of its own, listed under the usual views.
  if (shown() && inHouse().length) $('metric').append(el('optgroup', { label: 'Devices' }, ...inHouse().filter(d => state.one !== 'device:' + d.key).map(d => el('option', { value: 'device:' + d.key, textContent: d.name }))));
  options('level', [[-1, 'All floors'], ...levels.map((_, n) => [n, levelName(n)])], state.level); $('level').hidden = levels.length < 2;
  const on = state.band === 'rgb' && !mixed() ? band() : state.band, bands = heardOn(), list = [...(state.metric === 'signal' && mixes() ? [['rgb', 'All']] : []), ...bands.map(b => [b, b])];
  $('band').replaceChildren(...list.map(([v, t]) => { const b = el('button', { textContent: t, title: v === 'rgb' ? 'All bands' : `${t} GHz`, onclick: () => { state.band = v; refresh('band'); } }); b.setAttribute('aria-label', b.title); b.setAttribute('aria-pressed', on === v); return b; }));
  $('band').hidden = !METRICS[state.metric].band;
  for (const k of TOGGLES) $(k).setAttribute('aria-pressed', state[k]);
  $('devices').hidden = !whole.found.length; $('lineup').hidden = !data.crooked; $('moves').hidden = !whole.roams.length;
  options('mode', [['map', 'Map'], ['cut', 'Cutaway']], state.cut ? 'cut' : 'map');
  const now = panel(), tabs = has(); document.body.classList.toggle('chan', !!now); $('side').inert = !now; $('slide').hidden = !tabs.length; $('slide').setAttribute('aria-pressed', !!now);
  $('tabs').replaceChildren(...tabs.map(k => { const b = el('button', { textContent: PANELS[k], onclick: () => slide(k) }); b.setAttribute('aria-pressed', k === (now ?? tab)); return b; }));
}
/** Panels this walk has something for. */
const has = () => Object.keys(PANELS).filter(k => ({ devs: whole.found.length, chan: anyNets(), nets: anyNets(), roam: whole.roams.length })[k]);
const anyNets = () => [...whole.stops, ...whole.sweeps].some(s => s.nets.length);
/** Moves off a view or band this walk has nothing for. */
function land() {
  if (!views().includes(state.metric)) state.metric = views()[0];
  const b = heardOn(); if (METRICS[state.metric].band && (state.band === 'rgb' && state.metric === 'signal' ? !mixes() : !b.includes(band()))) state.band = busiest(b);
}
function refresh(key) { land(); buttons(); if (key === 'metric' || key === 'band') recolor(); else arrange(); if (key === 'metric') devs(); if (key === 'level' || key === 'mode') { channels(); networks(); roaming(); devs(); } }
$('metric').onchange = e => { const v = e.target.value; if (v.startsWith('device:')) return only(v); const was = state.metric; state.metric = v; if (was === 'one' || v === 'one') build(); refresh('metric'); };
$('level').onchange = e => { state.level = +e.target.value; refresh('level'); };
$('mode').onchange = e => { state.cut = e.target.value === 'cut'; refresh('cut'); size(); };
/** Brings the sidebar out with one of its panels, or puts it away. */
let tab = 'devs';
function slide(k) {
  const was = shown(), list = state.devs; for (const o in PANELS) state[o] = o === k; if (k) tab = k;
  if (was !== shown() || state.dev && list !== state.devs) { if (!shown() && state.one.startsWith('device:')) state.one = ''; land(); build(); recolor(); }
  refresh('mode'); size();
}
$('slide').onclick = () => slide(panel() ? null : has().includes(tab) ? tab : has()[0]);
$('shut').onclick = () => { slide(null); $('slide').focus(); };
/** Opens the page of one device. Without a device, the list. */
function inspect(key) { state.dev = key; if (!state.devs) return slide('devs'); build(); recolor(); devs(); $('devs').scrollTop = 0; }
for (const k of TOGGLES) $(k).onclick = () => {
  state[k] = !state[k];
  if (k === 'centre' || k === 'deep' || k === 'lineup') try { localStorage[k] = state[k]; } catch {}
  if (k === 'devices') { if (!shown() && state.one.startsWith('device:')) state.one = ''; land(); build(); recolor(); }
  if (k === 'lineup') return show(data.saved ?? data, false);
  if (k === 'deep') lens(); refresh(k); size();
};
const menu = $('options');
/** Closes the menu if it is open, otherwise goes back to the plain map, so one step back never does both. */
const back = wasOpen => { if (wasOpen) menu.open = false; else if (levels && state.cut) { state.cut = false; refresh('cut'); size(); } };
// A click leaves the sidebar alone, because the map is used along with it.
addEventListener('keydown', e => { if (e.key !== 'Escape') return; if (menu.open || !panel() || !levels) back(menu.open); else if (state.devs && state.dev) inspect(''); else slide(null); });
// A click on the map steps back. A drag turns the view and changes nothing else.
let press;
$('view').addEventListener('pointerdown', e => { press = { x: e.clientX, y: e.clientY, open: menu.open }; });
$('view').addEventListener('click', e => { if (press && Math.hypot(e.clientX - press.x, e.clientY - press.y) < 6) back(press.open); });
addEventListener('pointerdown', e => { if (!menu.contains(e.target)) menu.open = false; });
$('axis').onclick = () => { state.axis ^= 1; arrange(); };
$('spread').oninput = $('cutpos').oninput = arrange;
$('survey').onchange = e => { survey = pick(e.target.value); setup(false); };

const tagged = new Map();   // walks prepared since the last load
function prepare(s) { const t = tag({ ...s, roams: s.roams ?? roams(s.live) }); return { ...t, found: devices(t.heard ?? [], data.devices, { ...close(), say: picked.say }) }; }
/** Devices that went along on some walk and stayed put on none, and which of them is the Mac. */
let went; const close = () => {
  if (went?.of !== data) {
    const told = data.surveys.map(s => [...wentAlong(match(s).heard ?? [])]).flat(), stays = new Set(told.filter(([, v]) => !v).map(([k]) => k)), all = [...new Set(told.filter(([, v]) => v).map(([k]) => k))];
    went = { of: data, near: all.filter(k => !stays.has(k)), mac: data.surveys.map(s => s.phone ? null : itself(s, all)).find(Boolean) ?? null };
  }
  return went;
};
function setup(frame) {
  const s = survey ?? { id: '', live: [], stops: [], path: [], aps: [], ownNames: [] };
  if (!tagged.has(s.id)) tagged.set(s.id, prepare(s)); whole = tagged.get(s.id); survey = without(whole, off);
  levels = storeys(data.house); box = bounds(levels, survey.path);
  if (state.level >= levels.length) state.level = -1;
  const open = side();
  if (!whole.found.some(d => d.key === state.dev)) state.dev = '';
  const p = panel(); if (p && !has().includes(p)) { state[p] = false; const next = has()[0]; if (next) state[tab = next] = true; }
  if (!shown() && state.one.startsWith('device:')) state.one = '';
  if (side() !== open) size();
  land(); build(); buttons(); recolor(); channels(); networks(); roaming(); devs();
  if (frame) fit();
  // If the page has to load again, it comes back on the same walk.
  if (!data.demo && survey?.id) try { history.replaceState(null, '', `?walk=${survey.id}`); } catch {}
}
/** The corners of the floors on show, and the middle of them. */
function extent() {
  const gap = +$('spread').value, pts = levels.flatMap((l, n) => state.level >= 0 && state.level !== n ? [] : (l.floors.length ? l.floors.flat() : [[box.x0, box.z0], [box.x1, box.z1]]).flatMap(([x, z]) => [l.y, l.top].map(y => new THREE.Vector3(x, y + n * gap, z))));
  return { pts, middle: new THREE.Box3().setFromPoints(pts).getCenter(new THREE.Vector3()) };
}
/** Keeps the view turning around the middle of the map, from the same side and distance. Off, it can be dragged anywhere. */
function centre() {
  orbit.enablePan = !state.centre; if (!state.centre) return;
  const by = extent().middle.sub(orbit.target); orbit.target.add(by); camera.position.add(by); orbit.update();
}
/** Places the camera on one side of the turning point, showing as much as perspective does from `d` metres. */
function aim(dir, d) {
  if (camera === flat) { flat.zoom = 1 / (d * TAN); flat.updateProjectionMatrix(); d = AWAY; }
  camera.position.copy(orbit.target).addScaledVector(dir, d); orbit.update(); redraw();
}
/** Swaps between flat and perspective, from the same side and at the same size. */
function lens() {
  const dir = camera.position.clone().sub(orbit.target), d = camera === flat ? 1 / (flat.zoom * TAN) : dir.length();
  orbit.object = camera = state.deep ? deep : flat; aim(dir.normalize(), d);
}
/** Moves the camera so the house fills the space the toolbar and panels leave free. */
function fit() {
  const { pts, middle: c } = extent(), dir = new THREE.Vector3(1, 1, 1).normalize();   // isometric
  const wide = 1 - (side() ? 420 : 80) / innerWidth, high = 1 - (state.cut ? 340 : 130) / innerHeight, aspect = innerWidth / innerHeight;
  const right = new THREE.Vector3().crossVectors(camera.up, dir).normalize(), up = new THREE.Vector3().crossVectors(dir, right);
  let d = 20;
  // Perspective shifts the middle of the picture as the camera moves, so settle in a few rounds.
  for (let round = 0; round < 6; round++) {
    const at = pts.map(p => { const q = p.clone().sub(c), z = camera === flat ? d : d - q.dot(dir); return [q.dot(right) / z, q.dot(up) / z]; });
    let [x0, x1, y0, y1] = [0, 1].flatMap(k => [Math.min(...at.map(a => a[k])), Math.max(...at.map(a => a[k]))]);
    // Turning around the true middle, so leave equal room on both sides instead of shifting it.
    if (state.centre) { x1 = Math.max(x1, -x0); x0 = -x1; y1 = Math.max(y1, -y0); y0 = -y1; }
    c.addScaledVector(right, (x0 + x1) / 2 * d).addScaledVector(up, (y0 + y1) / 2 * d);
    d *= Math.max((x1 - x0) / 2 / (TAN * aspect * wide), (y1 - y0) / 2 / (TAN * high));
    if (!(d > 3)) d = 3;
  }
  orbit.target.copy(c); aim(dir, d);
}

/** One walk, or all of them joined when they were walked band by band. */
const pick = id => id === 'all' && data.surveys.length > 1 ? combine(data.surveys) : data.surveys.find(s => s.id === id);
/** The scan with its floors lined up. While it is still being made it stays as it is, because it would jump with every room. */
function straight(d) {
  if (!d.house || d.live) return d;
  const p = plan(d.house, d.surveys); return !p.any ? d : state.lineup ? { ...lined(d, p), turns: p, saved: d, crooked: true } : { ...d, saved: d, crooked: true };
}
function show(d, frame) {
  const keep = survey?.id; d = data = straight(d); window.here(sent); tagged.clear(); $('demo').hidden = !d.demo;
  $('empty').hidden = !!d.house; if (!d.house) { clear(); levels = survey = at = null; redraw(); return; }
  survey = pick(keep) ?? (d.surveys[0]?.band ? pick('all') : null) ?? d.surveys[0];
  $('survey').hidden = d.surveys.length < 2; $('survey').replaceChildren(...(d.surveys.length > 1 ? [{ id: 'all', name: 'All walks together' }] : []).concat(d.surveys).map(s => el('option', { value: s.id, textContent: s.name, selected: s.id === survey?.id })));
  setup(frame);
}
$('showdemo').onclick = () => show(demoData(), true);

/** The Mac app calls this after saving. Pass an id to switch to that walk. */
let loading, turn = 0, next;
window.reloadMap = id => { next = id ?? next; return loading = load(++turn); };
async function load(mine) {
  const r = await fetch('data/index.json').catch(() => null); if (!r?.ok && data) throw Error('no data');   // keep the map that is there
  const d = r?.ok ? await r.json() : { house: null, surveys: [] };
  if (mine !== turn) return loading;   // something newer was saved meanwhile
  const id = next; next = undefined;
  if (data?.demo && !d.house) return;
  const first = !data?.house || data.demo || data.house.id !== d.house?.id; if (first) touched = false;
  // A house still being scanned grows, so keep it in frame until the user takes over.
  if (id) survey = { id }; show(d, first || (d.live && !touched));
  if (d.house) renderer.render(scene, camera);   // an off-screen page gets no frames, so load the picture onto the graphics chip now
}
/** Shows a walk that is already loaded. The phone calls this when the map opens. */
window.openWalk = id => { if (!data?.house) survey = { id }; else if (id && id !== survey?.id && pick(id)) { survey = pick(id); $('survey').value = id; setup(false); } };
window.pickMap = o => { Object.assign(state, o); refresh('metric'); channels(); };
size(); warm(renderer).catch(() => {});   // only a head start: without it the first painting prepares the shader itself
const asked = new URLSearchParams(location.search);
if (asked.has('walk')) survey = { id: asked.get('walk') };
if (asked.has('demo')) show(demoData(), true); else await window.reloadMap();
document.body.dataset.ready = '1'; window.mapDrawn?.();
