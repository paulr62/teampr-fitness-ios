const assert = require('assert');
const {ctx, call, setup, isoDaysAgo} = require('./host.js');
setup();

// Each case gets its own stretch of days so their histories don't overlap.
const get = iso => { const r = call('getReadiness', [iso]); assert.ok(r.ok, r.error); return r.result; };
const feed = day => { const r = call('ingestHealth', [day]); assert.ok(r.ok, r.error); };
const usual = {sleepHours: 7.5, hrv: 50, restingHR: 55, exerciseMinutes: 30};
function scenario(end, today, yesterday, days) {
  for (let i = 1; i <= (days === undefined ? 20 : days); i++) {
    feed(Object.assign({date: isoDaysAgo(end + i)}, usual, i === 1 ? yesterday : null));
  }
  if (today) feed(Object.assign({date: isoDaysAgo(end)}, today));
  return get(isoDaysAgo(end));
}
const factor = (r, key) => r.factors.find(f => f.key === key);

// No data at all.
let r = get(isoDaysAgo(900));
assert.strictEqual(r.enough, false);
assert.strictEqual(r.factors.length, 0);
assert.ok(/Apple Watch/.test(r.headline));

// Strength sheet missing: go.
r = scenario(1, {sleepHours: 8, hrv: 58, restingHR: 53});
assert.deepStrictEqual([r.enough, r.level, r.score], [true, 'go', 95]);
assert.deepStrictEqual([factor(r, 'sleep').effect, factor(r, 'hrv').effect, factor(r, 'rhr').effect, factor(r, 'load').effect], [1, 1, 1, 0]);
assert.strictEqual(factor(r, 'sleep').usual, 7.5);

// Steady.
r = scenario(60, {sleepHours: 6.8, hrv: 46, restingHR: 57});
assert.deepStrictEqual([r.level, r.score], ['steady', 70]);

// Easy.
r = scenario(120, {sleepHours: 5.2, hrv: 40, restingHR: 62}, {exerciseMinutes: 75});
assert.deepStrictEqual([r.level, r.score], ['easy', 20]);
assert.strictEqual(r.headline, 'Take it easier today');
assert.ok(/Sleep was short/.test(r.detail), r.detail);

// HRV missing today and yesterday: still works from two signals.
r = scenario(180, {sleepHours: 8, restingHR: 55}, {hrv: null});
assert.strictEqual(r.enough, true);
assert.strictEqual(factor(r, 'hrv'), undefined);
assert.strictEqual(r.score, 85);

// HRV and resting heart rate fall back to the day before.
r = scenario(240, {sleepHours: 8}, {hrv: 30, restingHR: 70});
assert.strictEqual(factor(r, 'hrv').value, 30);
assert.strictEqual(factor(r, 'rhr').effect, -1);

// Too little history, and only one signal today.
r = scenario(300, {sleepHours: 8, hrv: 50, restingHR: 55}, null, 9);
assert.strictEqual(r.enough, false);
assert.strictEqual(r.factors.length, 3);
r = scenario(360, {sleepHours: 8}, {hrv: null, restingHR: null});
assert.strictEqual(r.enough, false);

// Strength sets yesterday count as a heavy day.
const ss = ctx.SpreadsheetApp.getActiveSpreadsheet();
const sheet = ss.getSheetByName('Strength') || ss.insertSheet('Strength');
sheet.appendRow(['Date', 'Exercise']);
sheet.appendRow([isoDaysAgo(421), 'Back squat']);
ctx.__saveStore();
r = scenario(420, {sleepHours: 8, hrv: 58, restingHR: 53});
assert.strictEqual(r.score, 90);
assert.deepStrictEqual([factor(r, 'load').label, factor(r, 'load').effect], ['Strength yesterday', -1]);

// Bad input.
for (const bad of ['not a date', '2026-13-45']) {
  const res = call('getReadiness', [bad]);
  assert.strictEqual(res.ok, false, bad);
  assert.ok(/Invalid date/.test(res.error), res.error);
}
assert.ok(call('getReadiness', []).ok);
console.log('readiness ok');
