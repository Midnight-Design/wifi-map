// A made-up two-storey house with physics we chose, for the demo and the tests.
import { storeys, wallsBetween, levelOf } from './field.js';

const H = 2.5, UP = 2.8;
const wall = (x0, z0, x1, z1, y = 0, kind = 'wall', y0 = 0, h = H) => {
  const w = Math.hypot(x1 - x0, z1 - z0), ux = (x1 - x0) / w, uz = (z1 - z0) / w;
  return { kind, w, h, m: [ux, 0, uz, 0, 0, 1, 0, 0, -uz, 0, ux, 0, (x0 + x1) / 2, y + y0 + h / 2, (z0 + z1) / 2, 1] };
};
const rect = (x0, z0, x1, z1, y) => ({ pts: [[x0, y, z0], [x1, y, z0], [x1, y, z1], [x0, y, z1]] });
const item = (kind, x, z, y, w, h, d) => ({ kind, size: [w, h, d], m: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y + h / 2, z, 1] });

export const demoHouse = {
  id: 'demo', scanned: 0,
  surfaces: [
    wall(0, 0, 12, 0), wall(12, 0, 12, 9), wall(12, 9, 0, 9), wall(0, 9, 0, 0),
    wall(7, 0, 7, 5), wall(7, 5, 12, 5), wall(0, 5.5, 4.5, 5.5),
    wall(7, 2, 7, 3, 0, 'door', 0, 2.05), wall(9, 5, 10, 5, 0, 'door', 0, 2.05), wall(2.5, 5.5, 3.4, 5.5, 0, 'door', 0, 2.05),
    wall(1.5, 0, 4.5, 0, 0, 'window', .9, 1.2), wall(12, 6, 12, 8, 0, 'window', .9, 1.2), wall(5, 9, 6, 9, 0, 'door', 0, 2.05),
    wall(0, 0, 12, 0, UP), wall(12, 0, 12, 9, UP), wall(12, 9, 0, 9, UP), wall(0, 9, 0, 0, UP),
    wall(5, 0, 5, 4, UP), wall(0, 4, 8, 4, UP), wall(8, 0, 8, 9, UP), wall(4, 5.5, 4, 9, UP), wall(0, 5.5, 4, 5.5, UP),
    wall(3.5, 4, 4.4, 4, UP, 'door', 0, 2.05), wall(6, 4, 6.9, 4, UP, 'door', 0, 2.05), wall(8, 4.4, 8, 5.3, UP, 'door', 0, 2.05), wall(2.8, 5.5, 3.7, 5.5, UP, 'door', 0, 2.05),
    wall(1, 0, 3, 0, UP, 'window', .9, 1.2), wall(12, 2, 12, 4, UP, 'window', .9, 1.2),
  ],
  floors: [rect(0, 0, 12, 9, 0), rect(0, 0, 12, 9, UP)],
  furniture: [item('sofa', 3, 1.2, 0, 2.2, .8, .9), item('table', 9.5, 2.5, 0, 1.6, .75, .9), item('stairs', 5.8, 7, 0, 1, 2.6, 2.6),
    item('bed', 2.2, 1.4, UP, 1.6, .5, 2), item('bed', 10.4, 1.5, UP, 1.6, .5, 2), item('table', 10.8, 7.8, UP, 1.4, .75, .7)],
  rooms: [{ name: 'Living room', p: [3.4, 0, 3] }, { name: 'Kitchen', p: [9.5, 0, 3.6] }, { name: 'Dining room', p: [9.4, 0, 7] }, { name: 'Office', p: [2, 0, 7.3] },
    { name: 'Bedroom', p: [2.4, UP, 2.8] }, { name: 'Bathroom', p: [6.5, UP, 2] }, { name: 'Main bedroom', p: [10, UP, 4.5] }, { name: 'Bedroom', p: [2, UP, 7.4] }],
};

const AP = [1.2, 1.4, 1];
const BANDS = { '2.4': [-28, 5, 12], '5': [-33, 8, 18], '6': [-35, 11, 22] };  // at 1 m, per wall, per floor

let seed = 7;
const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647 - 0.5;

export function truth(levels, band, [x, y, z]) {
  const [ref, perWall, perFloor] = BANDS[band];
  const l = levelOf(levels, y), d = Math.max(1, Math.hypot(x - AP[0], y - AP[1], z - AP[2]));
  return Math.max(-94, ref - 28 * Math.log10(d) - perWall * wallsBetween(levels[l], AP[0], AP[2], x, z) - perFloor * l);
}

export const DEVICES = [{ id: '3c:00:00:00:00:01', name: 'TV', band: '5', p: [3.5, .8, .5] }, { id: '3c:00:00:00:00:02', name: 'Printer', band: '2.4', p: [2, .8, 8] }, { id: '3c:00:00:00:00:03', name: 'Laptop', band: '5', p: [10.8, UP + .8, 7.6] }];

const ROUTES = [
  [[1, 3], [5.8, 1.5], [5.8, 4.5], [2, 4.5], [6, 2.5], [8, 2.5], [11, 1], [11, 4], [9.5, 4.2], [9.5, 6], [11, 8], [7.5, 8], [7, 6], [4.8, 5], [2.9, 4.8], [2.9, 6.5], [1, 8]],
  [[7, 8], [7, 4.8], [3.9, 4.6], [3.9, 3], [1, 3], [3.9, 3], [3.9, 4.7], [6.4, 4.7], [6.4, 1], [6.4, 4.8], [9, 4.8], [11, 3.5], [11, 6.5], [9, 6.5]],
];

export function demoData() {
  seed = 7;
  const levels = storeys(demoHouse), live = [], stops = [], path = [];
  const near = [['Neighbor A', '5', 157, 80, [15, 4, 6], -36], ['Neighbor B', '5', 149, 80, [-4, 1, 4], -48], ['Neighbor C', '2.4', 6, 20, [14, 1, 0], -34],
    ['Neighbor D', '2.4', 1, 20, [-5, 2, 8], -38], ['Neighbor E', '2.4', 11, 20, [6, 1, 18], -40], ['Neighbor F', '6', 101, 160, [16, 3, 2], -40]];
  ROUTES.forEach((r, l) => {
    let since = 9;
    for (let i = 1; i < r.length; i++) {
      const [ax, az] = r[i - 1], [bx, bz] = r[i], n = Math.max(1, Math.round(Math.hypot(bx - ax, bz - az) / 0.4));
      for (let k = 0; k < n; k++) {
        const p = [ax + (bx - ax) * k / n, levels[l].y + 1.1, az + (bz - az) * k / n];
        path.push(p);
        const s6 = truth(levels, '6', p), band = s6 > -72 ? '6' : '5', rssi = Math.round(truth(levels, band, p) + rnd() * 4);
        const weak = Math.max(0, -62 - rssi);
        live.push({ t: live.length, p, rssi, noise: -92, tx: Math.max(30, 2400 + 30 * (rssi + 35)), ch: band === '6' ? 37 : 149, band, bssid: '02:11:22:33:44:5' + (band === '6' ? 6 : 5),
          rtt: 3 + weak * 1.5 + Math.abs(rnd()) * 4, sent: 10, lost: weak > 14 && rnd() > 0 ? 1 : 0 });
        if (++since > 6) {
          since = 0;
          const nets = ['2.4', '5', '6'].map((b, q) => ({ ssid: 'Home', bssid: '02:11:22:33:44:5' + [4, 5, 6][q], band: b, ch: [6, 149, 37][q], width: [20, 80, 160][q], rssi: Math.round(truth(levels, b, p) + rnd() * 3) }));
          nets.push({ ...nets[0], ssid: 'Home Guest', bssid: '06:11:22:33:44:54' });
          near.forEach(([ssid, band, ch, width, q, ref], n) => nets.push({ ssid, bssid: `aa:bb:cc:0${n}:00:01`, band, ch, width, rssi: Math.round(ref - 28 * Math.log10(Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2])) + rnd() * 4) }));
          stops.push({ p, t: live.length - 1, bssid: live.at(-1).bssid, nets: nets.filter(n => n.rssi > -92), down: Math.max(15, 900 + 22 * (rssi + 45)) });
        }
      }
    }
  });
  // A USB adapter along for the walk: every network about every three seconds, and three devices. It reads 4 dB low, as another antenna might.
  const heard = [];
  live.forEach(({ t, p }) => {
    if (t % 3 === 0) {
      for (const [b, ch, width, n, use] of [['2.4', 6, 20, 4, 41], ['5', 149, 80, 5, 18]]) heard.push({ t, p, sweep: t, bssid: '02:11:22:33:44:5' + n, ssid: 'Home', band: b, ch, width, busy: use, joined: 6, rssi: Math.round(truth(levels, b, p) + rnd() * 5) - 4 });
      near.forEach(([ssid, band, ch, width, q, ref], n) => { const v = Math.round(ref - 28 * Math.log10(Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2])) + rnd() * 5) - 4; if (band !== '6' && v > -90) heard.push({ t, p, sweep: t, ssid, bssid: `aa:bb:cc:0${n}:00:01`, band, ch, width, busy: 12 + n * 9, rssi: v }); });
    }
    DEVICES.forEach(({ id, band, p: q }, n) => { if ((t + n) % 4) return;
      const l = levelOf(levels, p[1]), d = Math.max(1, Math.hypot(p[0] - q[0], p[1] - q[1], p[2] - q[2])), v = Math.round(-38 - 28 * Math.log10(d) - 5 * wallsBetween(levels[l], q[0], q[2], p[0], p[2]) + rnd() * 6);
      if (v > -90) heard.push({ t, p, device: id, bssid: '02:11:22:33:44:5' + (band === '5' ? 5 : 4), band, ch: band === '5' ? 149 : 6, rssi: v }); });
  });
  return { devices: Object.fromEntries(DEVICES.map(d => [d.id, d.name])), house: demoHouse, surveys: [{ id: 'demo', name: 'Example walk', date: 0, house: 'demo', ownNames: ['Home'], live, stops, path, heard, aps: [{ name: 'Access point', p: AP }] }], demo: true };
}
