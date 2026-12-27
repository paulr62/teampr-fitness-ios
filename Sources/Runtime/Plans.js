// =====================================================================
// GUIDED PLANS AND STRETCH ROUTINES
// =====================================================================
// PlanProgress: PlanId | StartIso | Week | Session | DoneIso | Source | Done
//   The row with Week 0 marks the active plan (one at a time). Other rows are
//   sessions ticked or unticked by hand (Source 'manual'). Automatic ticks are
//   worked out from Workouts and Strength each time, so they are never stored.

SHEETS.PLAN_PROGRESS = 'PlanProgress';
var GP_HEADERS = ['PlanId', 'StartIso', 'Week', 'Session', 'DoneIso', 'Source', 'Done'];
// Which days of each plan week (counting from the start date) have a session.
var GP_DAYS = { 3: [0, 2, 4], 5: [0, 1, 2, 4, 5] };

// ---------- schedules ----------

function gpCardio_(label, minutes, effort) { return { label: label, minutes: minutes, effort: effort }; }

function gpStrengthSchedule_() {
  // Name, then whether the move is counted in seconds (held) rather than reps.
  var a = [['Goblet squat'], ['Push-up'], ['Dumbbell row'], ['Glute bridge'], ['Plank', true]];
  var b = [['Romanian deadlift'], ['Overhead press'], ['Lat pulldown'], ['Lunge'], ['Dead bug', true]];
  // sets, reps, seconds for held moves; one entry per week.
  var weeks = [[2, 8, 20], [2, 10, 20], [2, 10, 25], [2, 12, 25], [3, 8, 30], [3, 10, 30], [3, 10, 35], [3, 12, 40]];
  var out = [];
  var count = 0;
  weeks.forEach(function(w, i) {
    var sessions = [];
    for (var n = 1; n <= 3; n++) {
      var isA = count % 2 === 0;
      count++;
      var items = (isA ? a : b).map(function(m) {
        return { exercise: m[0], sets: w[0], reps: m[1] ? w[2] : w[1] };
      });
      sessions.push({ n: n, title: isA ? 'Full body A' : 'Full body B', items: items });
    }
    out.push({ week: i + 1, sessions: sessions });
  });
  return out;
}

function gpWalkingSchedule_() {
  // Total minutes and brisk minutes for each week.
  var weeks = [[20, 5], [23, 7], [25, 10], [30, 12], [32, 15], [35, 20], [40, 25], [45, 30]];
  return weeks.map(function(w, i) {
    var total = w[0];
    var brisk = w[1];
    var sessions = [];
    for (var n = 1; n <= 5; n++) {
      var items;
      if (n === 2 || n === 4) {
        items = [gpCardio_('Steady walk at a comfortable pace', total, 'walk')];
      } else if (n === 3) {
        var first = Math.ceil(brisk / 2);
        items = [gpCardio_('Easy warm-up', 5, 'easy'), gpCardio_('Brisk walk', first, 'brisk'),
          gpCardio_('Easy walk', 3, 'easy'), gpCardio_('Brisk walk', brisk - first, 'brisk')];
        var rest = total - 8 - brisk;
        if (rest > 0) items.push(gpCardio_('Easy cool-down', rest, 'easy'));
      } else {
        var warm = Math.ceil((total - brisk) / 2);
        items = [gpCardio_('Easy warm-up', warm, 'easy'), gpCardio_('Brisk walk', brisk, 'brisk'),
          gpCardio_('Easy cool-down', total - brisk - warm, 'easy')];
      }
      var title = (n === 2 || n === 4 ? 'Steady walk ' : 'Brisk walk ') + total + ' minutes';
      sessions.push({ n: n, title: title, items: items });
    }
    return { week: i + 1, sessions: sessions };
  });
}

function gpRunningSchedule_() {
  function warm() { return gpCardio_('Warm-up walk', 5, 'walk'); }
  function run(m) { return gpCardio_('Run gently', m, 'run'); }
  function walk(m) { return gpCardio_('Walk to recover', m, 'walk'); }
  function block(label, m) { return gpCardio_(label, m, 'run'); }
  function session(n, title, items) { return { n: n, title: title, items: [warm()].concat(items) }; }
  function same(title, items) {
    return [1, 2, 3].map(function(n) {
      return session(n, title, items.map(function(x) { return gpCardio_(x.label, x.minutes, x.effort); }));
    });
  }
  var weeks = [
    same('Short runs', [block('Run 1 min, then walk 90 s. Do this 8 times', 20)]),
    same('A little longer', [block('Run 90 s, then walk 2 min. Do this 6 times', 21)]),
    same('Three-minute runs', [block('Run 90 s, walk 90 s, run 3 min, walk 3 min. Do this twice', 18)]),
    same('Five-minute runs', [run(3), walk(1.5), run(5), walk(2.5), run(3), walk(1.5), run(5)]),
    [
      session(1, 'Three runs of five', [run(5), walk(3), run(5), walk(3), run(5)]),
      session(2, 'Two runs of eight', [run(8), walk(5), run(8)]),
      session(3, 'First 20-minute run', [run(20)])
    ],
    [
      session(1, 'Five, eight and five', [run(5), walk(3), run(8), walk(3), run(5)]),
      session(2, 'Two runs of ten', [run(10), walk(3), run(10)]),
      session(3, '25-minute run', [run(25)])
    ],
    same('25-minute run', [run(25)]),
    same('28-minute run', [run(28)]),
    same('30-minute run', [run(30)])
  ];
  return weeks.map(function(sessions, i) { return { week: i + 1, sessions: sessions }; });
}

var GP_PLANS = [
  { id: 'strength-beginner', title: 'Beginner strength', kind: 'strength', level: 'Beginner', weeks: 8, perWeek: 3,
    summary: 'Full-body sessions, alternating A and B. Start light, rest between sets, and do push-ups against a wall or on your knees if you need to.',
    build: gpStrengthSchedule_ },
  { id: 'walking', title: 'Walking', kind: 'walking', level: 'Beginner', weeks: 8, perWeek: 5,
    summary: 'Build from 20 to 45 minutes. Brisk means you can still talk, but singing would be hard.',
    build: gpWalkingSchedule_ },
  { id: 'couch-to-5k', title: 'Couch to 5k', kind: 'running', level: 'Beginner', weeks: 9, perWeek: 3,
    summary: 'Run and walk intervals that build to 30 minutes of running. Go slowly, walk for a few minutes afterwards, and repeat a week whenever you like.',
    build: gpRunningSchedule_ }
];

function gpFind_(id) {
  for (var i = 0; i < GP_PLANS.length; i++) if (GP_PLANS[i].id === id) return GP_PLANS[i];
  return null;
}

function gpSummary_(p) {
  return { id: p.id, title: p.title, summary: p.summary, weeks: p.weeks, perWeek: p.perWeek, kind: p.kind, level: p.level };
}

function getPlans() { return GP_PLANS.map(gpSummary_); }

function getPlan(id) {
  var p = gpFind_(id);
  if (!p) throw new Error('Unknown plan.');
  var out = gpSummary_(p);
  out.schedule = p.build();
  return out;
}

// ---------- stored state ----------

function gpRows_() {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.PLAN_PROGRESS);
  if (!sheet || sheet.getLastRow() < 2) return [];
  return sheet.getDataRange().getValues().slice(1).map(function(r, i) {
    return { row: i + 2, id: String(r[0]), startIso: toIso_(r[1]), week: toNumber_(r[2]), n: toNumber_(r[3]),
      doneIso: toIso_(r[4]), done: toNumber_(r[6]) === 1 };
  });
}

function gpClear_() {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.PLAN_PROGRESS);
  if (sheet && sheet.getLastRow() > 1) sheet.deleteRows(2, sheet.getLastRow() - 1);
}

function gpDate_(value) {
  var iso = inputIso_(value);
  if (isoOf_(isoToDate_(iso)) !== iso) throw new Error('Invalid date.');
  return iso;
}

function startPlan(id, startIso) {
  var p = gpFind_(id);
  if (!p) throw new Error('Unknown plan.');
  var start = gpDate_(startIso);
  var sheet = getOrCreateSheet_(SHEETS.PLAN_PROGRESS, GP_HEADERS);
  gpClear_();
  sheet.appendRow([p.id, start, 0, 0, '', 'start', '']);
  return getActivePlan(todayIso_());
}

function stopPlan() {
  gpClear_();
  return true;
}

// ---------- automatic ticks ----------

// Days that had at least one Strength set (sheet written by Strength.js).
function gpStrengthDays_() {
  var days = {};
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName('Strength');
  if (!sheet || sheet.getLastRow() < 2) return days;
  var data = sheet.getDataRange().getValues();
  var head = data[0].map(function(h) { return String(h).trim(); });
  var col = Math.max(0, head.indexOf('Date'));
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][col]);
    if (iso) days[iso] = true;
  }
  return days;
}

// Longest walking or running workout on each day, in minutes.
function gpCardioDays_() {
  var days = {};
  readWorkouts_().forEach(function(w) {
    if (!/walk|run|jog/i.test(w.type)) return;
    days[w.iso] = Math.max(days[w.iso] || 0, w.mins || 0);
  });
  return days;
}

function gpMinutes_(session) {
  return session.items.reduce(function(sum, x) { return sum + (x.minutes || 0); }, 0);
}

// Ticks for one plan week: {n: true}. Each day of activity ticks at most one
// session: the one planned for that day if possible, otherwise the earliest open one.
function gpWeekTicks_(kind, week, weekStart, offsets, iso, manual, activity) {
  var done = {};
  var used = {};
  week.sessions.forEach(function(s) {
    var m = manual[week.week + ':' + s.n];
    if (m && m.done) { done[s.n] = true; used[m.doneIso] = true; }
  });
  for (var d = 0; d < 7; d++) {
    var day = shiftIso_(weekStart, d);
    if (day > iso) break;
    if (used[day] || !activity[day]) continue;
    var open = week.sessions.filter(function(s) {
      return !done[s.n] && (kind === 'strength' || activity[day] >= 0.8 * gpMinutes_(s));
    });
    if (!open.length) continue;
    var planned = open.filter(function(s) { return offsets[s.n - 1] === d; });
    done[(planned[0] || open[0]).n] = true;
  }
  // An untick by hand wins, without moving that day's activity to another session.
  week.sessions.forEach(function(s) {
    var m = manual[week.week + ':' + s.n];
    if (m && !m.done) delete done[s.n];
  });
  return done;
}

// ---------- active plan ----------

function gpState_() {
  var rows = gpRows_();
  var start = null;
  var manual = {};
  rows.forEach(function(r) {
    if (r.week === 0) start = r;
  });
  if (!start || !start.startIso || !gpFind_(start.id)) return null;
  rows.forEach(function(r) {
    if (r.week > 0 && r.id === start.id) manual[r.week + ':' + r.n] = r;
  });
  return { plan: gpFind_(start.id), startIso: start.startIso, manual: manual };
}

function getActivePlan(dateString) {
  var iso = gpDate_(dateString);
  var st = gpState_();
  if (!st) return null;
  var p = st.plan;
  var schedule = p.build();
  var offsets = GP_DAYS[p.perWeek];
  var elapsed = daysBetween_(isoToDate_(st.startIso), isoToDate_(iso));
  var rawWeek = Math.floor(Math.max(0, elapsed) / 7) + 1;
  var week = Math.min(p.weeks, rawWeek);
  var activity = p.kind === 'strength' ? gpStrengthDays_() : gpCardioDays_();

  var total = 0;
  var done = 0;
  var today = null;
  var next = null;
  var thisWeek = [];
  var upcoming = [];
  var horizon = shiftIso_(iso, 14);

  schedule.forEach(function(w) {
    var weekStart = shiftIso_(st.startIso, (w.week - 1) * 7);
    var ticks = gpWeekTicks_(p.kind, w, weekStart, offsets, iso, st.manual, activity);
    w.sessions.forEach(function(s) {
      var date = shiftIso_(weekStart, offsets[s.n - 1]);
      var isDone = !!ticks[s.n];
      var full = { week: w.week, n: s.n, title: s.title, items: s.items, done: isDone, iso: date };
      total++;
      if (isDone) done++;
      if (w.week === week) thisWeek.push({ n: s.n, done: isDone, iso: date, title: s.title, items: s.items, week: w.week });
      if (date === iso) today = full;
      if (!isDone && date > iso && !next) next = full;
      if (!isDone && date >= iso && date <= horizon) upcoming.push(full);
    });
  });

  return {
    id: p.id, title: p.title, kind: p.kind, startIso: st.startIso,
    week: week, weeks: p.weeks, perWeek: p.perWeek,
    finished: elapsed >= p.weeks * 7 || done === total,
    todaySession: today, nextSession: next,
    done: done, total: total,
    sessionsThisWeek: thisWeek, upcoming: upcoming
  };
}

function markPlanSession(week, n, done) {
  var st = gpState_();
  if (!st) throw new Error('No plan is active.');
  var w = Number(week);
  var s = Number(n);
  if (w !== Math.floor(w) || s !== Math.floor(s) || !(w >= 1 && w <= st.plan.weeks) || !(s >= 1 && s <= st.plan.perWeek)) {
    throw new Error('That session is not in this plan.');
  }
  if (done !== true && done !== false) throw new Error('Say whether the session is done.');
  var today = todayIso_();
  var sheet = getOrCreateSheet_(SHEETS.PLAN_PROGRESS, GP_HEADERS);
  var values = [st.plan.id, st.startIso, w, s, today, 'manual', done ? 1 : 0];
  var existing = st.manual[w + ':' + s];
  if (existing) sheet.getRange(existing.row, 1, 1, values.length).setValues([values]);
  else sheet.appendRow(values);
  return getActivePlan(today);
}

// ---------- stretch and mobility routines ----------

function gpMove_(name, seconds, cue, symbol) { return { name: name, seconds: seconds, cue: cue, symbol: symbol }; }

function getRoutines() {
  return [
    { id: 'morning', title: 'Morning mobility', minutes: 8, moves: [
      gpMove_('March on the spot', 60, 'Lift your feet gently and let your arms swing.', 'figure.walk'),
      gpMove_('Shoulder rolls', 45, 'Roll slowly backwards, then forwards.', 'figure.cooldown'),
      gpMove_('Neck turns', 45, 'Look left, then right, only as far as is comfortable.', 'figure.mind.and.body'),
      gpMove_('Reach up and over', 60, 'Stand tall, reach up and lean a little to each side.', 'figure.flexibility'),
      gpMove_('Hip circles', 60, 'Hands on hips. Small circles, then change direction.', 'figure.cooldown'),
      gpMove_('Cat and cow', 60, 'On hands and knees or seated, gently round then arch your back.', 'figure.yoga'),
      gpMove_('Sit to stand', 60, 'Rise from a sturdy chair, then sit down slowly.', 'figure.stand'),
      gpMove_('Ankle circles', 45, 'Hold a wall. Circle one ankle, then the other.', 'figure.flexibility'),
      gpMove_('Slow breathing', 45, 'Breathe in through your nose and out slowly.', 'figure.mind.and.body')
    ] },
    { id: 'after-walk', title: 'After a walk', minutes: 6, moves: [
      gpMove_('Easy stroll', 60, 'Slow down and let your breathing settle.', 'figure.walk'),
      gpMove_('Calf stretch, left', 45, 'Hands on a wall, left leg back, heel down.', 'figure.cooldown'),
      gpMove_('Calf stretch, right', 45, 'Hands on a wall, right leg back, heel down.', 'figure.cooldown'),
      gpMove_('Front of thigh, left', 45, 'Hold a wall and draw your left heel towards you.', 'figure.flexibility'),
      gpMove_('Front of thigh, right', 45, 'Hold a wall and draw your right heel towards you.', 'figure.flexibility'),
      gpMove_('Back of thigh, left', 45, 'Left heel forward, hinge at the hips with a long back.', 'figure.flexibility'),
      gpMove_('Back of thigh, right', 45, 'Right heel forward, hinge at the hips with a long back.', 'figure.flexibility'),
      gpMove_('Slow breathing', 30, 'Stand relaxed and breathe out slowly.', 'figure.mind.and.body')
    ] },
    { id: 'desk-break', title: 'Desk break', minutes: 5, moves: [
      gpMove_('Stand and reach', 40, 'Stand up and reach towards the ceiling.', 'figure.stand'),
      gpMove_('Shoulder blade squeeze', 40, 'Draw your shoulders back and down, then relax.', 'figure.cooldown'),
      gpMove_('Chest opener', 40, 'Clasp your hands behind you, or hold the chair, and lift your chest.', 'figure.flexibility'),
      gpMove_('Seated twist, left', 30, 'Sit tall and turn gently to the left.', 'figure.yoga'),
      gpMove_('Seated twist, right', 30, 'Sit tall and turn gently to the right.', 'figure.yoga'),
      gpMove_('Wrist circles', 40, 'Circle your wrists both ways and open your fingers.', 'figure.cooldown'),
      gpMove_('Walk about', 60, 'Take a few easy steps around the room.', 'figure.walk'),
      gpMove_('Look far away', 20, 'Rest your eyes on something in the distance.', 'figure.mind.and.body')
    ] }
  ];
}

API_FUNCTIONS.getPlans = getPlans;
API_FUNCTIONS.getPlan = getPlan;
API_FUNCTIONS.startPlan = startPlan;
API_FUNCTIONS.stopPlan = stopPlan;
API_FUNCTIONS.getActivePlan = getActivePlan;
API_FUNCTIONS.markPlanSession = markPlanSession;
API_FUNCTIONS.getRoutines = getRoutines;
