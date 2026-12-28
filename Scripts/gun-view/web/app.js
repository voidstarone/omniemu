import { Room } from './scene.js';

const COLORS = { 1: '#ff5fa2', 2: '#4aa8ff' };
const BUTTONS = ['trigger', 'side/pedal', 'magazine'];
const STORAGE_KEY = 'gun-view-settings';
const DEFAULTS = {
  inches: 55, aspect: 1.7778, tvHeight: 1.2,
  x1: -0.4, y1: 1.3, z1: 2, x2: 0.4, y2: 1.3, z2: 2,
};

let settings = { ...DEFAULTS };
try { Object.assign(settings, JSON.parse(localStorage.getItem(STORAGE_KEY))); } catch { /* keep the defaults */ }

const cards = Object.fromEntries(Object.entries(COLORS).map(([player, color]) => {
  const card = document.createElement('section');
  card.innerHTML = `
    <h2 style="color:${color}">Gun ${player} <span data-out="status"></span></h2>
    <dl>
      <dt>Aim, % of screen</dt><dd data-out="aim"></dd>
      <dt>Aim, raw</dt><dd data-out="counts"></dd>
      <dt>Held</dt><dd data-out="held"></dd>
      <dt>Shots</dt><dd data-out="shots"></dd>
      <dt>Reports per second</dt><dd data-out="rate"></dd>
    </dl>
    <p class="raw" data-out="raw"></p>
    <label>Right of TV centre, m <input type="number" step="0.05" data-setting="x${player}"></label>
    <label>Height, m <input type="number" step="0.05" min="0" data-setting="y${player}"></label>
    <label>Distance from TV, m <input type="number" step="0.05" min="0.1" data-setting="z${player}"></label>`;
  document.getElementById('guns').append(card);
  return [player, Object.fromEntries([...card.querySelectorAll('[data-out]')].map(node => [node.dataset.out, node]))];
}));

const room = new Room(document.getElementById('view'), COLORS);
const inputs = [...document.querySelectorAll('[data-setting]')];

function applySettings() {
  for (const input of inputs) input.value = settings[input.dataset.setting];
  room.setTV(settings);
}
for (const input of inputs) {
  input.addEventListener('change', () => {
    const value = parseFloat(input.value);
    if (Number.isFinite(value) && input.checkValidity()) settings[input.dataset.setting] = value;
    localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
    applySettings();
  });
}
document.getElementById('reset').addEventListener('click', () => {
  settings = { ...DEFAULTS };
  localStorage.removeItem(STORAGE_KEY);
  applySettings();
  room.resetCamera();
});
applySettings();

function status(gun) {
  if (!gun.connected) return 'not connected';
  if (gun.age === null) return 'no reports yet';
  // A gun held still sends nothing, so silence is not an error.
  if (gun.age > 1) return `quiet for ${Math.floor(gun.age)} s`;
  return gun.atEdge ? 'at the edge of its range' : 'live';
}

function describe(gun, out) {
  out.status.textContent = status(gun);
  out.aim.textContent = gun.aim ? gun.aim.map(value => (value * 100).toFixed(1)).join(', ') : '–';
  out.counts.textContent = gun.counts ? gun.counts.join(', ') : '–';
  out.held.textContent = BUTTONS.filter((_, bit) => gun.buttons & (1 << bit)).join(', ') || '–';
  out.shots.textContent = gun.shots;
  out.rate.textContent = gun.rate;
  out.raw.textContent = Object.values(gun.raw).join('\n');
}

const banner = document.getElementById('banner');
let latest = null;
const events = new EventSource('/events');
events.onmessage = event => { latest = JSON.parse(event.data); };
events.onerror = () => { banner.textContent = 'Lost the gun view program. Is it still running?'; };

function frame() {
  if (latest) {
    banner.textContent = latest.error ?? (latest.demo ? 'Demo: these guns are made up' : '');
    for (const [player, gun] of Object.entries(latest.guns)) {
      describe(gun, cards[player]);
      room.setGun(player, gun, { x: settings[`x${player}`], y: settings[`y${player}`], z: settings[`z${player}`] });
    }
    latest = null;
  }
  room.render();
  requestAnimationFrame(frame);
}
frame();
