// Runs the phone's JavaScript (shim, Code.js, then every other Sources/Runtime/*.js in name
// order, exactly like the app) under Node with an in-memory store.
// Use: const {ctx, call, setup} = require('./host.js');
const crypto = require('crypto'), fs = require('fs'), vm = require('vm'), path = require('path');
const RT = path.join(__dirname, '..', '..', 'Sources', 'Runtime');
let saved = null; const props = {};
const MON = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
const DAY = ['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
function fmt(ms, tz, f) {
  const d = new Date(ms); const p = n => String(n).padStart(2, '0');
  return f.replace(/yyyy|yy|MMMM|MMM|MM|dd|d|HH|mm|ss|EEEE|EEE/g, t => ({yyyy: d.getFullYear(), yy: p(d.getFullYear() % 100),
    MMMM: MON[d.getMonth()], MMM: MON[d.getMonth()], MM: p(d.getMonth() + 1), dd: p(d.getDate()), d: d.getDate(),
    HH: p(d.getHours()), mm: p(d.getMinutes()), ss: p(d.getSeconds()), EEEE: DAY[d.getDay()], EEE: DAY[d.getDay()].slice(0, 3)})[t]);
}
const host = {
  log: s => console.log('[js]', s), load: () => saved, save: s => { saved = s }, timeZone: () => 'Europe/London',
  formatDate: fmt,
  parseDate: s => { const m = s.match(/(\d+)-(\d+)-(\d+) (\d+):(\d+)/); return new Date(+m[1], m[2] - 1, +m[3], +m[4], +m[5]).getTime() },
  uuid: () => crypto.randomUUID(), sleep: () => {},
  md5: s => crypto.createHash('md5').update(s, 'utf8').digest('hex'),
  getProp: k => props[k] || '', setProp: (k, v) => { props[k] = v },
  fetch: (u, o) => JSON.stringify({error: 'offline test: ' + u}), makePdf: (h, n) => 'file:///tmp/' + n,
};
const ctx = {__host: host}; vm.createContext(ctx);
const modules = fs.readdirSync(RT).filter(f => f.endsWith('.js') && f !== 'AppsScriptShim.js' && f !== 'Code.js').sort();
for (const f of ['AppsScriptShim.js', 'Code.js', ...modules]) vm.runInContext(fs.readFileSync(path.join(RT, f), 'utf8'), ctx, {filename: f});
const call = (fn, args) => JSON.parse(ctx.__call(fn, JSON.stringify(args || [])));
// A test user: 6 ft 3, 222 lb, goal 196 lb.
const setup = (extra) => ctx.__setupNewUser(JSON.stringify(Object.assign({feet: 6, inches: 3, gender: 'Male', activity: 1.375,
  weightLbs: 222, startWeight: 222, goalWeight: 196, age: 50, deficit: 500, plan: 'lose', pace: 'moderate'}, extra || {})));
const isoDaysAgo = n => { const d = new Date(); d.setDate(d.getDate() - n); return d.toISOString().slice(0, 10); };
module.exports = {ctx, call, setup, isoDaysAgo};
