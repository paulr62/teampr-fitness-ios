const assert = require('assert');
const {call, setup} = require('./host.js');
setup();

const ok = (fn, args) => { const r = call(fn, args); assert.ok(r.ok, fn + ': ' + r.error); return r.result; };
const fails = (fn, args, pattern) => {
  const r = call(fn, args);
  assert.ok(!r.ok, fn + ' should fail for ' + JSON.stringify(args));
  assert.match(r.error, pattern);
};
// Local calendar dates, the same way the runtime works out "today".
const day = (n) => {
  const d = new Date(); d.setDate(d.getDate() - n);
  const p = v => String(v).padStart(2, '0');
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
};
const today = day(0);
const log = (exercise, reps, weightKg, iso) => ok('logStrengthSet', [{iso, exercise, reps, weightKg}]);

// ---------- empty data ----------
assert.deepStrictEqual(ok('getStrengthDay', [today]), {iso: today, exercises: []});
assert.deepStrictEqual(ok('getStrengthSummary'), {exercises: [], sessionsThisWeek: 0});
assert.deepStrictEqual(ok('getExerciseHistory', ['Bench press', 90]),
  {name: 'Bench press', sessions: [], bestWeightKg: null, bestE1rm: null, last: null, suggestion: null});
let balance = ok('getMuscleBalance');
assert.strictEqual(balance.days, 7);
assert.strictEqual(balance.groups.length, 9);
assert.strictEqual(balance.missing.length, 9);
assert.ok(balance.groups.every(g => g.sets === 0 && g.lastIso === null));
let week = ok('getActivityGuideline', [today]);
assert.strictEqual(week.activeMinutes, 0);
assert.strictEqual(week.strengthDays, 0);
assert.strictEqual(week.met, false);
assert.strictEqual(week.days.length, 7);

// ---------- catalogue ----------
const catalogue = ok('getExerciseCatalogue');
assert.strictEqual(catalogue.length, 22);
assert.deepStrictEqual(catalogue.find(e => e.name === 'Plank'), {name: 'Plank', group: 'core', bodyweight: true, timed: true});
assert.deepStrictEqual(catalogue.find(e => e.name === 'Lunge'), {name: 'Lunge', group: 'quads', bodyweight: true, timed: false});

// ---------- logging, set numbers and records ----------
let r = log('Bench press', 8, 60, day(14));
assert.strictEqual(r.set, 1);
assert.strictEqual(r.isPR, false);
assert.strictEqual(r.prKind, null);
assert.strictEqual(r.suggestion, null);
assert.ok(r.id);
r = log('bench PRESS', 8, 60, day(14));
assert.strictEqual(r.set, 2);
assert.strictEqual(r.isPR, false);
assert.strictEqual(log('Bench press', 8, 65, day(7)).prKind, 'weight');
assert.strictEqual(log('Bench press', 9, 65, day(7)).prKind, 'reps');
// A lighter weight never used before isn't a rep record.
assert.strictEqual(log('Bench press', 10, 20, day(7)).prKind, null);
// 62.5 x 12 = 87.5 estimated 1RM, above 65 x 9 = 84.5.
assert.strictEqual(log('Bench press', 12, 62.5, day(7)).prKind, 'e1rm');
assert.strictEqual(log('Bench press', 5, 50, today).set, 1);

// ---------- suggestions ----------
assert.strictEqual(log('Overhead press', 12, 30, today).suggestion, 'Every set reached 12 reps. Next time, try +2.5 kg.');
assert.strictEqual(log('Overhead press', 11, 30, today).suggestion, null);
assert.match(log('Back squat', 12, 80, today).suggestion, /\+5 kg/);
assert.match(log('Push-up', 12, 0, today).suggestion, /\+1 rep/);
assert.match(log('Lunge', 12, 10, today).suggestion, /\+5 kg/);
assert.strictEqual(log('Plank', 30, 0, today).suggestion, null);
assert.strictEqual(log('Dead bug', 60, 0, today).suggestion, 'Every set reached 60 seconds. Next time, try +5 seconds.');
assert.strictEqual(log('Plank', 45, 0, today).prKind, 'reps');
// Only the latest session counts.
log('Calf raise', 8, 40, day(3));
log('Calf raise', 12, 40, day(2));
assert.match(ok('getExerciseHistory', ['Calf raise']).suggestion, /\+5 kg/);

// ---------- custom exercises and weights ----------
log('  Farmer   walk ', 10, 24, today);
r = log('farmer walk', 10, 24, today);
assert.strictEqual(r.set, 2);
assert.strictEqual(ok('getStrengthSummary').exercises[0].name, 'Farmer walk');
assert.strictEqual(ok('getStrengthSummary').exercises[0].group, 'other');
log('=Sneaky', 5, 1, today);
assert.ok(ok('getStrengthSummary').exercises.some(e => e.name === 'Sneaky'));
ok('logStrengthSet', [{exercise: 'Pull-up', reps: 5}]); // bodyweight: weight optional, date defaults to today
log('Bicep curl', 8, 11.339809, today);

// ---------- day view and delete ----------
let view = ok('getStrengthDay', [today]);
assert.strictEqual(view.iso, today);
let press = view.exercises.find(e => e.name === 'Overhead press');
assert.strictEqual(press.group, 'shoulders');
assert.deepStrictEqual(press.sets.map(s => s.set), [1, 2]);
assert.deepStrictEqual(Object.keys(press.sets[0]).sort(), ['id', 'reps', 'set', 'time', 'weightKg']);
assert.match(press.sets[0].time, /^\d\d:\d\d$/);
assert.strictEqual(view.exercises.find(e => e.name === 'Bicep curl').sets[0].weightKg, 11.34);
assert.strictEqual(ok('deleteStrengthSet', [press.sets[0].id]), true);
press = ok('getStrengthDay', [today]).exercises.find(e => e.name === 'Overhead press');
assert.deepStrictEqual(press.sets.map(s => [s.set, s.reps]), [[1, 11]]);
assert.strictEqual(log('Overhead press', 10, 30, today).set, 2);

// ---------- history ----------
let history = ok('getExerciseHistory', ['bench press', 90]);
assert.strictEqual(history.name, 'Bench press');
assert.deepStrictEqual(history.sessions.map(s => s.iso), [day(14), day(7), today]);
assert.deepStrictEqual(history.sessions[0], {iso: day(14), topWeightKg: 60, bestE1rm: 76, totalReps: 16, sets: 2});
assert.strictEqual(history.sessions[1].topWeightKg, 65);
assert.strictEqual(history.sessions[1].bestE1rm, 87.5);
assert.strictEqual(history.bestWeightKg, 65);
assert.strictEqual(history.bestE1rm, 87.5);
assert.strictEqual(history.last.iso, today);
assert.strictEqual(history.last.sets.length, 1);
history = ok('getExerciseHistory', ['Bench press', 7]);
assert.deepStrictEqual(history.sessions.map(s => s.iso), [today]);
assert.strictEqual(history.bestWeightKg, 65);
// No estimate above 12 reps, or for timed holds.
log('Hip thrust', 15, 70, today);
assert.strictEqual(ok('getExerciseHistory', ['Hip thrust']).bestE1rm, null);
assert.strictEqual(ok('getExerciseHistory', ['Plank']).bestE1rm, null);

// ---------- summary ----------
const summary = ok('getStrengthSummary');
assert.strictEqual(summary.exercises[0].name, 'Hip thrust');
const bench = summary.exercises.find(e => e.name === 'Bench press');
assert.deepStrictEqual(bench, {name: 'Bench press', group: 'chest', lastIso: today,
  lastTop: {weightKg: 50, reps: 5}, bestE1rm: 87.5, suggestion: null});
assert.ok(summary.sessionsThisWeek >= 1);

// ---------- muscle balance ----------
balance = ok('getMuscleBalance', [7]);
const group = name => balance.groups.find(g => g.group === name);
assert.strictEqual(group('chest').sets, 2); // one bench set and one push-up today
assert.strictEqual(group('chest').lastIso, today);
assert.strictEqual(group('other').sets, 3);
assert.deepStrictEqual(balance.missing, ['hamstrings']);
assert.strictEqual(ok('getMuscleBalance', [28]).groups.find(g => g.group === 'chest').sets, 8);
assert.strictEqual(ok('getMuscleBalance', ['rubbish']).days, 7);

// ---------- activity guideline ----------
// A fixed past week (Monday 1 to Sunday 7 June 2026) with nothing else in it.
ok('ingestHealth', [{date: '2026-06-01', exerciseMinutes: 30}]);
ok('ingestHealth', [{date: '2026-06-03', exerciseMinutes: 45}]);
ok('ingestHealth', [{date: '2026-06-08', exerciseMinutes: 99}]); // next week
log('Deadlift', 5, 90, '2026-06-02');
week = ok('getActivityGuideline', ['2026-06-04']);
assert.strictEqual(week.weekStart, '2026-06-01');
assert.strictEqual(week.weekEnd, '2026-06-07');
assert.strictEqual(week.activeMinutes, 75);
assert.strictEqual(week.activeTarget, 150);
assert.strictEqual(week.strengthDays, 1);
assert.strictEqual(week.strengthTarget, 2);
assert.deepStrictEqual(week.days[1], {iso: '2026-06-02', minutes: 0, strength: true});
assert.strictEqual(week.met, false);
assert.strictEqual(week.message, '75 active minutes and 1 more strength day to go this week.');
ok('ingestHealth', [{workouts: [
  {start: '2026-06-05T12:00:00+01:00', type: 'HKWorkoutActivityTypeFunctionalStrengthTraining', durationMin: 30},
  {start: '2026-06-06T12:00:00+01:00', type: 'Walking', durationMin: 30}]}]);
ok('ingestHealth', [{date: '2026-06-07', exerciseMinutes: 80}]);
week = ok('getActivityGuideline', ['2026-06-07']);
assert.strictEqual(week.strengthDays, 2);
assert.strictEqual(week.days[5].strength, false);
assert.strictEqual(week.activeMinutes, 155);
assert.strictEqual(week.met, true);
assert.match(week.message, /both weekly activity targets/);

// ---------- bad input ----------
fails('logStrengthSet', [], /exercise/i);
fails('logStrengthSet', [{exercise: '   ', reps: 8, weightKg: 10}], /exercise/i);
for (const reps of [0, 101, 8.5, 'lots', undefined]) fails('logStrengthSet', [{exercise: 'Bench press', reps, weightKg: 10}], /Reps/);
fails('logStrengthSet', [{exercise: 'Plank', reps: 601, weightKg: 0}], /Seconds/);
ok('logStrengthSet', [{iso: '2026-05-01', exercise: 'Plank', reps: 600, weightKg: 0}]);
for (const weightKg of [-1, 501, 'heavy', undefined]) fails('logStrengthSet', [{exercise: 'Bench press', reps: 8, weightKg}], /Weight/);
fails('logStrengthSet', [{iso: 'nonsense', exercise: 'Bench press', reps: 8, weightKg: 10}], /date/i);
fails('deleteStrengthSet', [], /Choose a set/);
fails('deleteStrengthSet', ['not-a-set'], /already been removed/);
fails('getStrengthDay', ['nonsense'], /date/i);
fails('getExerciseHistory', ['', 30], /exercise/i);
fails('getActivityGuideline', ['nonsense'], /date/i);

console.log('strength ok');
