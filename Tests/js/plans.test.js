const assert = require('assert');
const {ctx, call, setup, isoDaysAgo} = require('./host.js');
setup();

const ok = (fn, args) => { const r = call(fn, args); assert.ok(r.ok, fn + ': ' + r.error); return r.result; };
const bad = (fn, args) => { const r = call(fn, args); assert.ok(!r.ok, fn + ' should fail for ' + JSON.stringify(args)); return r.error; };
const today = ctx.todayIso_();
const day = n => ctx.shiftIso_(today, n);
assert.ok(isoDaysAgo(0));

// Empty data
assert.strictEqual(ok('getActivePlan', [today]), null);
assert.strictEqual(ok('getActivePlan', []), null);
assert.strictEqual(ok('stopPlan'), true);
bad('markPlanSession', [1, 1, true]);

// Plans and schedules
const plans = ok('getPlans');
assert.deepStrictEqual(plans.map(p => p.id), ['strength-beginner', 'walking', 'couch-to-5k']);
assert.deepStrictEqual(plans.map(p => [p.weeks, p.perWeek, p.kind]), [[8, 3, 'strength'], [8, 5, 'walking'], [9, 3, 'running']]);
plans.forEach(p => {
  assert.ok(p.title && p.summary && p.level);
  const full = ok('getPlan', [p.id]);
  assert.strictEqual(full.schedule.length, p.weeks);
  full.schedule.forEach((w, i) => {
    assert.strictEqual(w.week, i + 1);
    assert.deepStrictEqual(w.sessions.map(s => s.n), Array.from({length: p.perWeek}, (_, k) => k + 1));
    w.sessions.forEach(s => {
      assert.ok(s.title && s.items.length);
      s.items.forEach(x => {
        if (p.kind === 'strength') assert.ok(x.exercise && x.sets >= 2 && x.sets <= 3 && x.reps > 0);
        else assert.ok(x.label && x.minutes > 0 && ['easy', 'brisk', 'run', 'walk'].includes(x.effort));
      });
    });
  });
});
const catalogue = ['Goblet squat', 'Back squat', 'Leg press', 'Lunge', 'Romanian deadlift', 'Deadlift', 'Glute bridge', 'Hip thrust',
  'Push-up', 'Bench press', 'Dumbbell bench press', 'Dumbbell row', 'Seated cable row', 'Lat pulldown', 'Pull-up', 'Overhead press',
  'Lateral raise', 'Bicep curl', 'Tricep extension', 'Plank', 'Dead bug', 'Calf raise'];
const strength = ok('getPlan', ['strength-beginner']).schedule;
strength.forEach(w => w.sessions.forEach(s => s.items.forEach(x => assert.ok(catalogue.includes(x.exercise), x.exercise))));
assert.deepStrictEqual(strength[0].sessions.map(s => s.title), ['Full body A', 'Full body B', 'Full body A']);
assert.strictEqual(strength[1].sessions[0].title, 'Full body B');
const mins = s => s.items.reduce((a, x) => a + x.minutes, 0);
const walking = ok('getPlan', ['walking']).schedule;
assert.ok(walking[0].sessions.every(s => mins(s) === 20));
assert.ok(walking[7].sessions.every(s => mins(s) === 45));
walking.forEach(w => w.sessions.forEach(s => assert.strictEqual(mins(s), mins(w.sessions[0]), 'week ' + w.week)));
const c25k = ok('getPlan', ['couch-to-5k']).schedule;
assert.deepStrictEqual(c25k[8].sessions[2].items.map(x => x.minutes), [5, 30]);

// Bad input
bad('getPlan', ['nope']);
bad('getPlan', []);
bad('startPlan', ['nope']);
bad('startPlan', ['walking', 'not a date']);
bad('startPlan', ['walking', '2026-02-31']);
bad('getActivePlan', ['rubbish']);
assert.strictEqual(ok('getActivePlan', [today]), null);

// Week calculation
let a = ok('startPlan', ['walking', today]);
assert.deepStrictEqual([a.id, a.week, a.weeks, a.done, a.total, a.finished], ['walking', 1, 8, 0, 40, false]);
assert.strictEqual(a.todaySession.n, 1);
assert.strictEqual(a.nextSession.n, 2);
assert.strictEqual(a.sessionsThisWeek.length, 5);
assert.strictEqual(a.upcoming[0].iso, today);
assert.strictEqual(ok('getActivePlan', [day(6)]).week, 1);
assert.strictEqual(ok('getActivePlan', [day(6)]).todaySession, null);
assert.strictEqual(ok('getActivePlan', [day(7)]).week, 2);
assert.strictEqual(ok('getActivePlan', [day(100)]).week, 8);
assert.strictEqual(ok('getActivePlan', [day(100)]).finished, true);
const before = ok('getActivePlan', [day(-3)]);
assert.strictEqual(before.week, 1);
assert.strictEqual(before.todaySession, null);
assert.strictEqual(before.nextSession.n, 1);

// Manual marking, and switching plans clears it
a = ok('markPlanSession', [1, 2, true]);
assert.strictEqual(a.done, 1);
assert.strictEqual(a.sessionsThisWeek[1].done, true);
a = ok('markPlanSession', [1, 2, true]);
assert.strictEqual(a.done, 1);
a = ok('markPlanSession', [1, 2, false]);
assert.strictEqual(a.done, 0);
ok('markPlanSession', [1, 1, true]);
bad('markPlanSession', [0, 1, true]);
bad('markPlanSession', [9, 1, true]);
bad('markPlanSession', [1, 6, true]);
bad('markPlanSession', [1.5, 1, true]);
bad('markPlanSession', [1, 1, 'yes']);
a = ok('startPlan', ['couch-to-5k']);
assert.deepStrictEqual([a.id, a.done, a.total, a.startIso], ['couch-to-5k', 0, 27, today]);

// Auto-tick from workouts (session is 25 min of intervals + warm-up 5 = 25 min; 80% = 20)
const at = (n, time) => day(n) + 'T' + (time || '10:00:00');
ok('startPlan', ['couch-to-5k', day(-6)]);
const len = mins(c25k[0].sessions[0]);
assert.strictEqual(len, 25);
ok('ingestHealth', [{workouts: [{start: at(-6), type: 'Running', durationMin: 19}]}]);
ok('ingestHealth', [{workouts: [{start: at(-5), type: 'Cycling', durationMin: 60}]}]);
assert.strictEqual(ok('getActivePlan', [today]).done, 0, 'too short or wrong type');
ok('ingestHealth', [{workouts: [{start: at(-4), type: 'Running', durationMin: 20}, {start: at(-4, '18:00:00'), type: 'Walking', durationMin: 40}]}]);
a = ok('getActivePlan', [today]);
assert.strictEqual(a.done, 1, 'one day ticks one session');
assert.deepStrictEqual(a.sessionsThisWeek.map(s => s.done), [false, true, false], 'planned day wins');
assert.strictEqual(ok('getActivePlan', [day(-5)]).done, 0, 'later workouts not counted');
ok('ingestHealth', [{workouts: [{start: at(-1), type: 'Walking', durationMin: 30}]}]);
assert.deepStrictEqual(ok('getActivePlan', [today]).sessionsThisWeek.map(s => s.done), [true, true, false]);
// Unticking does not move the day's workout to another session
a = ok('markPlanSession', [1, 2, false]);
assert.deepStrictEqual(a.sessionsThisWeek.map(s => s.done), [true, false, false]);

// Auto-tick from Strength rows
ok('stopPlan');
assert.strictEqual(ok('getActivePlan', [today]), null);
ok('startPlan', ['strength-beginner', day(-4)]);
assert.strictEqual(ok('getActivePlan', [today]).done, 0, 'no Strength sheet');
const ss = ctx.SpreadsheetApp.getActiveSpreadsheet();
const sheet = ss.getSheetByName('Strength') || ss.insertSheet('Strength');
if (!sheet.getLastRow()) sheet.appendRow(['Date', 'Time', 'Exercise', 'Set', 'Reps', 'WeightKg', 'Note', 'Id']);
sheet.appendRow([day(-2), '18:00', 'Goblet squat', 1, 8, 12, '', 'a']);
sheet.appendRow([day(-2), '18:05', 'Goblet squat', 2, 8, 12, '', 'b']);
a = ok('getActivePlan', [today]);
assert.strictEqual(a.done, 1);
assert.deepStrictEqual(a.sessionsThisWeek.map(s => s.done), [false, true, false]);
// A manual mark on a day with sets does not tick a second session
sheet.appendRow([today, '09:00', 'Plank', 1, 20, 0, '', 'c']);
a = ok('markPlanSession', [1, 3, true]);
assert.strictEqual(a.done, 2);

// Stop
assert.strictEqual(ok('stopPlan'), true);
assert.strictEqual(ok('getActivePlan', [today]), null);

// Routines
const routines = ok('getRoutines');
assert.deepStrictEqual(routines.map(r => r.minutes), [8, 6, 5]);
const symbols = ['figure.cooldown', 'figure.flexibility', 'figure.mind.and.body', 'figure.walk', 'figure.yoga', 'figure.stand'];
routines.forEach(r => {
  assert.ok(r.id && r.title);
  assert.strictEqual(r.moves.reduce((s, m) => s + m.seconds, 0), r.minutes * 60, r.id);
  r.moves.forEach(m => assert.ok(m.name && m.cue && m.seconds > 0 && symbols.includes(m.symbol)));
});

console.log('plans ok');
