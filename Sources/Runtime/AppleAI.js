// Phone only: sends AI requests to Apple's models, with Google Gemini as the backup.
// Code.js stays the same as the Apps Script version. This file wraps its one AI function,
// geminiGenerate_, and falls through to the original when it's Gemini's turn.
//
// Engines: 'cloud'  Apple's private cloud (needs iOS 27 and Apple's approval of the app)
//          'phone'  Apple's model on the device
//          'gemini' Google Gemini, with the person's own key

var AI_NAMES = { cloud: 'Apple private cloud', phone: 'Apple on this device', gemini: 'Google Gemini' };

// Jobs that mostly read or rewrite what they're given, which the smaller on-device model is
// suited to. Everything else needs food knowledge or reasoning, so Gemini is the better backup.
var AI_LIGHT_JOBS = { weeklyReview: true, readWeightImage: true };

// Medicine questions never go to the small on-device model.
var AI_NOT_ON_PHONE = { askMounjaro: true };

var __aiJob = '';
var __aiForce = '';
var __geminiGenerate = geminiGenerate_;

// Which engines to try, in order.
function aiOrder_(job, mode, ready, hasPhoto) {
  var order;
  if (mode === 'gemini') order = ['gemini'];
  else if (mode === 'apple') order = ['cloud', 'phone'];
  else order = AI_LIGHT_JOBS[job] ? ['cloud', 'phone', 'gemini'] : ['cloud', 'gemini', 'phone'];
  return order.filter(function(e) { return ready[e] && !(e === 'phone' && (AI_NOT_ON_PHONE[job] || (hasPhoto && !ready.phonePhotos))); });
}

function aiReady_() {
  var a = {};
  if (typeof __host.aiReady === 'function') { try { a = JSON.parse(__host.aiReady()) || {}; } catch (e) {} }
  return { cloud: !!a.cloud, phone: !!a.phone, phonePhotos: !!a.phonePhotos,
    gemini: !!PropertiesService.getScriptProperties().getProperty('GEMINI_API_KEY') };
}

function aiMode_() { return typeof __host.aiMode === 'function' ? String(__host.aiMode()) : 'gemini'; }

// Gemini's schema format as nested lists, so property order survives the trip to Swift.
function aiSchema_(s, name) {
  var type = String(s.type || 'STRING').toLowerCase();
  if (type === 'object') {
    var required = s.required || [];
    var keys = Object.keys(s.properties || {});
    var order = (s.propertyOrdering || keys).filter(function(k) { return keys.indexOf(k) >= 0; });
    keys.forEach(function(k) { if (order.indexOf(k) < 0) order.push(k); });
    return { type: 'object', name: name, props: order.map(function(k) {
      return { name: k, optional: required.indexOf(k) < 0, schema: aiSchema_(s.properties[k], name + '_' + k) };
    }) };
  }
  if (type === 'array') return { type: 'array', items: aiSchema_(s.items || { type: 'STRING' }, name + '_item') };
  if (s.enum) return { type: 'enum', name: name, values: s.enum };
  return { type: type };
}

// One request to an Apple model. Returns text, or the parsed JSON when a schema is used.
function appleGenerate_(engine, parts, opts) {
  opts = opts || {};
  var contents = opts.contents || [{ role: 'user', parts: parts }];
  var textOf = function(c) {
    return (c.parts || []).map(function(p) { return p.text || ''; }).filter(Boolean).join('\n');
  };
  var last = contents[contents.length - 1], image = '';
  (last.parts || []).forEach(function(p) { if (p.inlineData && !image) image = p.inlineData.data; });
  var earlier = contents.slice(0, -1).map(function(c) {
    return (c.role === 'model' ? 'You answered: ' : 'I asked: ') + textOf(c);
  }).join('\n\n');
  var request = {
    system: opts.system || FOOD_SYSTEM_PROMPT,
    prompt: (earlier ? 'EARLIER IN THIS CHAT:\n' + earlier + '\n\n' : '') + textOf(last),
    image: image,
    temperature: opts.temperature === undefined ? (opts.text ? 0.4 : 0.2) : opts.temperature,
    think: !AI_LIGHT_JOBS[__aiJob]
  };
  if (!opts.text) request.schema = aiSchema_(opts.schema || FOOD_SCHEMA, 'Answer');
  var res = JSON.parse(__host.aiGenerate(engine, JSON.stringify(request)));
  if (res.error) throw new Error(res.error);
  var text = String(res.text || '').trim();
  if (!text) throw new Error('No answer came back.');
  if (opts.text) return text;
  return JSON.parse(text);
}

geminiGenerate_ = function(parts, opts) {
  var ready = aiReady_();
  var hasPhoto = (parts || []).some(function(p) { return p.inlineData; });
  var order = __aiForce ? [__aiForce] : aiOrder_(__aiJob, aiMode_(), ready, hasPhoto);
  if (!order.length) {
    throw new Error((AI_NOT_ON_PHONE[__aiJob] || hasPhoto) && ready.phone
      ? (hasPhoto ? 'Photos need' : 'This question needs') + ' Apple\'s private cloud or Gemini, and neither is ready. See Settings > AI.'
      : 'No AI is ready to use yet. See Settings > AI.');
  }
  var problems = [];
  for (var i = 0; i < order.length; i++) {
    try {
      var out = order[i] === 'gemini' ? __geminiGenerate(parts, opts) : appleGenerate_(order[i], parts, opts);
      if (typeof __host.aiUsed === 'function') __host.aiUsed(__aiJob, order[i]);
      return out;
    } catch (e) {
      problems.push(AI_NAMES[order[i]] + ': ' + (e && e.message ? e.message : e));
    }
  }
  throw new Error(problems.join('\n'));
};

// Remember which job is running, so the order can depend on it.
['analyzeFoodText', 'analyzeFoodImage', 'logFoodText', 'askMounjaro', 'askCoach', 'suggestMeals',
 'createMealPlan', 'importRecipe', 'readWeightImage', 'weeklyReview'].forEach(function(name) {
  var original = API_FUNCTIONS[name];
  if (!original) return;
  API_FUNCTIONS[name] = function() {
    __aiJob = name;
    if (typeof __host.aiUsed === 'function') __host.aiUsed(name, '');
    try { return original.apply(null, arguments); } finally { __aiJob = ''; }
  };
});

// Settings > AI > Compare: the same meal through one engine, ignoring saved answers and
// remembered foods. "Apple only" still never sends anything to Google.
function aiTry(engine, description, image) {
  if (!AI_NAMES[engine]) throw new Error('Unknown AI.');
  if (engine === 'gemini' && aiMode_() === 'apple') throw new Error('Gemini is switched off.');
  if (!aiReady_()[engine]) throw new Error('Not ready on this device.');
  description = String(description || '').trim().substring(0, 600);
  var parts = [];
  if (image) parts.push({ inlineData: { mimeType: 'image/jpeg', data: String(image).replace(/^data:[^;]+;base64,/, '') } });
  if (!image && !description) throw new Error('Describe a meal or pick a photo first.');
  parts.push({ text: image
    ? 'Identify the food or drink in this photo, or read the nutrition label if one is shown.' + (description ? '\nMy note about this photo: ' + description : '')
    : 'What I ate: ' + description });
  __aiForce = engine;
  try { return normaliseGeminiItems_(geminiGenerate_(parts)); } finally { __aiForce = ''; }
}
API_FUNCTIONS.aiTry = aiTry;
