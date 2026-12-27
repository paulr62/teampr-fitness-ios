// Today's readiness: last night's sleep and the latest HRV and resting heart rate compared
// with the person's own previous 28 days, plus how busy yesterday was. No medical claims.

var READINESS_WINDOW_DAYS = 28;
var READINESS_MIN_BASELINE = 10;

// Returns {enough, level, score, headline, detail, factors: [{key, label, value, usual, effect}]}.
function getReadiness(iso) {
  var day = inputIso_(iso);
  if (isoOf_(isoToDate_(day)) !== day) throw new Error('Invalid date.');
  var map = readHealthMap_();
  var yesterday = shiftIso_(day, -1);
  var factors = [];

  var sleep = readinessValue_(map, day, 'sleepHours');
  var hrv = readinessValue_(map, day, 'hrv');
  if (hrv === null) hrv = readinessValue_(map, yesterday, 'hrv');
  var rhr = readinessValue_(map, day, 'restingHR');
  if (rhr === null) rhr = readinessValue_(map, yesterday, 'restingHR');

  if (sleep !== null) factors.push(readinessFactor_('sleep', 'Sleep', sleep, readinessUsual_(map, day, 'sleepHours')));
  if (hrv !== null) factors.push(readinessFactor_('hrv', 'HRV', hrv, readinessUsual_(map, day, 'hrv')));
  if (rhr !== null) factors.push(readinessFactor_('rhr', 'Resting heart rate', rhr, readinessUsual_(map, day, 'restingHR')));

  // A signal only counts when there is enough history to know what is usual.
  var usable = factors.filter(function(f) { return f.usual !== null; }).length;
  if (usable < 2) {
    return {
      enough: false, level: 'steady', score: 70,
      headline: 'Readiness needs a couple of weeks of Apple Watch sleep and heart data',
      detail: 'Wear your watch, including overnight, and this will fill in.',
      factors: factors
    };
  }

  var score = 70;
  factors.forEach(function(f) {
    if (f.usual === null) return;
    var points = readinessPoints_(f.key, f.value, f.usual);
    f.effect = points > 0 ? 1 : (points < 0 ? -1 : 0);
    score += points;
  });

  var load = readinessLoad_(map, day, yesterday);
  if (load) {
    factors.push(load);
    if (load.effect < 0) score -= 5;
  }

  score = Math.max(0, Math.min(100, score));
  var level = score >= 75 ? 'go' : (score >= 55 ? 'steady' : 'easy');
  var words = readinessWords_(level, factors);
  return { enough: true, level: level, score: score, headline: words.headline, detail: words.detail, factors: factors };
}

function readinessValue_(map, iso, key) {
  var v = map[iso] ? map[iso][key] : null;
  return (v !== null && isFinite(v) && v > 0) ? v : null;
}

// Median of the 28 days before iso, or null with fewer than 10 days of data.
function readinessUsual_(map, iso, key) {
  var values = [];
  for (var i = 1; i <= READINESS_WINDOW_DAYS; i++) {
    var v = readinessValue_(map, shiftIso_(iso, -i), key);
    if (v !== null) values.push(v);
  }
  return values.length < READINESS_MIN_BASELINE ? null : readinessMedian_(values);
}

function readinessMedian_(values) {
  var s = values.slice().sort(function(a, b) { return a - b; });
  var mid = Math.floor(s.length / 2);
  var m = s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
  return Math.round(m * 100) / 100;
}

function readinessFactor_(key, label, value, usual) {
  return { key: key, label: label, value: value, usual: usual, effect: 0 };
}

function readinessPoints_(key, value, usual) {
  if (key === 'sleep') {
    if (value < 6) return -15;
    if (value >= 7 || value >= usual) return 10;
    return value < usual - 1 ? -15 : 0;
  }
  if (key === 'hrv') {
    if (value >= usual) return 10;
    return value <= usual * 0.85 ? -15 : 0;
  }
  if (value <= usual) return 5;
  return value >= usual + 5 ? -15 : 0;
}

// Yesterday's active minutes and strength work. Null when there is nothing to show.
function readinessLoad_(map, iso, yesterday) {
  var minutes = map[yesterday] ? map[yesterday].exerciseMinutes : null;
  var strength = readinessHadStrength_(yesterday);
  if (minutes === null && !strength) return null;
  var values = [];
  for (var i = 1; i <= READINESS_WINDOW_DAYS; i++) {
    var d = map[shiftIso_(iso, -i)];
    if (d && d.exerciseMinutes !== null) values.push(d.exerciseMinutes);
  }
  var usual = values.length < READINESS_MIN_BASELINE ? null : readinessMedian_(values);
  var load = readinessFactor_('load', strength ? 'Strength yesterday' : 'Active yesterday', minutes, usual);
  if (strength || minutes >= 60) load.effect = -1;
  return load;
}

// The Strength sheet belongs to the strength feature and may not exist yet.
function readinessHadStrength_(iso) {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName('Strength');
  if (!sheet) return false;
  var data = sheet.getDataRange().getValues();
  for (var i = 1; i < data.length; i++) {
    if (toIso_(data[i][0]) === iso) return true;
  }
  return false;
}

function readinessReason_(f) {
  if (f.key === 'sleep') {
    if (f.effect < 0) return f.value < 6 ? 'sleep was short' : 'you slept less than usual';
    return f.value >= 7 ? 'you slept well' : 'sleep was about your usual';
  }
  if (f.key === 'hrv') {
    return f.effect < 0 ? 'your heart rate variability is lower than usual' : 'your heart rate variability is up to your usual';
  }
  if (f.key === 'rhr') {
    return f.effect < 0 ? 'your resting heart rate is up' : 'your resting heart rate is settled';
  }
  return 'yesterday was a busy one';
}

function readinessSentence_(reasons) {
  var two = reasons.slice(0, 2).join(' and ');
  return two.charAt(0).toUpperCase() + two.slice(1) + '.';
}

function readinessWords_(level, factors) {
  var down = factors.filter(function(f) { return f.effect < 0; }).map(readinessReason_);
  var up = factors.filter(function(f) { return f.effect > 0; }).map(readinessReason_);
  if (level === 'easy') {
    return { headline: 'Take it easier today', detail: readinessSentence_(down) + ' A walk or a gentle session would suit.' };
  }
  if (level === 'go') {
    var extra = down.length ? ' Still, ' + down[0] + ', so warm up well.' : '';
    return { headline: 'A good day for a harder session', detail: readinessSentence_(up) + extra };
  }
  var why = down.length ? readinessSentence_(down) : (up.length ? readinessSentence_(up) : 'Things look close to your usual.');
  return { headline: 'A steady day', detail: why + ' Your normal routine should suit you.' };
}

API_FUNCTIONS.getReadiness = getReadiness;
