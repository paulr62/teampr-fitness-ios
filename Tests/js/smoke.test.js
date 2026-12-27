const assert = require('assert');
const {call, setup} = require('./host.js');
setup();
const r = call('getUserData', [new Date().toISOString().slice(0, 10)]);
assert.ok(r.ok, r.error);
console.log('smoke ok');
