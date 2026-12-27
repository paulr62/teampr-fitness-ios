// =====================================================================
// STRENGTH LOG, MUSCLE BALANCE AND THE WEEKLY ACTIVITY GUIDELINE
// Strength: Date | Time | Exercise | Set | Reps | WeightKg | Note | Id
// Weights are stored in kilograms. For timed exercises, Reps holds seconds.
// =====================================================================

SHEETS.STRENGTH = 'Strength';

var STRENGTH_HEADERS = ['Date', 'Time', 'Exercise', 'Set', 'Reps', 'WeightKg', 'Note', 'Id'];
var STRENGTH_GROUPS = ['quads', 'hamstrings', 'glutes', 'chest', 'back', 'shoulders', 'arms', 'core', 'calves'];
var STRENGTH_LOWER_BODY = { quads: true, hamstrings: true, glutes: true, calves: true };
var STRENGTH_TOP_REPS = 12;       // top of the 8-12 rep range
var STRENGTH_TOP_SECONDS = 60;    // top of the range for timed holds
var ACTIVE_MINUTES_TARGET = 150;
var STRENGTH_DAYS_TARGET = 2;

var STRENGTH_CATALOGUE = (function() {
  var byGroup = {
    quads: ['Goblet squat', 'Back squat', 'Leg press', 'Lunge'],
    hamstrings: ['Romanian deadlift', 'Deadlift'],
    glutes: ['Glute bridge', 'Hip thrust'],
    chest: ['Push-up', 'Bench press', 'Dumbbell bench press'],
    back: ['Dumbbell row', 'Seated cable row', 'Lat pulldown', 'Pull-up'],
    shoulders: ['Overhead press', 'Lateral raise'],
    arms: ['Bicep curl', 'Tricep extension'],
    core: ['Plank', 'Dead bug'],
    calves: ['Calf raise']
  };
  var bodyweight = ['Push-up', 'Pull-up', 'Plank', 'Dead bug', 'Lunge'];
  var timed = ['Plank', 'Dead bug'];
  var out = [];
  STRENGTH_GROUPS.forEach(function(group) {
    byGroup[group].forEach(function(name) {
      out.push({ name: name, group: group, bodyweight: bodyweight.indexOf(name) >= 0, timed: timed.indexOf(name) >= 0 });
    });
  });
  return out;
})();

// ---------- helpers ----------

function strengthInfo_(name) {
  var key = String(name).toLowerCase();
  for (var i = 0; i < STRENGTH_CATALOGUE.length; i++) {
    if (STRENGTH_CATALOGUE[i].name.toLowerCase() === key) return STRENGTH_CATALOGUE[i];
  }
  return { name: String(name), group: 'other', bodyweight: false, timed: false };
}

// Tidies typed text and stops the Sheet treating it as a formula.
function strengthText_(value, max) {
  return String(value === null || value === undefined ? '' : value)
    .replace(/\s+/g, ' ').trim().replace(/^[=+\-@\s]+/, '').slice(0, max).trim();
}

// All sets in the order they were logged.
function readStrength_() {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.STRENGTH);
  var out = [];
  if (!sheet || sheet.getLastRow() < 2) return out;
  var data = sheet.getDataRange().getValues();
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    var name = String(data[i][2] || '').trim();
    if (!iso || !name) continue;
    out.push({
      row: i + 1,
      iso: iso,
      time: timeToString_(data[i][1]),
      name: strengthInfo_(name).name,
      set: toNumber_(data[i][3]),
      reps: toNumber_(data[i][4]),
      kg: toNumber_(data[i][5]),
      id: String(data[i][7] || '')
    });
  }
  return out;
}

function strengthSetsFor_(all, name) {
  var key = String(name).toLowerCase();
  return all.filter(function(s) { return s.name.toLowerCase() === key; });
}

function publicSet_(s) {
  return { id: s.id, set: s.set, reps: s.reps, weightKg: s.kg, time: s.time };
}

// Epley estimate of a one-rep max. Only meaningful for weighted sets of up to 12 reps.
function e1rm_(kg, reps, timed) {
  if (timed || !(kg > 0) || reps > STRENGTH_TOP_REPS) return null;
  return round1_(kg * (1 + reps / 30));
}

// [{iso, sets: [...]}], oldest day first.
function strengthSessions_(sets) {
  var byIso = {};
  sets.forEach(function(s) {
    if (!byIso[s.iso]) byIso[s.iso] = [];
    byIso[s.iso].push(s);
  });
  return Object.keys(byIso).sort().map(function(iso) {
    return { iso: iso, sets: byIso[iso].sort(function(a, b) { return a.set - b.set; }) };
  });
}

function strengthTop_(sets) {
  var top = null;
  sets.forEach(function(s) {
    if (!top || s.kg > top.kg || (s.kg === top.kg && s.reps > top.reps)) top = s;
  });
  return top;
}

function strengthBestE1rm_(sets, timed) {
  var best = null;
  sets.forEach(function(s) {
    var e = e1rm_(s.kg, s.reps, timed);
    if (e !== null && (best === null || e > best)) best = e;
  });
  return best;
}

// Double progression, judged on every set of the latest session.
function strengthSuggestion_(info, sessions) {
  if (!sessions.length) return null;
  var sets = sessions[sessions.length - 1].sets;
  var target = info.timed ? STRENGTH_TOP_SECONDS : STRENGTH_TOP_REPS;
  if (!sets.every(function(s) { return s.reps >= target; })) return null;
  if (info.timed) return 'Every set reached ' + target + ' seconds. Next time, try +5 seconds.';
  var lead = 'Every set reached ' + target + ' reps. Next time, try ';
  if (strengthTop_(sets).kg > 0) return lead + (STRENGTH_LOWER_BODY[info.group] ? '+5 kg.' : '+2.5 kg.');
  return lead + '+1 rep.';
}

// Which record (if any) a new set beats. The first ever set of an exercise isn't a record.
function strengthRecord_(previous, kg, reps, timed) {
  if (!previous.length) return null;
  var slack = 0.02; // kg <-> lb rounding
  var maxKg = 0, maxRepsAtLeast = 0, doneThisWeight = false;
  previous.forEach(function(s) {
    if (s.kg > maxKg) maxKg = s.kg;
    if (s.kg >= kg - slack && s.reps > maxRepsAtLeast) maxRepsAtLeast = s.reps;
    if (Math.abs(s.kg - kg) <= slack) doneThisWeight = true;
  });
  if (kg > maxKg + slack) return 'weight';
  if (doneThisWeight && reps > maxRepsAtLeast) return 'reps';
  var mine = e1rm_(kg, reps, timed), best = strengthBestE1rm_(previous, timed);
  if (mine !== null && best !== null && mine > best) return 'e1rm';
  return null;
}

// ---------- API ----------

function getExerciseCatalogue() {
  return STRENGTH_CATALOGUE;
}

function logStrengthSet(o) {
  o = o || {};
  var typed = strengthText_(o.exercise, 60);
  if (!typed) throw new Error('Choose an exercise first.');
  var iso = inputIso_(o.iso);
  var info = strengthInfo_(typed);

  var reps = cleanNumber_(o.reps);
  var maxReps = info.timed ? 600 : 100;
  if (reps === null || reps < 1 || reps > maxReps || Math.floor(reps) !== reps) {
    throw new Error(info.timed ? 'Seconds should be a whole number from 1 to 600.' : 'Reps should be a whole number from 1 to 100.');
  }
  var blank = o.weightKg === undefined || o.weightKg === null || o.weightKg === '';
  var kg = blank && (info.bodyweight || info.group === 'other') ? 0 : cleanNumber_(o.weightKg);
  if (kg === null || kg < 0 || kg > 500) throw new Error('Weight should be from 0 to 500 kg.');
  kg = round2_(kg);

  var lock = LockService.getDocumentLock();
  lock.waitLock(10000);
  try {
    var sheet = getOrCreateSheet_(SHEETS.STRENGTH, STRENGTH_HEADERS);
    var previous = strengthSetsFor_(readStrength_(), info.name);
    // A custom exercise keeps the spelling it was first logged with.
    var name = previous.length ? previous[0].name : info.name;

    var setNo = 0;
    previous.forEach(function(s) { if (s.iso === iso && s.set > setNo) setNo = s.set; });
    setNo++;

    var prKind = strengthRecord_(previous, kg, reps, info.timed);
    var id = Utilities.getUuid();
    var time = Utilities.formatDate(new Date(), tz_(), 'HH:mm');
    sheet.appendRow([isoToDate_(iso), time, name, setNo, reps, kg, strengthText_(o.note, 200), id]);
    sheet.getRange(sheet.getLastRow(), 1).setNumberFormat('dd/mm/yyyy');

    var sessions = strengthSessions_(previous.concat([{ iso: iso, set: setNo, reps: reps, kg: kg }]));
    return { id: id, set: setNo, isPR: prKind !== null, prKind: prKind, suggestion: strengthSuggestion_(info, sessions) };
  } finally {
    lock.releaseLock();
  }
}

// Removes a set and renumbers the rest of that exercise for the day.
function deleteStrengthSet(id) {
  var key = String(id || '');
  if (!key) throw new Error('Choose a set to delete.');
  var lock = LockService.getDocumentLock();
  lock.waitLock(10000);
  try {
    var all = readStrength_();
    var found = all.filter(function(s) { return s.id === key; })[0];
    if (!found) throw new Error('That set has already been removed.');
    var sheet = getOrCreateSheet_(SHEETS.STRENGTH, STRENGTH_HEADERS);
    sheet.deleteRow(found.row);
    var n = 0;
    strengthSetsFor_(readStrength_(), found.name)
      .filter(function(s) { return s.iso === found.iso; })
      .sort(function(a, b) { return a.set - b.set; })
      .forEach(function(s) {
        n++;
        if (s.set !== n) sheet.getRange(s.row, 4).setValue(n);
      });
    return true;
  } finally {
    lock.releaseLock();
  }
}

function getStrengthDay(dateString) {
  var iso = inputIso_(dateString);
  var names = [], byName = {};
  readStrength_().forEach(function(s) {
    if (s.iso !== iso) return;
    var key = s.name.toLowerCase();
    if (!byName[key]) {
      byName[key] = { name: s.name, group: strengthInfo_(s.name).group, sets: [] };
      names.push(key);
    }
    byName[key].sets.push(publicSet_(s));
  });
  return {
    iso: iso,
    exercises: names.map(function(key) {
      byName[key].sets.sort(function(a, b) { return a.set - b.set; });
      return byName[key];
    })
  };
}

// sessions covers the last `days` days (oldest first); bests, last and suggestion use all records.
function getExerciseHistory(exercise, days) {
  var typed = strengthText_(exercise, 60);
  if (!typed) throw new Error('Choose an exercise first.');
  var span = Math.floor(toNumber_(days, 90));
  span = span < 1 ? 90 : Math.min(span, 3650);
  var info = strengthInfo_(typed);
  var sets = strengthSetsFor_(readStrength_(), info.name);
  var sessions = strengthSessions_(sets);
  var from = shiftIso_(todayIso_(), 1 - span);
  var last = sessions.length ? sessions[sessions.length - 1] : null;
  return {
    name: sets.length ? sets[0].name : info.name,
    sessions: sessions.filter(function(s) { return s.iso >= from; }).map(function(s) {
      return {
        iso: s.iso,
        topWeightKg: strengthTop_(s.sets).kg,
        bestE1rm: strengthBestE1rm_(s.sets, info.timed),
        totalReps: s.sets.reduce(function(sum, x) { return sum + x.reps; }, 0),
        sets: s.sets.length
      };
    }),
    bestWeightKg: sets.length ? strengthTop_(sets).kg : null,
    bestE1rm: strengthBestE1rm_(sets, info.timed),
    last: last ? { iso: last.iso, sets: last.sets.map(publicSet_) } : null,
    suggestion: strengthSuggestion_(info, sessions)
  };
}

// Most recently trained exercise first.
function getStrengthSummary() {
  var all = readStrength_();
  var byName = {};
  all.forEach(function(s, i) {
    var key = s.name.toLowerCase();
    if (!byName[key]) byName[key] = { sets: [], latest: '' };
    byName[key].sets.push(s);
    var stamp = s.iso + ' ' + s.time + ' ' + ('000000' + i).slice(-7);
    if (stamp > byName[key].latest) byName[key].latest = stamp;
  });
  var exercises = Object.keys(byName)
    .sort(function(a, b) { return byName[b].latest.localeCompare(byName[a].latest); })
    .map(function(key) {
      var sets = byName[key].sets;
      var info = strengthInfo_(sets[0].name);
      var sessions = strengthSessions_(sets);
      var last = sessions[sessions.length - 1];
      var top = strengthTop_(last.sets);
      return {
        name: sets[0].name,
        group: info.group,
        lastIso: last.iso,
        lastTop: { weightKg: top.kg, reps: top.reps },
        bestE1rm: strengthBestE1rm_(sets, info.timed),
        suggestion: strengthSuggestion_(info, sessions)
      };
    });
  var weekStart = weekStartIso_(todayIso_());
  var weekEnd = shiftIso_(weekStart, 6);
  var days = {};
  all.forEach(function(s) { if (s.iso >= weekStart && s.iso <= weekEnd) days[s.iso] = true; });
  return { exercises: exercises, sessionsThisWeek: Object.keys(days).length };
}

// Sets per muscle group over the last `days` days, including today.
function getMuscleBalance(days) {
  var span = Math.floor(toNumber_(days, 7));
  span = span < 1 ? 7 : Math.min(span, 365);
  var today = todayIso_();
  var from = shiftIso_(today, 1 - span);
  var count = {}, last = {};
  readStrength_().forEach(function(s) {
    if (s.iso > today) return;
    var group = strengthInfo_(s.name).group;
    if (!last[group] || s.iso > last[group]) last[group] = s.iso;
    if (s.iso >= from) count[group] = (count[group] || 0) + 1;
  });
  var names = count.other ? STRENGTH_GROUPS.concat(['other']) : STRENGTH_GROUPS;
  return {
    days: span,
    groups: names.map(function(g) { return { group: g, sets: count[g] || 0, lastIso: last[g] || null }; }),
    missing: STRENGTH_GROUPS.filter(function(g) { return !count[g]; })
  };
}

function guidelineMessage_(minutes, strengthDays) {
  var minutesLeft = ACTIVE_MINUTES_TARGET - minutes;
  var daysLeft = STRENGTH_DAYS_TARGET - strengthDays;
  var dayWords = daysLeft === 1 ? '1 more strength day' : daysLeft + ' more strength days';
  if (minutesLeft <= 0 && daysLeft <= 0) return 'You have met both weekly activity targets. Well done.';
  if (minutesLeft <= 0) return 'Active minutes done. Add ' + dayWords + ' to complete the week.';
  if (daysLeft <= 0) return 'Strength days done. ' + minutesLeft + ' more active minutes to go.';
  return minutesLeft + ' active minutes and ' + dayWords + ' to go this week.';
}

// The NHS guideline for adults: 150 active minutes and 2 strength days a week.
function getActivityGuideline(dateString) {
  var weekStart = weekStartIso_(inputIso_(dateString));
  var health = readHealthMap_();
  var strengthIso = {};
  readStrength_().forEach(function(s) { strengthIso[s.iso] = true; });
  readWorkouts_().forEach(function(w) {
    if (/strength|functional|core/i.test(w.type)) strengthIso[w.iso] = true;
  });
  var days = [], minutes = 0, strengthDays = 0;
  for (var i = 0; i < 7; i++) {
    var iso = shiftIso_(weekStart, i);
    var m = Math.round((health[iso] && health[iso].exerciseMinutes) || 0);
    var strength = strengthIso[iso] === true;
    minutes += m;
    if (strength) strengthDays++;
    days.push({ iso: iso, minutes: m, strength: strength });
  }
  return {
    weekStart: weekStart,
    weekEnd: shiftIso_(weekStart, 6),
    activeMinutes: minutes,
    activeTarget: ACTIVE_MINUTES_TARGET,
    strengthDays: strengthDays,
    strengthTarget: STRENGTH_DAYS_TARGET,
    days: days,
    met: minutes >= ACTIVE_MINUTES_TARGET && strengthDays >= STRENGTH_DAYS_TARGET,
    message: guidelineMessage_(minutes, strengthDays)
  };
}

API_FUNCTIONS.getExerciseCatalogue = getExerciseCatalogue;
API_FUNCTIONS.logStrengthSet = logStrengthSet;
API_FUNCTIONS.deleteStrengthSet = deleteStrengthSet;
API_FUNCTIONS.getStrengthDay = getStrengthDay;
API_FUNCTIONS.getExerciseHistory = getExerciseHistory;
API_FUNCTIONS.getStrengthSummary = getStrengthSummary;
API_FUNCTIONS.getMuscleBalance = getMuscleBalance;
API_FUNCTIONS.getActivityGuideline = getActivityGuideline;
