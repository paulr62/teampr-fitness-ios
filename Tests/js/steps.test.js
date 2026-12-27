const assert = require('assert');
const {call, setup, isoDaysAgo} = require('./host.js');
setup();

// Fixed mode (default): the step target is the saved one, whatever the history says.
for (let n = 1; n <= 14; n++) call('ingestHealth', [{date: isoDaysAgo(n), steps: 9000}]);
call('saveSettings', [{plan: 'lose', stepTarget: 8000, stepGoalMode: 'fixed', stepGoalMax: 12000}]);
let r = call('getUserData', [isoDaysAgo(0)]);
assert.ok(r.ok, r.error);
assert.strictEqual(r.result.targetSteps, 8000, 'fixed mode should keep 8000');

// Grow mode: 9000 average x 1.1 = 9900, rounded to 250 = 10000, under the 12000 maximum.
r = call('saveSettings', [{plan: 'lose', stepGoalMode: 'grow', stepGoalMax: 12000, stepTarget: 8000}]);
assert.ok(r.ok, r.error);
assert.strictEqual(r.result.stepGoalMode, 'grow');
assert.strictEqual(r.result.stepGoalMax, 12000);
r = call('getUserData', [isoDaysAgo(0)]);
assert.ok(r.ok, r.error);
assert.strictEqual(r.result.targetSteps, 10000, 'grow mode should give 10000');

// Grow mode is capped at the maximum.
call('saveSettings', [{plan: 'lose', stepGoalMode: 'grow', stepGoalMax: 9500, stepTarget: 8000}]);
assert.strictEqual(call('getUserData', [isoDaysAgo(0)]).result.targetSteps, 9500, 'capped at max');

// Grow mode never drops below the base target.
for (let n = 1; n <= 14; n++) call('ingestHealth', [{date: isoDaysAgo(n), steps: 3000}]);
call('saveSettings', [{plan: 'lose', stepGoalMode: 'grow', stepGoalMax: 12000, stepTarget: 8000}]);
assert.strictEqual(call('getUserData', [isoDaysAgo(0)]).result.targetSteps, 8000, 'never below base');

// Fewer than 7 days with steps: returns the base target. The store is shared between
// setup() calls, so the other 9 days are overwritten with 0 steps (zero days are ignored).
for (let n = 1; n <= 5; n++) call('ingestHealth', [{date: isoDaysAgo(n), steps: 20000}]);
for (let n = 6; n <= 14; n++) call('ingestHealth', [{date: isoDaysAgo(n), steps: 0}]);
call('saveSettings', [{plan: 'lose', stepGoalMode: 'grow', stepGoalMax: 12000, stepTarget: 8000}]);
assert.strictEqual(call('getUserData', [isoDaysAgo(0)]).result.targetSteps, 8000, 'under 7 days returns base');

// No days with steps at all in grow mode: base target, no crash.
for (let n = 1; n <= 14; n++) call('ingestHealth', [{date: isoDaysAgo(n), steps: 0}]);
call('saveSettings', [{plan: 'lose', stepGoalMode: 'grow', stepGoalMax: 12000, stepTarget: 8000}]);
r = call('getUserData', [isoDaysAgo(0)]);
assert.ok(r.ok, r.error);
assert.strictEqual(r.result.targetSteps, 8000, 'no step days returns base');

console.log('steps tests ok');
