// Order of AI engines, fallbacks and the schema conversion in AppleAI.js.
const assert = require('assert');
const { ctx, call, setup } = require('./host.js');
setup();
const h = ctx.__host;
const food = { items: [{ name: 'Toast', grams: 60, calories: 160, protein: 5, fiber: 3, confidence: 'high' }], notes: '' };
let mode = 'apple_gemini', ready = { cloud: true, phone: true, phonePhotos: true }, tried = [], used = {}, fail = {}, last = null;
h.aiMode = () => mode; h.aiReady = () => JSON.stringify(ready);
h.aiUsed = (j, e) => { used[j] = e; };
h.aiGenerate = (e, json) => { tried.push(e); last = JSON.parse(json);
  return JSON.stringify(fail[e] ? { error: e + ' failed' } : { text: last.schema ? JSON.stringify(food) : 'Hello' }); };
h.fetch = (u, o) => { if (/:generateContent/.test(u)) { tried.push('gemini');
    const j = JSON.parse(JSON.parse(o).payload).generationConfig.responseMimeType;
    return JSON.stringify({ code: 200, text: JSON.stringify({ candidates: [{ content: { parts: [{ text: j ? JSON.stringify(food) : 'Hi' }] } }] }), headers: {} }); }
  return JSON.stringify({ code: 200, text: '{"models":[]}', headers: {} }); };
let n = 0;
const run = (fn, args) => { tried = []; return call(fn, args); };
const eat = () => run('analyzeFoodText', ['meal ' + (++n)]);

// No Gemini key, everything Apple ready: the private cloud answers.
let r = eat(); assert(r.ok, r.error); assert.deepEqual(tried, ['cloud']); assert.equal(used.analyzeFoodText, 'cloud');
assert.equal(r.result.items[0].per.cals.toFixed(0), '267');
assert.equal(last.schema.props[0].name, 'items'); assert.equal(last.schema.props[1].optional, true);
assert.equal(last.schema.props[0].schema.items.props.map(p => p.name).join(), 'name,grams,calories,protein,fiber,confidence');
assert.equal(last.schema.props[0].schema.items.props[5].schema.type, 'enum');

h.setProp('GEMINI_API_KEY', 'test-key');
// Food: cloud, then Gemini, then the phone.
fail = { cloud: 1 }; r = eat(); assert(r.ok, r.error); assert.deepEqual(tried, ['cloud', 'gemini']); assert.equal(used.analyzeFoodText, 'gemini');
// Before Apple approves the app there's no cloud: food goes to Gemini.
fail = {}; ready = { cloud: false, phone: true, phonePhotos: true }; r = eat(); assert.deepEqual(tried, ['gemini']);
// Light jobs use the phone before Gemini.
r = run('readWeightImage', ['data:image/jpeg;base64,AAAA', 'image/jpeg']); assert.deepEqual(tried, ['phone']); assert.equal(last.image, 'AAAA');
// ...but not for photos when this build can't show them to Apple's model.
ready.phonePhotos = false; r = run('readWeightImage', ['data:image/jpeg;base64,AAAA', 'image/jpeg']); assert.deepEqual(tried, ['gemini']);
mode = 'apple'; r = run('readWeightImage', ['data:image/jpeg;base64,AAAA', 'image/jpeg']); assert(!r.ok); assert(/^Photos need Apple's private cloud/.test(r.error), r.error); mode = 'apple_gemini';
// Coach: earlier turns are carried, plain text comes back.
ready = { cloud: true, phone: true };
r = run('askCoach', ['How am I doing?', [{ role: 'user', text: 'Hi' }, { role: 'model', text: 'Hello Paul' }], null]);
assert(r.ok, r.error); assert.equal(r.result, 'Hello'); assert(!last.schema); assert(/You answered: Hello Paul/.test(last.prompt));
// Apple only never reaches Google, even when Apple fails.
mode = 'apple'; fail = { cloud: 1, phone: 1 }; r = eat(); assert(!r.ok); assert.deepEqual(tried, ['cloud', 'phone']); assert(/Apple private cloud: cloud failed/.test(r.error));
r = run('aiTry', ['gemini', 'toast']); assert(!r.ok); assert.deepEqual(tried, []);
// Medicine questions never use the on-device model.
fail = {}; ready = { cloud: false, phone: true }; r = run('askMounjaro', ['When is my dose?', [], '']); assert(!r.ok); assert.deepEqual(tried, []); assert(/private cloud or Gemini/.test(r.error));
// Gemini only.
mode = 'gemini'; ready = { cloud: true, phone: true }; r = eat(); assert.deepEqual(tried, ['gemini']);
// Compare uses exactly the engine asked for, and resets afterwards.
mode = 'apple_gemini'; r = run('aiTry', ['phone', 'toast']); assert(r.ok, r.error); assert.deepEqual(tried, ['phone']);
r = eat(); assert.deepEqual(tried, ['cloud']);
console.log('appleai: all passed');
