// =====================================================================
// Team PR Fitness - Google Apps Script backend (v2)
// =====================================================================
//
// SHEETS (existing formats are preserved)
//   UserProfile   A2 Feet | B2 Inches | C2 Gender (Male/Female) | D2 Activity multiplier
//                 F2 Weight lbs (auto-updated) | G2 Calorie target | H2 Protein target
//                 I2 Fiber target | J2 Age
//                 NEW (optional): K2 Goal weight lbs | L2 Daily deficit kcal (default 500)
//                 NEW (written by script): M2 Maintenance estimate | N2 Maintenance source
//   DailyLog      Date | Time | Food | Calories | Protein | Fiber | Steps | Meal | Grams
//                 (Meal and Grams are new columns H and I; older rows still work without them)
//   Favourites    created automatically - your starred foods (works on any device)
//   FoodMemory    created automatically - your corrected portions/values, reused in
//                 future Gemini estimates. Delete a row to make the app forget it.
//   WeightHistory Date | Weight (lbs)            <- column A dates, column B lbs (unchanged)
//   SavedMeals    created automatically
//   HealthMetrics created automatically:
//                 Date | Steps | ActiveEnergy | RestingHR | HRV | SleepHours | ExerciseMinutes | BodyFat | Updated
//
// SCRIPT PROPERTIES (Project Settings > Script properties)
//   GEMINI_API_KEY  required for food analysis - free key from https://aistudio.google.com/apikey
//   GEMINI_MODEL    optional override (default gemini-2.5-flash; the script will find a
//                   current Flash model automatically if that one is retired)
//   The old FATSECRET_* properties can be deleted.
//
// ONE-OFF SETUP
//   1. Paste this file and Index.html into the project, add GEMINI_API_KEY.
//   2. Run setup() once from the editor and approve the permissions prompt.
//      It creates the new sheets/headers, copies old "Apple Health Steps" rows into
//      HealthMetrics, and adds a daily 4am trigger that recalculates your targets.
//   3. Deploy > Manage deployments > Edit (pencil) > Version: New version > Deploy.
//      Editing the existing deployment keeps the same web app URL your Shortcut uses.
//
// APPLE HEALTH / SCALE WEBHOOK (doPost)
//   POST JSON to the web app URL. Every key is optional - send whatever you have:
//   {
//     "date": "2026-10-16",          // optional, defaults to today. ISO 8601 datetimes are fine.
//     "steps": 9421,
//     "activeEnergy": 512,           // kcal
//     "restingHR": 58,               // bpm
//     "hrv": 47,                     // ms (SDNN)
//     "sleepHours": 7.4,             // or "sleepMinutes" / "sleepSeconds"
//     "sleepSamples": "2026-10-20T00:10:00+01:00 | 2026-10-20T00:40:00+01:00 | Core\n..."
//                                    // preferred: one line per sample; overlaps are merged
//     "exerciseMinutes": 34,
//     "bodyFat": 21.3,               // % (0.213 also accepted)
//     "weight": 84.2,                // from your scale via Apple Health
//     "weightUnit": "kg",            // "kg", "lb" or "st" - defaults to lb
//     "weights": [ {"date": "2026-10-14", "weight": 84.6, "unit": "kg"} ]   // optional backfill
//   }
//     "workouts": [ {"start": "2026-10-18T14:58:10+01:00", "type": "Walking", "durationMin": 53,
//                    "calories": 446, "distanceKm": 5.37, "avgHR": 129} ]   // added to the Workouts tab
//   The old payload {"steps": 1234} still works.
// =====================================================================

var SHEETS = {
  PROFILE: 'UserProfile',
  DAILY: 'DailyLog',
  WEIGHT: 'WeightHistory',
  MEALS: 'SavedMeals',
  HEALTH: 'HealthMetrics',
  FAVS: 'Favourites',
  MEMORY: 'FoodMemory',
  WORKOUTS: 'Workouts',
  MOUNJARO: 'Mounjaro',
  SIDE_EFFECTS: 'SideEffects',
  PENS: 'MounjaroPens',
  PLAN: 'MealPlan',
  WATER: 'Water',
  FREEZER: 'Freezer'
};

var HEALTH_FIELDS = [
  { key: 'steps',           header: 'Steps' },
  { key: 'activeEnergy',    header: 'ActiveEnergy' },
  { key: 'restingHR',       header: 'RestingHR' },
  { key: 'hrv',             header: 'HRV' },
  { key: 'sleepHours',      header: 'SleepHours' },
  { key: 'exerciseMinutes', header: 'ExerciseMinutes' },
  { key: 'bodyFat',         header: 'BodyFat' }
];

var STEPS_ROW_NAME = 'Apple Health Steps';  // legacy rows in DailyLog
var TREND_ALPHA = 0.1;                      // smoothing factor for trend weight
var KCAL_PER_LB = 3500;
var MAINT_WINDOW_DAYS = 28;                 // look-back for adaptive maintenance
var MIN_LOGGED_KCAL = 800;                  // a day below this counts as "not fully logged"
var DEFAULT_DEFICIT = 500;

// --- Plans (UserProfile Q2 = plan, R2 = pace, S2 = water ml, T2 = step target) ---
// lose:     moderate 500 kcal/day deficit, intense 750 (never more than 25% of maintenance)
// maintain: no deficit, a +/- 3 lb band around your goal weight (or current trend)
// glp1:     small 300 kcal deficit - the medicine already cuts appetite, so the
//           focus is eating enough protein, fibre and calories to protect muscle
// blank:    'Custom' - uses the Daily Deficit in L2, as before plans existed
var PLAN_LABELS = { lose: 'Lose weight', maintain: 'Maintain weight', glp1: 'Support GLP-1' };
var PLAN_DEFICITS = { moderate: 500, intense: 750 };
var GLP1_DEFICIT = 300;
var MAINTAIN_BAND_LBS = 3;
var DEFAULT_STEP_TARGET = 8000;

var GEMINI_DEFAULT_MODEL = 'gemini-2.5-flash';
var GEMINI_FALLBACK_MODEL = 'gemini-2.5-flash-lite'; // separate, usually larger free quota
var GEMINI_BASE = 'https://generativelanguage.googleapis.com/v1beta/';
var OFF_PRODUCT_URL = 'https://world.openfoodfacts.org/api/v2/product/';
var DAY_MS = 86400000;

function doGet() {
  return HtmlService.createHtmlOutputFromFile('Index')
    .setTitle('Team PR Fitness')
    .addMetaTag('viewport', 'width=device-width, initial-scale=1');
}

// =====================================================================
// GENERAL HELPERS
// =====================================================================

function getSheet_(name) {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(name);
  if (!sheet) throw new Error('Missing sheet: ' + name);
  return sheet;
}

function toNumber_(value, fallback) {
  var n = Number(value);
  return (value !== '' && value !== null && isFinite(n)) ? n : (fallback || 0);
}

function cleanNumber_(value) {
  if (value === null || value === undefined || value === '') return null;
  if (typeof value === 'number') return isFinite(value) ? value : null;
  var m = String(value).replace(/,/g, '').match(/-?\d+(\.\d+)?/);
  return m ? Number(m[0]) : null;
}

function round1_(n) { return Math.round(n * 10) / 10; }
function round2_(n) { return Math.round(n * 100) / 100; }

function tz_() { return Session.getScriptTimeZone(); }
function pad2_(n) { return (n < 10 ? '0' : '') + n; }
function isoOf_(d) { return d.getFullYear() + '-' + pad2_(d.getMonth() + 1) + '-' + pad2_(d.getDate()); }
function isoToDate_(iso) { var p = iso.split('-').map(Number); return new Date(p[0], p[1] - 1, p[2]); }
function isoToKey_(iso) { var p = iso.split('-'); return p[2] + '/' + p[1] + '/' + p[0]; }
function addDays_(d, n) { return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n); }
function daysBetween_(a, b) {
  var ma = new Date(a.getFullYear(), a.getMonth(), a.getDate());
  var mb = new Date(b.getFullYear(), b.getMonth(), b.getDate());
  return Math.round((mb - ma) / DAY_MS);
}
function shiftIso_(iso, n) { return isoOf_(addDays_(isoToDate_(iso), n)); }
function todayIso_() { return Utilities.formatDate(new Date(), tz_(), 'yyyy-MM-dd'); }

// Accepts sheet Dates, "dd/MM/yyyy", "yyyy-MM-dd" and ISO 8601 datetimes.
function toIso_(value) {
  if (value instanceof Date && !isNaN(value.getTime())) {
    return Utilities.formatDate(value, tz_(), 'yyyy-MM-dd');
  }
  var s = String(value === null || value === undefined ? '' : value).trim();
  if (!s) return '';
  var m = s.match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (m) return m[1] + '-' + m[2] + '-' + m[3];
  m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})/);
  if (m) {
    var day = Number(m[1]), month = Number(m[2]);
    if (month > 12 && day <= 12) { var t = day; day = month; month = t; } // US-style MM/dd
    if (month < 1 || month > 12 || day < 1 || day > 31) return '';
    return m[3] + '-' + pad2_(month) + '-' + pad2_(day);
  }
  var d = new Date(s);
  return isNaN(d.getTime()) ? '' : Utilities.formatDate(d, tz_(), 'yyyy-MM-dd');
}

function dateToKey_(value) {
  var iso = toIso_(value);
  return iso ? isoToKey_(iso) : '';
}

function inputIso_(dateString) {
  if (!dateString) return todayIso_();
  var iso = toIso_(dateString);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(iso)) throw new Error('Invalid date.');
  return iso;
}

function timeToString_(value) {
  if (value instanceof Date && !isNaN(value.getTime())) {
    return Utilities.formatDate(value, tz_(), 'HH:mm');
  }
  return String(value || '').substring(0, 5);
}

function jsonOut_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}

// =====================================================================
// PROFILE
// =====================================================================

function readProfile_() {
  var r = getSheet_(SHEETS.PROFILE).getRange('A2:V2').getValues()[0];
  var deficitRaw = cleanNumber_(r[11]);
  var mode = String(r[14] || '').trim().toLowerCase();
  var pct = cleanNumber_(r[15]);
  return {
    feet: toNumber_(r[0]),
    inches: toNumber_(r[1]),
    gender: String(r[2] || '').trim(),
    activity: toNumber_(r[3], 1.2) || 1.2,
    weightLbs: toNumber_(r[5]),
    startWeight: cleanNumber_(r[4]),
    storedCals: toNumber_(r[6], 2000),
    storedPro: toNumber_(r[7], 150),
    storedFib: toNumber_(r[8], 30),
    age: toNumber_(r[9]),
    goalWeight: cleanNumber_(r[10]),
    deficit: deficitRaw === null ? DEFAULT_DEFICIT : deficitRaw,
    // Exercise calories:
    //   'sedentary' (default) = base target is a do-nothing day, every active kcal is added
    //   'above' = normal target, only active kcal above your usual day added
    //   'off'   = normal target, nothing added
    // pct = share of the active calories added back (default 100).
    exerciseMode: mode === 'all' ? 'sedentary' : (['sedentary', 'above', 'off'].indexOf(mode) >= 0 ? mode : 'sedentary'),
    exercisePct: pct === null ? 100 : Math.min(100, Math.max(0, pct)),
    plan: PLAN_LABELS[String(r[16] || '').trim().toLowerCase()] ? String(r[16]).trim().toLowerCase() : '',
    pace: String(r[17] || '').trim().toLowerCase() === 'intense' ? 'intense' : 'moderate',
    waterMl: cleanNumber_(r[18]),
    stepTarget: cleanNumber_(r[19]),
    stepGoalMode: String(r[20] || '').trim().toLowerCase() === 'grow' ? 'grow' : 'fixed',
    stepGoalMax: cleanNumber_(r[21])
  };
}

// What the chosen plan means for targets.
function planOf_(profile) {
  var key = profile.plan || '';
  var o = { key: key, pace: profile.pace, label: 'Custom', deficit: profile.deficit,
            proteinPerLb: 0.8, fibrePer1000: 14 };
  if (key === 'lose') { o.deficit = PLAN_DEFICITS[profile.pace]; o.label = PLAN_LABELS.lose + ' (' + profile.pace + ')'; }
  else if (key === 'maintain') { o.deficit = 0; o.label = PLAN_LABELS.maintain; o.proteinPerLb = 0.7; }
  else if (key === 'glp1') { o.deficit = GLP1_DEFICIT; o.label = PLAN_LABELS.glp1; o.fibrePer1000 = 16; }
  return o;
}

// Daily water: 30 ml per kg, between 1.5 and 3 litres, to the nearest 250 ml.
function waterTarget_(profile, weightLbs) {
  if (profile.waterMl && profile.waterMl >= 500) return Math.round(profile.waterMl);
  var kg = (weightLbs || profile.weightLbs || 160) / 2.20462;
  return Math.min(3000, Math.max(1500, Math.round(kg * 30 / 250) * 250));
}

function stepTarget_(profile) {
  return profile.stepTarget && profile.stepTarget >= 1000 ? Math.round(profile.stepTarget) : DEFAULT_STEP_TARGET;
}

// Grow mode: 110% of the average steps over the 14 days before iso, to the nearest 250,
// never below the base target and never above the chosen maximum. Needs 7 days with steps.
function growingStepTarget_(profile, healthMap, iso) {
  var base = profile.stepTarget || 8000;
  var goal = profile.stepGoalMax || 12000;
  var total = 0, days = 0;
  for (var n = 1; n <= 14; n++) {
    var h = healthMap[shiftIso_(iso, -n)];
    if (h && typeof h.steps === 'number' && h.steps > 0) { total += h.steps; days++; }
  }
  if (days < 7) return base;
  var avg = total / days;
  return Math.min(goal, Math.max(base, Math.round((avg * 1.1) / 250) * 250));
}

function ensureProfileHeaders_() {
  var sheet = getSheet_(SHEETS.PROFILE);
  var headers = sheet.getRange('K1:V1').getValues()[0];
  var wanted = ['Goal Weight (lbs)', 'Daily Deficit (kcal)', 'Maintenance (est.)', 'Maintenance Source',
                'Exercise Calories (sedentary/above/off)', 'Exercise Calories %',
                'Plan (lose/maintain/glp1)', 'Pace (moderate/intense)', 'Water Target (ml)', 'Step Target',
                'Step Goal Mode (fixed/grow)', 'Step Goal Max'];
  var changed = false;
  for (var i = 0; i < wanted.length; i++) {
    if (!headers[i]) { headers[i] = wanted[i]; changed = true; }
  }
  if (changed) sheet.getRange('K1:V1').setValues([headers]);
  if (sheet.getRange('L2').getValue() === '') sheet.getRange('L2').setValue(DEFAULT_DEFICIT);
}

// =====================================================================
// WEIGHT SERIES + TREND (exponential moving average)
// =====================================================================

// Weigh-ins dated after today are left out (they are almost always a
// typo'd year or a US-format date) and reported back as warnings.
function readWeightSeries_() {
  var data = getSheet_(SHEETS.WEIGHT).getDataRange().getValues();
  var today = todayIso_();
  var byIso = {};
  var skipped = [];
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    var w = Number(data[i][1]);
    if (!iso || !isFinite(w) || w <= 0) continue;
    if (iso > today) { skipped.push({ row: i + 1, date: iso, weight: w }); continue; }
    byIso[iso] = w; // last entry for a day wins
  }
  var series = Object.keys(byIso).sort().map(function(iso) {
    return { iso: iso, weight: byIso[iso] };
  });
  series.skipped = skipped;
  return series;
}

var MAX_GAP_DAYS = 14; // longer gaps break the trend instead of being bridged

// Returns one entry per calendar day from first to last weigh-in.
// Short gaps are linearly interpolated before smoothing so they don't
// distort the trend. weight is null on days without a weigh-in. A gap
// longer than MAX_GAP_DAYS restarts the trend at the next weigh-in and
// leaves a single {trend: null} marker so the chart line breaks.
function computeTrend_(series, alpha) {
  alpha = alpha || TREND_ALPHA;
  var daily = [];
  if (!series.length) return daily;

  var trend = series[0].weight;
  for (var i = 0; i < series.length; i++) {
    var cur = series[i];
    if (i > 0) {
      var prev = series[i - 1];
      var prevDate = isoToDate_(prev.iso);
      var gap = daysBetween_(prevDate, isoToDate_(cur.iso));
      if (gap > MAX_GAP_DAYS) {
        daily.push({ iso: isoOf_(addDays_(prevDate, 1)), weight: null, trend: null });
        trend = cur.weight;
        daily.push({ iso: cur.iso, weight: cur.weight, trend: trend });
        continue;
      }
      for (var g = 1; g < gap; g++) {
        var interp = prev.weight + (cur.weight - prev.weight) * g / gap;
        trend = trend + alpha * (interp - trend);
        daily.push({ iso: isoOf_(addDays_(prevDate, g)), weight: null, trend: trend });
      }
      trend = trend + alpha * (cur.weight - trend);
    }
    daily.push({ iso: cur.iso, weight: cur.weight, trend: trend });
  }
  return daily;
}

function trendIndex_(daily) {
  var map = {};
  for (var i = 0; i < daily.length; i++) map[daily[i].iso] = i;
  return map;
}

// Trend on a given day; after the last weigh-in the last trend value holds.
function trendAt_(daily, idx, iso) {
  if (!daily.length) return null;
  if (idx[iso] !== undefined) return daily[idx[iso]].trend;
  if (iso > daily[daily.length - 1].iso) return daily[daily.length - 1].trend;
  return null;
}

function averageBetween_(series, startIso, endIso) {
  var subset = series.filter(function(s) { return s.iso >= startIso && s.iso <= endIso; });
  if (!subset.length) return null;
  return subset.reduce(function(sum, s) { return sum + s.weight; }, 0) / subset.length;
}

// =====================================================================
// ADAPTIVE MAINTENANCE CALORIES
// =====================================================================
// maintenance = average intake on fully-logged days
//               - (trend weight change x 3500) / days in window
// Blended with the Mifflin-St Jeor estimate until there is enough data:
// 7 logged days -> 0% adaptive, 21+ logged days -> 100% adaptive.

function caloriesByIso_(logData) {
  var map = {};
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2]) === STEPS_ROW_NAME) continue;
    var iso = toIso_(logData[i][0]);
    if (!iso) continue;
    map[iso] = (map[iso] || 0) + Math.max(0, toNumber_(logData[i][3]));
  }
  return map;
}

function estimateMaintenance_(daily, calsByIso, endIso, formulaTdee) {
  var startIso = shiftIso_(endIso, -(MAINT_WINDOW_DAYS - 1));
  var idx = trendIndex_(daily);
  var logged = 0, totalKcal = 0, weighIns = 0;

  for (var d = 0; d < MAINT_WINDOW_DAYS; d++) {
    var iso = shiftIso_(startIso, d);
    var kcal = calsByIso[iso] || 0;
    if (kcal >= MIN_LOGGED_KCAL) { logged++; totalKcal += kcal; }
    if (idx[iso] !== undefined && daily[idx[iso]].weight !== null) weighIns++;
  }

  var formula = formulaTdee ? Math.round(formulaTdee) : null;
  var result = {
    formula: formula,
    adaptive: null,
    maintenance: formula,
    loggedDays: logged,
    weighIns: weighIns,
    windowDays: MAINT_WINDOW_DAYS,
    avgIntake: logged ? Math.round(totalKcal / logged) : null,
    trendChangeLbs: null,
    confidence: 0,
    source: 'formula'
  };

  var tStart = trendAt_(daily, idx, shiftIso_(startIso, -1));
  if (tStart === null) tStart = trendAt_(daily, idx, startIso);
  var tEnd = trendAt_(daily, idx, endIso);

  if (logged >= 7 && weighIns >= 3 && tStart !== null && tEnd !== null) {
    var change = tEnd - tStart;
    var adaptive = (totalKcal / logged) - (change * KCAL_PER_LB) / MAINT_WINDOW_DAYS;
    adaptive = Math.min(6000, Math.max(1000, adaptive));

    var w = Math.min(1, Math.max(0, (logged - 7) / 14));
    if (weighIns < 8) w = Math.min(w, 0.5); // sparse weigh-ins: don't fully trust it
    var base = formula || adaptive;

    result.adaptive = Math.round(adaptive);
    result.trendChangeLbs = round1_(change);
    result.confidence = Math.round(w * 100);
    result.maintenance = Math.round(base * (1 - w) + adaptive * w);
    result.source = w >= 1 ? 'adaptive' : (w > 0 ? 'blended' : 'formula');
  }
  return result;
}

function computeTargets_(profile, daily, calsByIso, healthMap) {
  var latestTrend = daily.length ? daily[daily.length - 1].trend : null;
  var weight = latestTrend || profile.weightLbs;
  var totalInches = profile.feet * 12 + profile.inches;
  if (!(weight > 0) || !(profile.age > 0) || !(totalInches > 0)) return null;

  var kg = weight / 2.20462;
  var cm = totalInches * 2.54;
  var bmr = 10 * kg + 6.25 * cm - 5 * profile.age;
  var g = profile.gender.toLowerCase();
  if (g === 'male') bmr += 5;
  else if (g === 'female') bmr -= 161;

  var formula = bmr * profile.activity;
  var yesterday = shiftIso_(todayIso_(), -1); // today's log is still incomplete
  var m = estimateMaintenance_(daily, calsByIso, yesterday, formula);
  var plan = planOf_(profile);
  var deficit = plan.deficit;
  if (plan.key && m.maintenance) deficit = Math.min(deficit, Math.round(m.maintenance * 0.25));
  m.deficit = deficit;
  m.bmr = Math.round(bmr);
  m.mode = profile.exerciseMode;

  // 'sedentary' mode: the base target is a do-nothing day (resting burn), and
  // every active calorie the Watch logs is added on top during the day.
  // Resting burn = BMR + ~10% for digesting food. Once adaptive maintenance has
  // data, your real resting burn is learned as (measured maintenance - average
  // Watch active kcal over the same 28 days), which also corrects for the Watch
  // over- or under-estimating.
  var base = m.maintenance;
  if (profile.exerciseMode === 'sedentary') {
    var formulaRest = bmr * 1.1;
    var rest = formulaRest, avgActive = null;
    if (healthMap) {
      var sum = 0, n = 0;
      for (var d = 0; d < MAINT_WINDOW_DAYS; d++) {
        var h = healthMap[shiftIso_(yesterday, -d)];
        if (h && h.activeEnergy !== null && h.activeEnergy > 0) { sum += h.activeEnergy; n++; }
      }
      if (n >= 7) avgActive = sum / n;
    }
    if (m.adaptive && avgActive !== null && m.confidence > 0) {
      var learned = Math.min(bmr * 1.5, Math.max(bmr * 0.85, m.adaptive - avgActive));
      var w = m.confidence / 100;
      rest = formulaRest * (1 - w) + learned * w;
      m.learnedResting = Math.round(learned);
    }
    m.formulaResting = Math.round(formulaRest);
    m.resting = Math.round(rest);
    m.avgActive = avgActive === null ? null : Math.round(avgActive);
    base = rest;
  }

  var floor = (g === 'male') ? 1500 : 1200;
  // In sofa-day mode the safety minimum is applied to the day's total (base +
  // activity) in getUserData, so active days keep the full deficit.
  var raw = Math.round(base - deficit);
  var target = profile.exerciseMode === 'sedentary' ? raw : Math.max(floor, raw);
  m.floor = floor;
  m.floorApplied = profile.exerciseMode !== 'sedentary' && raw < floor;

  return {
    targetCalories: target,
    targetProtein: Math.round(weight * plan.proteinPerLb),
    targetFiber: Math.round((Math.max(floor, target) / 1000) * plan.fibrePer1000),
    targetSteps: stepTarget_(profile),
    targetWater: waterTarget_(profile, weight),
    plan: { key: plan.key, pace: plan.pace, label: plan.label, deficit: deficit },
    maintenance: m,
    basisWeight: round1_(weight)
  };
}

// Extra calories earned from activity on `iso`.
// 'sedentary': every active kcal is added (the base target assumes no activity).
// 'above': the base target already includes a normal day's activity, so only
// active kcal above your usual day (median of the previous 28 days, 7+ days
// of data) are added.
function exerciseCalories_(profile, healthMap, iso) {
  var today = healthMap[iso] ? healthMap[iso].activeEnergy : null;
  var past = [];
  for (var i = 1; i <= 28; i++) {
    var h = healthMap[shiftIso_(iso, -i)];
    if (h && h.activeEnergy !== null && h.activeEnergy > 0) past.push(h.activeEnergy);
  }
  past.sort(function(a, b) { return a - b; });
  var baseline = past.length >= 7
    ? (past.length % 2 ? past[(past.length - 1) / 2] : (past[past.length / 2 - 1] + past[past.length / 2]) / 2)
    : null;

  var mode = profile.exerciseMode, pct = profile.exercisePct / 100, earned = 0;
  if (today !== null && mode === 'sedentary') earned = today * pct;
  else if (today !== null && mode === 'above' && baseline !== null) earned = Math.max(0, today - baseline) * pct;

  return {
    mode: mode,
    pct: profile.exercisePct,
    active: today === null ? null : Math.round(today),
    baseline: baseline === null ? null : Math.round(baseline),
    bonus: Math.round(earned)
  };
}

function calculateTargets() {
  var profile = readProfile_();
  var daily = computeTrend_(readWeightSeries_());
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var t = computeTargets_(profile, daily, calsByIso, healthMap);
  if (!t) throw new Error('Complete your height, weight and age in UserProfile before calculating targets.');

  var sheet = getSheet_(SHEETS.PROFILE);
  sheet.getRange('G2:I2').setValues([[t.targetCalories, t.targetProtein, t.targetFiber]]);
  var mt = t.maintenance;
  sheet.getRange('M2:N2').setValues([[mt.mode === 'sedentary' ? mt.resting : mt.maintenance,
    (mt.mode === 'sedentary' ? 'resting burn, ' : '') + mt.source + ' (' + mt.loggedDays + '/' + MAINT_WINDOW_DAYS + ' days logged)']]);
  return t;
}

// Daily trigger target (created by setup()).
function dailyRecalc() {
  try { calculateTargets(); } catch (e) { console.warn(e.message); }
}

// =====================================================================
// HEALTH METRICS (Apple Health)
// =====================================================================

function getHealthSheet_() {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(SHEETS.HEALTH);
  if (!sheet) {
    sheet = ss.insertSheet(SHEETS.HEALTH);
    var headers = ['Date'].concat(HEALTH_FIELDS.map(function(f) { return f.header; })).concat(['Updated']);
    sheet.appendRow(headers);
    sheet.setFrozenRows(1);
    sheet.getRange('A:A').setNumberFormat('dd/mm/yyyy');
  }
  return sheet;
}

function blankHealth_() {
  var o = {};
  HEALTH_FIELDS.forEach(function(f) { o[f.key] = null; });
  return o;
}

function readHealthMap_() {
  var data = getHealthSheet_().getDataRange().getValues();
  var map = {};
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    if (!iso) continue;
    var o = blankHealth_();
    HEALTH_FIELDS.forEach(function(f, j) {
      var v = data[i][j + 1];
      o[f.key] = (v === '' || v === null) ? null : Number(v);
    });
    map[iso] = o;
  }
  return map;
}

// Old versions stored steps as "Apple Health Steps" rows in DailyLog.
function mergeLegacySteps_(map, logData) {
  var legacy = {};
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2]) !== STEPS_ROW_NAME) continue;
    var iso = toIso_(logData[i][0]);
    if (!iso) continue;
    legacy[iso] = Math.max(legacy[iso] || 0, Math.round(toNumber_(logData[i][6])));
  }
  Object.keys(legacy).forEach(function(iso) {
    if (!map[iso]) map[iso] = blankHealth_();
    if (map[iso].steps === null) map[iso].steps = legacy[iso];
  });
  return map;
}

function upsertHealth_(iso, values) {
  var sheet = getHealthSheet_();
  var data = sheet.getDataRange().getValues();
  var row = -1;
  for (var i = data.length - 1; i >= 1; i--) {
    if (toIso_(data[i][0]) === iso) { row = i + 1; break; }
  }
  if (row === -1) {
    row = sheet.getLastRow() + 1;
    sheet.getRange(row, 1).setValue(isoToDate_(iso)).setNumberFormat('dd/mm/yyyy');
  }
  HEALTH_FIELDS.forEach(function(f, j) {
    if (values[f.key] !== undefined && values[f.key] !== null) {
      sheet.getRange(row, j + 2).setValue(values[f.key]);
    }
  });
  sheet.getRange(row, HEALTH_FIELDS.length + 2).setValue(new Date());
}

function getHealthHistory(days, endDateString) {
  days = Math.min(365, Math.max(7, Number(days) || 30));
  var endIso = inputIso_(endDateString);
  var map = mergeLegacySteps_(readHealthMap_(), getSheet_(SHEETS.DAILY).getDataRange().getValues());
  var out = [];
  for (var i = days - 1; i >= 0; i--) {
    var iso = shiftIso_(endIso, -i);
    var o = map[iso] || blankHealth_();
    var row = { iso: iso, label: Utilities.formatDate(isoToDate_(iso), tz_(), 'dd MMM') };
    HEALTH_FIELDS.forEach(function(f) { row[f.key] = o[f.key]; });
    out.push(row);
  }
  return out;
}

// --- Webhook from Apple Shortcuts ---

function doPost(e) {
  try {
    if (!e || !e.postData || !e.postData.contents) throw new Error('No request body supplied.');
    var payload = JSON.parse(e.postData.contents);
    // Team PR iPhone app: {"api": "<function>", "args": [...], "token": "<API_TOKEN>"}
    if (payload && payload.api) {
      return jsonOut_({ ok: true, result: apiCall_(payload) });
    }
    var lock = LockService.getScriptLock();
    lock.waitLock(10000);
    var saved;
    try {
      saved = ingestHealthPayload_(payload);
    } finally {
      lock.releaseLock();
    }
    return jsonOut_({ ok: true, saved: saved });
  } catch (err) {
    return jsonOut_({ ok: false, error: err.message });
  }
}

// =====================================================================
// API FOR THE TEAM PR IPHONE APP
// =====================================================================
// The app calls the same functions the web page uses, through doPost:
//   {"api": "getUserData", "args": ["2026-12-08"], "token": "<API_TOKEN>"}
// Only the functions listed below can be called, and only with the token.
// One-off: run createApiToken() from the editor, copy the token from the
// log (View > Logs) into the app's Settings, with this web app's /exec URL.

var API_FUNCTIONS = {
  getUserData: getUserData, getWeightHistory: getWeightHistory, saveWeight: saveWeight, deleteWeight: deleteWeight,
  calculateTargets: calculateTargets, getSettings: getSettings, saveSettings: saveSettings,
  getHealthHistory: getHealthHistory, getWorkouts: getWorkouts, getProgress: getProgress, getPatterns: getPatterns,
  analyzeFoodText: analyzeFoodText, analyzeFoodImage: analyzeFoodImage, lookupBarcode: lookupBarcode,
  saveFoodItems: saveFoodItems, deleteDiaryEntry: deleteDiaryEntry, updateDiaryEntry: updateDiaryEntry,
  copyDiary: copyDiary, getRecentFoods: getRecentFoods,
  getFavorites: getFavorites, addFavorite: addFavorite, deleteFavorite: deleteFavorite,
  getFoodMemory: getFoodMemory, forgetFood: forgetFood,
  getSavedMeals: getSavedMeals, saveMealRecipe: saveMealRecipe, deleteMealRecipe: deleteMealRecipe,
  getMounjaro: getMounjaro, logDose: logDose, deleteDose: deleteDose,
  logSideEffects: logSideEffects, deleteSideEffect: deleteSideEffect, logPen: logPen, deletePen: deletePen,
  askMounjaro: askMounjaro, createMounjaroReport: createMounjaroReport,
  askCoach: askCoach, suggestMeals: suggestMeals,
  getMealPlan: getMealPlan, createMealPlan: createMealPlan, saveShoppingTicks: saveShoppingTicks,
  importRecipe: importRecipe, readWeightImage: readWeightImage, addWater: addWater,
  exportCsv: exportCsv, createProgressReport: createProgressReport,
  searchFoods: searchFoods, usualFoods: usualFoods, searchDiary: searchDiary, logFoodText: logFoodText,
  getFreezer: getFreezer, addToFreezer: addToFreezer, useFromFreezer: useFromFreezer, removeFromFreezer: removeFromFreezer,
  explainWeight: explainWeight, weeklyReview: weeklyReview, plateauCheck: plateauCheck, weightFactors: weightFactors, mjPatterns: mjPatterns,
  ingestHealth: function(p) { return ingestHealthPayload_(p || {}); }
};

function apiCall_(p) {
  var expected = PropertiesService.getScriptProperties().getProperty('API_TOKEN');
  if (!expected) throw new Error('The app API is not set up yet. Run createApiToken() in the Apps Script editor.');
  if (String(p.token || '') !== expected) throw new Error('Not authorised: the API token in the app does not match.');
  var fn = API_FUNCTIONS[p.api];
  if (!fn) throw new Error('Unknown API function: ' + p.api);
  return fn.apply(null, Array.isArray(p.args) ? p.args : []);
}

// Run once from the editor. Running it again makes a new token (the old one stops working).
function createApiToken() {
  var token = Utilities.getUuid().replace(/-/g, '') + Utilities.getUuid().replace(/-/g, '');
  PropertiesService.getScriptProperties().setProperty('API_TOKEN', token);
  // Not written to the log (logs are kept by Google). Copy it from Project Settings > Script properties.
  console.log('New API token saved as the API_TOKEN script property (ends ...' + token.slice(-4) + ').');
  return token;
}

function inRange_(n, min, max) { return n !== null && n >= min && n <= max; }

function ingestHealthPayload_(p) {
  var iso = (p.date ? toIso_(p.date) : '') || todayIso_();
  var saved = { date: iso };
  var health = {};

  var steps = cleanNumber_(p.steps);
  if (inRange_(steps, 0, 200000)) health.steps = Math.round(steps);

  var active = cleanNumber_(p.activeEnergy);
  if (inRange_(active, 0, 10000)) health.activeEnergy = Math.round(active);

  var rhr = cleanNumber_(p.restingHR);
  if (inRange_(rhr, 20, 250)) health.restingHR = Math.round(rhr);

  var hrv = cleanNumber_(p.hrv);
  if (inRange_(hrv, 1, 400)) health.hrv = Math.round(hrv);

  var exercise = cleanNumber_(p.exerciseMinutes);
  if (inRange_(exercise, 0, 1440)) health.exerciseMinutes = Math.round(exercise);

  var sh = cleanNumber_(p.sleepHours), sm = cleanNumber_(p.sleepMinutes), ss = cleanNumber_(p.sleepSeconds);
  var sleep = sh !== null ? sh : (sm !== null ? sm / 60 : (ss !== null ? ss / 3600 : null));
  // Raw sleep samples (preferred): overlaps are merged so time isn't counted twice.
  var sleepInfo = p.sleepSamples ? sleepFromSamples_(p.sleepSamples, iso) : null;
  if (sleepInfo && sleepInfo.samples) {
    sleep = sleepInfo.hours;
    saved.sleepCheck = sleepInfo;
  }
  if (inRange_(sleep, 0, 24)) health.sleepHours = round2_(sleep);

  var bf = cleanNumber_(p.bodyFat);
  if (bf !== null && bf > 0 && bf <= 1) bf = bf * 100;
  if (inRange_(bf, 1, 80)) health.bodyFat = round1_(bf);

  if (Object.keys(health).length) {
    upsertHealth_(iso, health);
    saved.health = health;
  }

  var weights = [];
  if (p.weight !== undefined && p.weight !== null && p.weight !== '') {
    weights.push({ iso: iso, value: p.weight, unit: p.weightUnit || p.unit });
  }
  if (Array.isArray(p.weights)) {
    p.weights.forEach(function(w) {
      if (!w) return;
      weights.push({
        iso: toIso_(w.date) || iso,
        value: w.weight !== undefined ? w.weight : w.value,
        unit: w.unit || p.weightUnit
      });
    });
  }

  var savedWeights = [];
  weights.forEach(function(w) {
    var lbs = toLbs_(w.value, w.unit);
    if (lbs === null) return;
    upsertWeight_(w.iso, lbs);
    savedWeights.push({ date: w.iso, lbs: lbs });
  });

  if (savedWeights.length) {
    saved.weights = savedWeights;
    syncProfileWeight_();
    try { calculateTargets(); } catch (e) {}
  }

  var wl = Array.isArray(p.workouts) ? p.workouts : (p.workout && typeof p.workout === 'object' ? [p.workout] : []);
  if (p.workoutLines) wl = wl.concat(parseWorkoutLines_(p.workoutLines));
  if (wl.length) {
    var nw = upsertWorkouts_(wl);
    if (nw) saved.workouts = nw;
  }

  if (!saved.health && !saved.weights && !saved.workouts) {
    throw new Error('Nothing recognised. Expected keys such as steps, weight, sleepHours, restingHR, hrv, activeEnergy, exerciseMinutes, bodyFat, workouts.');
  }
  return saved;
}

// Sleep samples from Shortcuts, one per line (or an array): "start | end | stage".
// Only the night ending on the morning of `iso` is counted (samples starting
// between 6pm the evening before and midday on that date), so the Shortcut can
// simply send the last couple of days. Awake / In Bed are dropped, then
// overlapping asleep periods are merged before adding up - the same
// de-duplication the Health app does.
function sleepFromSamples_(raw, iso) {
  var lines = Array.isArray(raw) ? raw : String(raw).split(/\r?\n/);
  var intervals = [], rawMs = 0, count = 0, skipped = 0, outside = 0, byStage = {};
  var winFrom = null, winTo = null;
  if (iso) {
    winFrom = Utilities.parseDate(shiftIso_(iso, -1) + ' 18:00', tz_(), 'yyyy-MM-dd HH:mm').getTime();
    winTo = Utilities.parseDate(iso + ' 12:00', tz_(), 'yyyy-MM-dd HH:mm').getTime();
  }
  lines.forEach(function(line) {
    var parts = String(line || '').split('|').map(function(s) { return s.trim(); });
    if (parts.length < 2 || !parts[0]) return;
    var stage = (parts[2] || '').toLowerCase();
    if (/awake|in ?bed/.test(stage)) { skipped++; return; }
    var a = new Date(parts[0]).getTime(), b = new Date(parts[1]).getTime();
    if (!isFinite(a) || !isFinite(b) || b <= a) { skipped++; return; }
    if (winFrom !== null && (a < winFrom || a >= winTo)) { outside++; return; }
    intervals.push([a, b]);
    rawMs += b - a;
    count++;
    var key = parts[2] || 'unknown';
    byStage[key] = (byStage[key] || 0) + (b - a);
  });
  Object.keys(byStage).forEach(function(k) { byStage[k] = round2_(byStage[k] / 3600000); });
  intervals.sort(function(x, y) { return x[0] - y[0]; });
  var merged = [];
  intervals.forEach(function(iv) {
    var last = merged[merged.length - 1];
    if (last && iv[0] <= last[1]) last[1] = Math.max(last[1], iv[1]);
    else merged.push([iv[0], iv[1]]);
  });
  var ms = merged.reduce(function(sum, iv) { return sum + (iv[1] - iv[0]); }, 0);
  function hm(t) { return Utilities.formatDate(new Date(t), tz_(), 'dd/MM HH:mm'); }
  return {
    samples: count,
    ignored: skipped,
    otherNights: outside,
    night: winFrom !== null ? hm(winFrom) + ' - ' + hm(winTo) : 'any',
    hours: round2_(ms / 3600000),
    beforeMergeHours: round2_(rawMs / 3600000),
    byStage: byStage,
    // Continuous blocks of sleep, so stray evening/morning chunks stand out.
    blocks: merged.map(function(iv) {
      return hm(iv[0]) + ' - ' + hm(iv[1]) + ' (' + Math.round((iv[1] - iv[0]) / 60000) + 'm)';
    })
  };
}

function toLbs_(value, unit) {
  var n = cleanNumber_(value);
  if (n === null || n <= 0) return null;
  var u = String(unit || '').toLowerCase().trim();
  if (!u && typeof value === 'string') {
    if (/kg/i.test(value)) u = 'kg';
    else if (/st/i.test(value)) u = 'st';
  }
  var lbs;
  if (u.indexOf('kg') === 0 || u.indexOf('kilo') === 0) lbs = n * 2.20462;
  else if (u.indexOf('st') === 0) lbs = n * 14;
  else lbs = n;
  lbs = round1_(lbs);
  return (lbs >= 50 && lbs <= 1000) ? lbs : null;
}

// =====================================================================
// WEIGHT
// =====================================================================

function upsertWeight_(iso, lbs) {
  var sheet = getSheet_(SHEETS.WEIGHT);
  var data = sheet.getDataRange().getValues();
  for (var i = data.length - 1; i >= 1; i--) {
    if (toIso_(data[i][0]) === iso) {
      sheet.getRange(i + 1, 2).setValue(lbs);
      return 'updated';
    }
  }
  sheet.appendRow([isoToKey_(iso), lbs]); // same dd/MM/yyyy format as before
  return 'added';
}

// Keep UserProfile!F2 equal to the most recent weigh-in.
function syncProfileWeight_() {
  var series = readWeightSeries_();
  if (series.length) getSheet_(SHEETS.PROFILE).getRange('F2').setValue(series[series.length - 1].weight);
}

function saveWeight(weightLbs, dateString) {
  weightLbs = Number(weightLbs);
  if (!isFinite(weightLbs) || weightLbs < 50 || weightLbs > 1000) {
    throw new Error('Please enter a weight between 50 and 1000 lbs.');
  }
  var iso = inputIso_(dateString);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    upsertWeight_(iso, round1_(weightLbs));
    syncProfileWeight_();
  } finally {
    lock.releaseLock();
  }
  try { calculateTargets(); } catch (e) {}
  return 'Success';
}

// Removes the weigh-in for a day (all rows for that date). Returns how many were removed.
function deleteWeight(dateString) {
  var iso = inputIso_(dateString);
  var sheet = getSheet_(SHEETS.WEIGHT);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  var removed = 0;
  try {
    var data = sheet.getDataRange().getValues();
    for (var i = data.length - 1; i >= 1; i--) {
      if (toIso_(data[i][0]) === iso) { sheet.deleteRow(i + 1); removed++; }
    }
    if (removed) syncProfileWeight_();
  } finally {
    lock.releaseLock();
  }
  if (removed) { try { calculateTargets(); } catch (e) {} }
  return removed;
}

function getWeightHistory(days) {
  var profile = readProfile_();
  var daily = computeTrend_(readWeightSeries_());
  var n = Number(days) || 0;
  if (n > 0) {
    var cutoff = shiftIso_(todayIso_(), -(n - 1));
    daily = daily.filter(function(d) { return d.iso >= cutoff; });
  }
  return {
    goalWeight: profile.goalWeight,
    points: daily.map(function(d) {
      return {
        iso: d.iso,
        label: Utilities.formatDate(isoToDate_(d.iso), tz_(), 'dd MMM yy'),
        weight: d.weight,
        trend: d.trend === null ? null : round1_(d.trend)
      };
    })
  };
}

// =====================================================================
// DASHBOARD DATA
// =====================================================================

function getUserData(dateString) {
  var iso = inputIso_(dateString);
  var targetKey = isoToKey_(iso);
  var profile = readProfile_();
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var idx = trendIndex_(daily);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var targets = computeTargets_(profile, daily, calsByIso, healthMap);

  // --- Diary ---
  var eatenCals = 0, eatenPro = 0, eatenFib = 0, diary = [];
  for (var i = 1; i < logData.length; i++) {
    if (dateToKey_(logData[i][0]) !== targetKey) continue;
    if (String(logData[i][2] || '') === STEPS_ROW_NAME) continue;
    var entry = diaryEntry_(logData[i], i + 1);
    eatenCals += Math.max(0, toNumber_(logData[i][3]));
    eatenPro += Math.max(0, toNumber_(logData[i][4]));
    eatenFib += Math.max(0, toNumber_(logData[i][5]));
    diary.push(entry);
  }
  diary.sort(function(a, b) { return a.time.localeCompare(b.time); });

  // --- Weight on the selected date ---
  var weightOnDate = null, latest = null;
  for (var s = series.length - 1; s >= 0; s--) {
    if (series[s].iso > iso) continue;
    if (!latest) latest = series[s];
    if (series[s].iso === iso) { weightOnDate = series[s].weight; break; }
  }

  var trendNow = trendAt_(daily, idx, iso);
  var trend7 = trendAt_(daily, idx, shiftIso_(iso, -7));
  var trend28 = trendAt_(daily, idx, shiftIso_(iso, -28));
  var ratePerWeek = null;
  if (trendNow !== null && trend28 !== null) ratePerWeek = (trendNow - trend28) / 4;
  else if (trendNow !== null && trend7 !== null) ratePerWeek = trendNow - trend7;

  var bmiWeight = weightOnDate !== null ? weightOnDate : trendNow;
  var heightM = ((profile.feet * 12 + profile.inches) * 2.54) / 100;
  var bmi = (bmiWeight !== null && heightM > 0) ? (bmiWeight / 2.20462) / (heightM * heightM) : null;

  // --- Previous calendar week (Mon-Sun) vs the week before ---
  var dow = isoToDate_(iso).getDay();
  var weekEnd = shiftIso_(iso, -(dow === 0 ? 7 : dow));
  var weekStart = shiftIso_(weekEnd, -6);
  var prevWeekEnd = shiftIso_(weekStart, -1);
  var prevWeekStart = shiftIso_(prevWeekEnd, -6);
  var weekAvg = averageBetween_(series, weekStart, weekEnd);
  var prevWeekAvg = averageBetween_(series, prevWeekStart, prevWeekEnd);

  // --- Goal projection ---
  var goal = null;
  if (profile.goalWeight && trendNow !== null) {
    var toGo = trendNow - profile.goalWeight;
    goal = { weight: profile.goalWeight, toGo: round1_(toGo), reached: Math.abs(toGo) < 0.5, projectedDate: null };
    if (!goal.reached && ratePerWeek !== null && ratePerWeek !== 0 && (toGo > 0) === (ratePerWeek < 0)) {
      var weeks = Math.abs(toGo / ratePerWeek);
      if (weeks < 156) goal.projectedDate = shiftIso_(iso, Math.round(weeks * 7));
    }
  }

  // --- Plan: the maintain band ---
  var plan = targets ? targets.plan : planOf_(profile);
  if (plan.key === 'maintain') {
    var centre = profile.goalWeight || trendNow;
    if (centre) {
      plan.band = { low: round1_(centre - MAINTAIN_BAND_LBS), high: round1_(centre + MAINTAIN_BAND_LBS), centre: round1_(centre) };
      if (trendNow !== null) plan.band.status = trendNow > plan.band.high ? 'above' : (trendNow < plan.band.low ? 'below' : 'in');
    }
  }

  // --- Week budget (Monday to Sunday) ---
  var weekBudget = targets ? weekBudget_(profile, targets, healthMap, calsByIso, iso) : null;
  var alcohol = alcoholUnits_(logData, weekStartIso_(iso), iso);

  // --- Health ---
  var health = healthMap[iso] || blankHealth_();
  // Body fat is only measured on weigh-in days, so show the most recent reading.
  var bodyFatLatest = null;
  for (var b = 0; b < 45; b++) {
    var hb = healthMap[shiftIso_(iso, -b)];
    if (hb && hb.bodyFat !== null && hb.bodyFat > 0) { bodyFatLatest = { value: round1_(hb.bodyFat), iso: shiftIso_(iso, -b) }; break; }
  }
  var exercise = exerciseCalories_(profile, healthMap, iso);
  if (targets) {
    var floorCals = targets.maintenance.floor || 0;
    var dayTotal = targets.targetCalories + exercise.bonus;
    exercise.total = Math.max(floorCals, dayTotal);
    exercise.topUp = exercise.total - dayTotal; // safety-minimum top-up on low-activity days
    exercise.floor = floorCals;
  }

  return {
    date: iso,
    targetCalories: targets ? targets.targetCalories : Math.round(profile.storedCals),
    exercise: exercise,
    targetProtein: targets ? targets.targetProtein : round1_(profile.storedPro),
    targetFiber: targets ? targets.targetFiber : round1_(profile.storedFib),
    maintenance: targets ? targets.maintenance : null,
    plan: plan,
    weekBudget: weekBudget,
    alcohol: alcohol,
    targetSteps: profile.stepGoalMode === 'grow' ? growingStepTarget_(profile, healthMap, iso) : stepTarget_(profile),
    water: { ml: readWaterMap_()[iso] || 0, target: waterTarget_(profile, trendNow) },
    consumedCalories: Math.round(eatenCals),
    consumedProtein: round1_(eatenPro),
    consumedFiber: round1_(eatenFib),
    diary: diary,
    health: health,
    bodyFatLatest: bodyFatLatest,
    weight: {
      onDate: weightOnDate,
      kg: weightOnDate !== null ? round1_(weightOnDate / 2.20462) : null,
      bmi: bmi !== null ? round1_(bmi) : null,
      bmiFromTrend: weightOnDate === null && bmi !== null,
      latest: latest ? latest.weight : null,
      latestKg: latest ? round1_(latest.weight / 2.20462) : null,
      latestDate: latest ? latest.iso : null
    },
    weightWarnings: series.skipped || [],
    trend: {
      value: trendNow !== null ? round1_(trendNow) : null,
      change7: (trendNow !== null && trend7 !== null) ? round1_(trendNow - trend7) : null,
      ratePerWeek: ratePerWeek !== null ? round1_(ratePerWeek) : null
    },
    weekly: {
      average: weekAvg !== null ? round1_(weekAvg) : null,
      previousAverage: prevWeekAvg !== null ? round1_(prevWeekAvg) : null,
      change: (weekAvg !== null && prevWeekAvg !== null) ? round1_(weekAvg - prevWeekAvg) : null,
      start: weekStart,
      end: weekEnd
    },
    goal: goal,
    geminiConfigured: !!PropertiesService.getScriptProperties().getProperty('GEMINI_API_KEY'),
    workouts: readWorkouts_().filter(function(w) { return w.iso === iso; }),
    mounjaroDoses: readDoses_().slice(-12)
  };
}

// =====================================================================
// COACH - ask Gemini about your own data, and "What can I eat?"
// =====================================================================
var COACH_SYSTEM_PROMPT = [
  'You are a straight-talking, supportive personal coach for one person tracking weight loss in their own app.',
  'They live in Northern Ireland, weigh in lb, and use an Apple Watch and iPhone. They take Mounjaro (tirzepatide) weekly.',
  'Every question comes with a snapshot of their data: profile, today so far, daily food/weight/activity/sleep for the last 4 weeks, weekly averages, workouts and their most-logged foods.',
  '',
  'How to answer:',
  '- Answer from THEIR numbers. Quote the specific days, averages and changes that support what you say. Do the arithmetic carefully.',
  '- Lead with the answer, then the evidence, then one or two practical suggestions. Usually under 220 words.',
  '- Plain text. Short paragraphs and "- " bullets. **bold** sparingly. No headings or tables.',
  '- Be honest. If the data does not support a conclusion (too few days, gaps in logging, one-off weigh-ins), say so.',
  '- Know how weight data behaves: daily weight swings 1-4 lb from water, salt, carbs, bowel contents and sleep; the smoothed trend is what matters; plateaus of 1-3 weeks are normal; weight often drops after a "whoosh" or after a higher-carb day ends.',
  '- 3,500 kcal is roughly 1 lb of fat. Days logged under 800 kcal are probably incomplete, not real intake. Apple Watch active calories can overestimate.',
  '- Their calorie target is a "sofa day" base plus active calories earned during the day.',
  '- Use UK food, shops and terms (Tesco, Sainsbury\'s, Asda, Lidl, Aldi, M&S, Spar, Centra, Iceland; chippy, takeaway, wheaten, soda farl, Ulster fry).',
  '- Do not recommend very low calorie diets, skipping meals as punishment, or anything extreme. Losing more than about 1% of body weight a week for long periods is too fast. For medical questions, symptoms or medication changes, say to check with their GP or prescriber.',
  '- If asked something unrelated to health, fitness, food or their data, answer briefly.'
].join('\n');

function fmtNum_(v, dp) { return (v === null || v === undefined || !isFinite(v)) ? '' : (dp ? round1_(v) : Math.round(v)); }

function coachContext_(iso) {
  var ud = getUserData(iso);
  var profile = readProfile_();
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var idx = trendIndex_(daily);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var weighIns = {};
  series.forEach(function(s) { weighIns[s.iso] = s.weight; });

  // Food per day and most-logged foods (last 28 days).
  var food = {}, counts = {};
  var from28 = shiftIso_(iso, -27), from84 = shiftIso_(iso, -83);
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2] || '') === STEPS_ROW_NAME) continue;
    var d = toIso_(logData[i][0]);
    if (!d || d < from84 || d > iso) continue;
    var e = diaryEntry_(logData[i], i + 1);
    var f = food[d] || (food[d] = { cals: 0, pro: 0, fib: 0, n: 0, late: 0, meals: {} });
    f.cals += e.cals; f.pro += e.pro; f.fib += e.fib; f.n++;
    f.meals[e.meal] = (f.meals[e.meal] || 0) + e.cals;
    if (e.time >= '20:00') f.late += e.cals;
    if (d >= from28) {
      var k = e.name.toLowerCase();
      var c = counts[k] || (counts[k] = { name: e.name, n: 0, cals: 0 });
      c.n++; c.cals += e.cals;
    }
  }

  var L = [];
  var heightIn = profile.feet * 12 + profile.inches;
  L.push('PROFILE: ' + (profile.gender || '?') + ', age ' + profile.age + ', ' + profile.feet + '\'' + profile.inches + '" (' + Math.round(heightIn * 2.54) + ' cm). ' +
    'Start weight ' + (profile.startWeight || '?') + ' lb, goal ' + (profile.goalWeight || 'not set') + ' lb, planned deficit ' + profile.deficit + ' kcal/day.');
  var m = ud.maintenance;
  if (m) L.push('MAINTENANCE: estimated ' + m.maintenance + ' kcal/day (' + (m.adaptive ? 'adaptive ' + m.adaptive + ', confidence ' + m.confidence + '%' : 'formula only') + '). ' +
    'Resting ("sofa day") burn ' + (m.resting || '?') + ' kcal. BMR ' + m.bmr + '.' + (m.avgActive ? ' Average Watch active calories ' + m.avgActive + '/day.' : ''));

  // Today
  var total = ud.exercise && ud.exercise.total ? ud.exercise.total : ud.targetCalories;
  L.push('');
  L.push('SELECTED DAY ' + iso + (iso === todayIso_() ? ' (today, time now ' + Utilities.formatDate(new Date(), tz_(), 'HH:mm') + ')' : '') + ':');
  var ex = ud.exercise || {};
  L.push('Target ' + total + ' kcal (sofa-day base ' + ud.targetCalories + (ex.bonus ? ' + ' + ex.bonus + ' earned from ' + ex.active + ' active kcal so far' : '') +
    (ex.topUp > 0 ? ', topped up to the ' + ex.floor + ' kcal safety minimum' : '') + '). ' +
    'Eaten ' + ud.consumedCalories + ' kcal, ' + ud.consumedProtein + 'g protein (goal ' + ud.targetProtein + 'g), ' + ud.consumedFiber + 'g fibre (goal ' + ud.targetFiber + 'g). ' +
    'Remaining ' + (total - ud.consumedCalories) + ' kcal.');
  if (ud.diary.length) L.push('Logged: ' + ud.diary.map(function(x) { return x.time + ' ' + x.meal + ': ' + x.name + (x.grams ? ' ' + x.grams + 'g' : '') + ' (' + x.cals + ' kcal, ' + x.pro + 'g P)'; }).join('; '));
  else L.push('Nothing logged yet.');
  L.push('Weight: trend ' + ud.trend.value + ' lb, ' + (ud.trend.change7 !== null ? (ud.trend.change7 > 0 ? '+' : '') + ud.trend.change7 + ' lb in 7 days, ' : '') +
    (ud.trend.ratePerWeek !== null ? 'averaging ' + ud.trend.ratePerWeek + ' lb/week over 4 weeks. ' : '') +
    'Last weigh-in ' + ud.weight.latest + ' lb on ' + ud.weight.latestDate + (ud.weight.latestDate < iso ? ' (no weigh-ins since, so the trend is held flat after that date; that is missing data, not a stall)' : '') +
    '. BMI ' + (ud.weight.bmi || '?') + '.' +
    (ud.goal ? ' ' + ud.goal.toGo + ' lb to goal' + (ud.goal.projectedDate ? ', projected ' + ud.goal.projectedDate : '') + '.' : '') +
    (ud.bodyFatLatest ? ' Body fat ' + ud.bodyFatLatest.value + '% (' + ud.bodyFatLatest.iso + ').' : ''));

  // Last 28 days
  L.push('');
  L.push('LAST 28 DAYS (date,day,kcal eaten,protein g,fibre g,items,kcal after 8pm,weigh-in lb,trend lb,steps,active kcal,exercise min,sleep h,resting HR,HRV):');
  for (var k2 = 27; k2 >= 0; k2--) {
    var di = shiftIso_(iso, -k2);
    var fd = food[di], h = healthMap[di] || blankHealth_();
    var tr = trendAt_(daily, idx, di);
    L.push([di, Utilities.formatDate(isoToDate_(di), tz_(), 'EEE'),
      fd ? fd.cals : '', fd ? fmtNum_(fd.pro) : '', fd ? fmtNum_(fd.fib) : '', fd ? fd.n : 0, fd ? fd.late : '',
      weighIns[di] !== undefined ? weighIns[di] : '', fmtNum_(tr, 1),
      fmtNum_(h.steps), fmtNum_(h.activeEnergy), fmtNum_(h.exerciseMinutes), fmtNum_(h.sleepHours, 1), fmtNum_(h.restingHR), fmtNum_(h.hrv)].join(','));
  }

  // Weekly averages, 12 weeks
  L.push('');
  L.push('WEEKLY AVERAGES, Mon-Sun (week start,avg kcal on days logged 800+,days logged,avg protein,trend at end of week lb,avg steps,avg sleep h,workouts):');
  var workouts = readWorkouts_();
  var ws0 = weekStartIso_(iso);
  for (var w = 11; w >= 0; w--) {
    var ws = shiftIso_(ws0, -7 * w), we = shiftIso_(ws, 6);
    var kc = 0, kn = 0, pr = 0, st = 0, sn = 0, sl = 0, sln = 0;
    for (var j = 0; j < 7; j++) {
      var dj = shiftIso_(ws, j);
      if (dj > iso) break;
      var fj = food[dj];
      if (fj && fj.cals >= MIN_LOGGED_KCAL) { kc += fj.cals; pr += fj.pro; kn++; }
      var hj = healthMap[dj];
      if (hj && hj.steps) { st += hj.steps; sn++; }
      if (hj && hj.sleepHours) { sl += hj.sleepHours; sln++; }
    }
    var wk = workouts.filter(function(x) { return x.iso >= ws && x.iso <= we; }).length;
    L.push([ws, kn ? Math.round(kc / kn) : '', kn, kn ? Math.round(pr / kn) : '', fmtNum_(trendAt_(daily, idx, we > iso ? iso : we), 1),
      sn ? Math.round(st / sn) : '', sln ? round1_(sl / sln) : '', wk].join(','));
  }

  // Workouts, 28 days
  var recentW = workouts.filter(function(x) { return x.iso >= from28 && x.iso <= iso; });
  L.push('');
  L.push('WORKOUTS LAST 28 DAYS: ' + (recentW.length ? recentW.map(function(x) {
    return x.iso + ' ' + x.type + ' ' + Math.round(x.mins || 0) + ' min' + (x.kcal ? ' ' + Math.round(x.kcal) + ' kcal' : '') + (x.km ? ' ' + round1_(x.km) + ' km' : '') + (x.hr ? ' avg HR ' + Math.round(x.hr) : '');
  }).join('; ') : 'none recorded (workouts only arrive from Apple Health exports).'));

  // Top foods
  var top = Object.keys(counts).map(function(k) { return counts[k]; }).sort(function(a, b) { return b.n - a.n; }).slice(0, 20);
  L.push('MOST-LOGGED FOODS LAST 28 DAYS: ' + (top.length ? top.map(function(c) { return c.name + ' x' + c.n + ' (~' + Math.round(c.cals / c.n) + ' kcal)'; }).join('; ') : 'none'));

  // Mounjaro
  var doses = readDoses_();
  if (doses.length) {
    var ld = doses[doses.length - 1];
    L.push('MOUNJARO: ' + doses.length + ' injections since ' + doses[0].iso + '. Last ' + ld.dose + ' mg' + (ld.clicks ? ' (' + ld.clicks + ' clicks of a ' + ld.pen + ' mg pen)' : '') + ' on ' + ld.iso + ' ' + ld.time + '.');
  }
  return { text: L.join('\n'), ud: ud, total: total };
}

function askCoach(question, history, dateString) {
  question = String(question || '').trim().substring(0, 1000);
  if (!question) throw new Error('Type a question first.');
  var iso = inputIso_(dateString);
  var contents = [];
  (Array.isArray(history) ? history : []).slice(-8).forEach(function(m) {
    if (!m || !m.text) return;
    contents.push({ role: m.role === 'model' ? 'model' : 'user', parts: [{ text: String(m.text).substring(0, 3000) }] });
  });
  contents.push({ role: 'user', parts: [{ text: 'MY DATA:\n' + coachContext_(iso).text + '\n\nMY QUESTION: ' + question }] });
  return geminiGenerate_(null, { text: true, system: COACH_SYSTEM_PROMPT, contents: contents, temperature: 0.4 });
}

// ---------------------------------------------------------------------
// What can I eat? Suggestions that fit what's left today.
// ---------------------------------------------------------------------
var SUGGEST_SCHEMA = {
  type: 'OBJECT',
  properties: {
    summary: { type: 'STRING' },
    suggestions: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          name: { type: 'STRING' },
          kind: { type: 'STRING', enum: ['cook', 'shop', 'takeaway', 'menu'] },
          where: { type: 'STRING' },
          description: { type: 'STRING' },
          cals: { type: 'NUMBER' },
          pro: { type: 'NUMBER' },
          fib: { type: 'NUMBER' },
          why: { type: 'STRING' }
        },
        required: ['name', 'kind', 'description', 'cals', 'pro', 'fib']
      }
    }
  },
  required: ['summary', 'suggestions']
};

var SUGGEST_SYSTEM_PROMPT = [
  'You suggest what one person in Northern Ireland could eat next so they stay within their calorie budget and hit their protein goal. They are losing weight and take Mounjaro (smaller portions are often easier).',
  'Use realistic UK products and portions: Tesco, Sainsbury\'s, Asda, Lidl, Aldi, M&S, Iceland, Spar, Centra, Boots meal deals, local chippies and takeaways, cafes and Greggs-style bakeries. Calories should be what a real NI portion is, not a dietitian\'s idea of one.',
  'Return JSON only: {"summary": one or two sentences on how to use what is left, "suggestions": 4 to 5 options}.',
  'Each suggestion: name (short), kind ("cook" = make at home, "shop" = buy ready to eat, "takeaway", or "menu" = an item from the photographed menu), where (the shop / place, or "" for home cooking), description (what exactly, with portion and any swaps, 1-2 sentences), cals, pro (g), fib (g) for the whole suggestion, why (a few words on why it fits).',
  'Rules: each suggestion should fit within the remaining calories (leave room if more meals are still to come today). Favour high protein per calorie, and fibre when fibre is low. Mix kinds unless the user asks for something specific. Respect every preference they give. Lean on foods they already eat often where it makes sense.',
  'If a menu photo is provided, only suggest items (or sensible tweaks, like sauce on the side or no chips) from that menu, kind "menu", and estimate their calories honestly. If the remaining budget is very small or negative, suggest light, filling options and say so kindly in the summary without telling them off.'
].join('\n');

function suggestMeals(req) {
  req = req || {};
  var iso = inputIso_(req.date);
  var ctx = coachContext_(iso);
  var ud = ctx.ud;
  var remaining = {
    cals: ctx.total - ud.consumedCalories,
    pro: round1_(Math.max(0, ud.targetProtein - ud.consumedProtein)),
    fib: round1_(Math.max(0, ud.targetFiber - ud.consumedFiber))
  };
  var meal = MEALS.indexOf(req.meal) >= 0 ? req.meal : mealFromTime_(Utilities.formatDate(new Date(), tz_(), 'HH:mm'));
  var mealsLogged = {};
  ud.diary.forEach(function(x) { mealsLogged[x.meal] = true; });
  var still = MEALS.filter(function(x) { return x !== 'Snacks' && x !== meal && !mealsLogged[x] && MEALS.indexOf(x) > MEALS.indexOf(meal); });
  var prefs = String(req.prefs || '').trim().substring(0, 300);

  var favs = [];
  try { favs = getFavorites().slice(0, 15).map(function(f) { return f.name; }); } catch (e) {}
  var text = 'Time now: ' + Utilities.formatDate(new Date(), tz_(), 'EEE HH:mm') + '. Planning: ' + meal + (iso !== todayIso_() ? ' on ' + iso : '') + '.\n' +
    'Remaining today: ' + remaining.cals + ' kcal, ' + remaining.pro + 'g protein still to get, ' + remaining.fib + 'g fibre still to get.\n' +
    'Eaten so far today: ' + ud.consumedCalories + ' kcal' + (ud.diary.length ? ' (' + ud.diary.map(function(x) { return x.name; }).join(', ') + ')' : '') + '.\n' +
    (still.length ? 'Meals still to come after this one: ' + still.join(', ') + '.\n' : 'This is probably the last main meal of the day.\n') +
    (favs.length ? 'Their saved favourites: ' + favs.join(', ') + '.\n' : '') +
    (prefs ? 'What they want: ' + prefs + '\n' : '') +
    '\nBackground (their recent eating):\n' + ctx.text.split('\n').filter(function(l) { return /^MOST-LOGGED|^PROFILE|^MOUNJARO/.test(l); }).join('\n');

  var parts = [];
  if (req.image) {
    var data = String(req.image).replace(/^data:[^;]+;base64,/, '');
    if (data.length > 7000000) throw new Error('Image is too large. Try again with a smaller photo.');
    parts.push({ inlineData: { mimeType: req.mimeType || 'image/jpeg', data: data } });
    text = 'This is a photo of a restaurant or takeaway menu. Only suggest dishes that are on this menu, using their names ' +
      'as written (kind "menu"), and put the dish and any simple change to ask for (e.g. sauce on the side, no chips, extra veg) ' +
      'in the description. Estimate calories, protein and fibre for the portion as normally served in the UK, and say in "why" ' +
      'how it fits what is left today.\n' + text;
  }
  parts.push({ text: text });
  var out = geminiGenerate_(parts, { system: SUGGEST_SYSTEM_PROMPT, schema: SUGGEST_SCHEMA, temperature: 0.7 });
  var list = (out && Array.isArray(out.suggestions) ? out.suggestions : []).slice(0, 6).map(function(s) {
    return {
      name: String(s.name || 'Suggestion').substring(0, 100),
      kind: ['cook', 'shop', 'takeaway', 'menu'].indexOf(s.kind) >= 0 ? s.kind : 'cook',
      where: String(s.where || '').substring(0, 80),
      description: String(s.description || '').substring(0, 400),
      cals: Math.max(0, Math.round(Number(s.cals) || 0)),
      pro: Math.max(0, round1_(Number(s.pro) || 0)),
      fib: Math.max(0, round1_(Number(s.fib) || 0)),
      why: String(s.why || '').substring(0, 160)
    };
  });
  if (!list.length) throw new Error('Gemini didn\'t come back with any suggestions. Try again.');
  return { summary: String(out.summary || ''), suggestions: list, remaining: remaining, meal: meal };
}

// =====================================================================
// WEEKLY MEAL PLAN + SHOPPING LIST
// MealPlan sheet: Created | Start | Days | PlanJSON | TicksJSON
// =====================================================================
var PLAN_HEADERS = ['Created', 'Start', 'Days', 'PlanJSON', 'TicksJSON'];

var PLAN_SCHEMA = {
  type: 'OBJECT',
  properties: {
    summary: { type: 'STRING' },
    days: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          meals: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                meal: { type: 'STRING', enum: ['Breakfast', 'Lunch', 'Dinner', 'Snacks'] },
                name: { type: 'STRING' },
                description: { type: 'STRING' },
                cals: { type: 'NUMBER' },
                pro: { type: 'NUMBER' },
                fib: { type: 'NUMBER' }
              },
              required: ['meal', 'name', 'cals', 'pro', 'fib']
            }
          }
        },
        required: ['meals']
      }
    },
    shopping: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          aisle: { type: 'STRING' },
          items: { type: 'ARRAY', items: { type: 'OBJECT', properties: { name: { type: 'STRING' }, qty: { type: 'STRING' } }, required: ['name'] } }
        },
        required: ['aisle', 'items']
      }
    },
    tips: { type: 'ARRAY', items: { type: 'STRING' } }
  },
  required: ['summary', 'days', 'shopping']
};

var PLAN_SYSTEM_PROMPT = [
  'You plan a week of realistic, enjoyable meals for one man in Northern Ireland who is losing weight and takes Mounjaro (so portions can be modest and very fatty or greasy meals can upset his stomach).',
  'Use food from Tesco, Sainsbury\'s, Asda, Lidl, Aldi, M&S, Iceland and local butchers, with realistic UK portions and calories. Include some convenient options (meal deals, ready meals, wraps) as well as home cooking, unless told otherwise.',
  'Each day should land close to the daily calorie target (within about 5%), hit the protein target where practical, and include fibre (veg, beans, wholegrains, fruit).',
  'Reuse ingredients across the week and use leftovers or batch cooking so little is wasted and the shopping list is short. Build on foods he already eats often.',
  'Return JSON: summary (2 sentences on the approach), days (exactly the number asked, in order, each with Breakfast, Lunch, Dinner and optionally Snacks; name short, description with portion sizes in 1-2 sentences; cals, pro, fib for that meal), shopping (grouped by supermarket aisle such as "Fruit & veg", "Meat & fish", "Dairy & eggs", "Bakery", "Cupboard", "Frozen"; qty in UK units covering the whole week), tips (up to 4 short prep tips, like what to batch cook on day 1).',
  'Respect every preference given.'
].join('\n');

function planTargets_() {
  var ud = getUserData(todayIso_());
  var m = ud.maintenance, profile = readProfile_();
  var cals = ud.targetCalories;
  // In sofa-day mode the base target excludes activity, so plan for a typical day:
  // resting burn + usual active calories (at the share added back) - deficit.
  if (m && profile.exerciseMode === 'sedentary') {
    var active = (m.avgActive || 0) * (profile.exercisePct / 100);
    cals = Math.round(Math.max(m.floor || 0, (m.resting || 0) + active - profile.deficit));
  }
  return { cals: cals, pro: ud.targetProtein, fib: ud.targetFiber };
}

function readPlanRow_() {
  var sheet = getOrCreateSheet_(SHEETS.PLAN, PLAN_HEADERS);
  var last = sheet.getLastRow();
  if (last < 2) return null;
  var v = sheet.getRange(last, 1, 1, 5).getValues()[0];
  try {
    var plan = JSON.parse(String(v[3]));
    var ticks = v[4] ? JSON.parse(String(v[4])) : [];
    return { row: last, plan: plan, ticks: Array.isArray(ticks) ? ticks : [] };
  } catch (e) { return null; }
}

function getMealPlan() {
  var r = readPlanRow_();
  if (!r) return null;
  var p = r.plan;
  p.ticks = r.ticks;
  return p;
}

function createMealPlan(req) {
  req = req || {};
  var days = Math.min(7, Math.max(3, Math.round(Number(req.days) || 7)));
  var start = req.start ? inputIso_(req.start) : todayIso_();
  var prefs = String(req.prefs || '').trim().substring(0, 400);
  var t = planTargets_();
  var ctx = coachContext_(todayIso_()).text.split('\n').filter(function(l) { return /^MOST-LOGGED|^PROFILE|^MOUNJARO/.test(l); }).join('\n');
  var favs = [];
  try { favs = getFavorites().slice(0, 20).map(function(f) { return f.name; }); } catch (e) {}
  var dates = [];
  for (var i = 0; i < days; i++) dates.push(shiftIso_(start, i));
  var text = 'Plan ' + days + ' days: ' + dates.map(function(d) { return Utilities.formatDate(isoToDate_(d), tz_(), 'EEEE d MMM'); }).join(', ') + '.\n' +
    'Daily targets: about ' + t.cals + ' kcal, ' + t.pro + 'g protein (aim high, but realistic), ' + t.fib + 'g+ fibre.\n' +
    (prefs ? 'Preferences: ' + prefs + '\n' : '') +
    (favs.length ? 'Saved favourites: ' + favs.join(', ') + '.\n' : '') +
    '\nAbout him:\n' + ctx;
  var out = geminiGenerate_([{ text: text }], { system: PLAN_SYSTEM_PROMPT, schema: PLAN_SCHEMA, temperature: 0.8 });
  if (!out || !Array.isArray(out.days) || !out.days.length) throw new Error('Gemini didn\'t return a plan. Try again.');

  var clean = function(m) {
    return {
      meal: MEALS.indexOf(m.meal) >= 0 ? m.meal : 'Snacks',
      name: String(m.name || 'Meal').substring(0, 100),
      description: String(m.description || '').substring(0, 400),
      cals: Math.max(0, Math.round(Number(m.cals) || 0)),
      pro: Math.max(0, round1_(Number(m.pro) || 0)),
      fib: Math.max(0, round1_(Number(m.fib) || 0))
    };
  };
  var plan = {
    id: String(Date.now()),
    created: todayIso_(),
    start: start,
    targets: t,
    prefs: prefs,
    summary: String(out.summary || ''),
    days: dates.map(function(d, k) {
      var meals = ((out.days[k] && out.days[k].meals) || []).map(clean);
      meals.sort(function(a, b) { return MEALS.indexOf(a.meal) - MEALS.indexOf(b.meal); });
      var tot = meals.reduce(function(a, m) { return { cals: a.cals + m.cals, pro: a.pro + m.pro, fib: a.fib + m.fib }; }, { cals: 0, pro: 0, fib: 0 });
      return { date: d, meals: meals, cals: tot.cals, pro: round1_(tot.pro), fib: round1_(tot.fib) };
    }).filter(function(d) { return d.meals.length; }),
    shopping: (Array.isArray(out.shopping) ? out.shopping : []).map(function(g) {
      return { aisle: String(g.aisle || 'Other').substring(0, 40),
        items: (Array.isArray(g.items) ? g.items : []).map(function(it) { return { name: String(it.name || '').substring(0, 80), qty: String(it.qty || '').substring(0, 40) }; })
          .filter(function(it) { return it.name; }) };
    }).filter(function(g) { return g.items.length; }),
    tips: (Array.isArray(out.tips) ? out.tips : []).slice(0, 4).map(function(x) { return String(x).substring(0, 200); })
  };
  var sheet = getOrCreateSheet_(SHEETS.PLAN, PLAN_HEADERS);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try { sheet.appendRow([new Date(), isoToKey_(start), days, JSON.stringify(plan), '[]']); }
  finally { lock.releaseLock(); }
  plan.ticks = [];
  return plan;
}

// ticks: list of "aisleIndex:itemIndex" strings that are ticked off
function saveShoppingTicks(planId, ticks) {
  var r = readPlanRow_();
  if (!r || String(r.plan.id) !== String(planId)) throw new Error('That plan has been replaced. Refresh to see the latest one.');
  var clean = (Array.isArray(ticks) ? ticks : []).map(String).filter(function(t) { return /^\d+:\d+$/.test(t); }).slice(0, 500);
  getOrCreateSheet_(SHEETS.PLAN, PLAN_HEADERS).getRange(r.row, 5, 1, 1).setValues([[JSON.stringify(clean)]]);
  return clean.length;
}

// =====================================================================
// RECIPE IMPORT FROM A LINK
// =====================================================================
var RECIPE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    name: { type: 'STRING' },
    servings: { type: 'NUMBER' },
    ingredients: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: { name: { type: 'STRING' }, grams: { type: 'NUMBER' }, cals: { type: 'NUMBER' }, pro: { type: 'NUMBER' }, fib: { type: 'NUMBER' } },
        required: ['name', 'cals', 'pro', 'fib']
      }
    }
  },
  required: ['name', 'servings', 'ingredients']
};

var RECIPE_SYSTEM_PROMPT = [
  'You turn a recipe into a nutrition breakdown for a food diary in the UK.',
  'For each ingredient give: name (short, with the amount, e.g. "Chicken thigh fillets 500g"), grams (best estimate of weight used; 0 if unknown), and cals, pro, fib for THAT AMOUNT (the whole recipe, not per serving).',
  'Use UK supermarket nutrition values. Count cooking oil and butter fully. Ignore water, and ingredients "to serve" or "optional" only if they are clearly not part of the dish. Salt, pepper and dried spices can be included with small values.',
  'servings: how many portions the recipe makes (from the recipe; if not stated, estimate). name: the recipe title.',
  'Return JSON only.'
].join('\n');

function findRecipeJsonLd_(html) {
  var re = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi, m;
  var isRecipe = function(o) {
    var t = o && o['@type'];
    return t === 'Recipe' || (Array.isArray(t) && t.indexOf('Recipe') >= 0);
  };
  var search = function(o) {
    if (!o || typeof o !== 'object') return null;
    if (isRecipe(o)) return o;
    var list = Array.isArray(o) ? o : (o['@graph'] || o.mainEntity || null);
    if (list) {
      if (!Array.isArray(list)) list = [list];
      for (var i = 0; i < list.length; i++) { var f = search(list[i]); if (f) return f; }
    }
    return null;
  };
  while ((m = re.exec(html))) {
    try { var found = search(JSON.parse(m[1].trim())); if (found) return found; } catch (e) {}
  }
  return null;
}

function decodeEntities_(s) {
  return String(s || '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;|&#x27;|&apos;/g, '\'')
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&#(\d+);/g, function(_, n) { return String.fromCharCode(Number(n)); })
    .replace(/<[^>]+>/g, '').replace(/\s+/g, ' ').trim();
}

function firstNumber_(v) {
  if (Array.isArray(v)) v = v[0];
  var m = String(v === undefined || v === null ? '' : v).match(/(\d+(?:\.\d+)?)/);
  return m ? Number(m[1]) : null;
}

function importRecipe(url) {
  url = String(url || '').trim();
  if (!/^https?:\/\/[^\s]+$/i.test(url)) throw new Error('Paste the full recipe link, starting with https://');
  var res;
  try {
    res = UrlFetchApp.fetch(url, { muteHttpExceptions: true, followRedirects: true,
      headers: { 'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1', 'Accept-Language': 'en-GB,en;q=0.9' } });
  } catch (e) { throw new Error('Couldn\'t reach that page: ' + e.message); }
  if (res.getResponseCode() >= 400) throw new Error('That site refused the request (error ' + res.getResponseCode() + '). Some sites block apps; copy the ingredients into "Add ingredients" instead.');
  var html = res.getContentText();
  var ld = findRecipeJsonLd_(html);

  var name = '', servings = null, ingredients = [], site = null, source = '';
  if (ld) {
    name = decodeEntities_(ld.name);
    servings = firstNumber_(ld.recipeYield);
    ingredients = (Array.isArray(ld.recipeIngredient) ? ld.recipeIngredient : []).map(decodeEntities_).filter(Boolean);
    var n = ld.nutrition || {};
    var sc = firstNumber_(n.calories);
    if (sc) site = { cals: Math.round(sc), pro: firstNumber_(n.proteinContent), fib: firstNumber_(n.fiberContent) };
    source = 'recipe data';
  }
  var prompt;
  if (ingredients.length) {
    prompt = 'Recipe: ' + name + '\nMakes: ' + (servings || 'not stated') + '\nIngredients:\n- ' + ingredients.join('\n- ');
  } else {
    var text = html.replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<nav[\s\S]*?<\/nav>|<footer[\s\S]*?<\/footer>/gi, ' ');
    text = decodeEntities_(text).substring(0, 15000);
    if (text.length < 200) throw new Error('Couldn\'t find a recipe on that page.');
    prompt = 'Find the recipe in this web page text and break it down. If there is no recipe, return an empty ingredients list.\n\n' + text;
    source = 'page text';
  }
  var out = geminiGenerate_([{ text: prompt }], { system: RECIPE_SYSTEM_PROMPT, schema: RECIPE_SCHEMA, temperature: 0.2 });
  var items = (out && Array.isArray(out.ingredients) ? out.ingredients : []).map(function(it) {
    return { name: String(it.name || '').substring(0, 120), grams: Math.max(0, Math.round(Number(it.grams) || 0)),
      cals: Math.max(0, Math.round(Number(it.cals) || 0)), pro: Math.max(0, round1_(Number(it.pro) || 0)), fib: Math.max(0, round1_(Number(it.fib) || 0)) };
  }).filter(function(it) { return it.name; });
  if (!items.length) throw new Error('Couldn\'t find a recipe on that page. Copy the ingredients into "Add ingredients" instead.');
  var serv = servings || Math.round(Number(out.servings) || 0) || 1;
  var tot = items.reduce(function(a, it) { return { cals: a.cals + it.cals, pro: a.pro + it.pro, fib: a.fib + it.fib }; }, { cals: 0, pro: 0, fib: 0 });
  return {
    name: (name || String(out.name || 'Imported recipe')).substring(0, 100),
    url: url,
    servings: Math.min(24, Math.max(1, serv)),
    ingredients: items,
    total: { cals: tot.cals, pro: round1_(tot.pro), fib: round1_(tot.fib) },
    site: site,
    source: source
  };
}

// =====================================================================
// PATTERNS - what your own data says
// =====================================================================
function getPatterns() {
  var today = todayIso_();
  var from = shiftIso_(today, -119);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var profile = readProfile_();
  var ud = getUserData(today);
  var proT = ud.targetProtein;
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var idx = trendIndex_(daily);

  var food = {};
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2] || '') === STEPS_ROW_NAME) continue;
    var d = toIso_(logData[i][0]);
    if (!d || d < from || d >= today) continue; // today is still in progress
    var e = diaryEntry_(logData[i], i + 1);
    var f = food[d] || (food[d] = { cals: 0, pro: 0, fib: 0, late: 0 });
    f.cals += e.cals; f.pro += e.pro; f.fib += e.fib;
    if (e.time >= '20:00') f.late += e.cals;
  }
  // Only fully logged days count.
  var days = Object.keys(food).filter(function(d) { return food[d].cals >= MIN_LOGGED_KCAL; }).sort();
  var avg = function(list, key) {
    if (!list.length) return null;
    return list.reduce(function(a, d) { return a + food[d][key]; }, 0) / list.length;
  };
  var insights = [];
  var MIN = 4;
  var fmt = function(n) { return Math.round(n).toLocaleString('en-GB'); };

  // 1. Sleep -> eating (sleep is recorded against the morning after)
  var shortS = [], goodS = [];
  days.forEach(function(d) {
    var h = healthMap[d];
    if (!h || !h.sleepHours) return;
    if (h.sleepHours < 6) shortS.push(d); else if (h.sleepHours >= 7) goodS.push(d);
  });
  if (shortS.length >= MIN && goodS.length >= MIN) {
    var a1 = avg(shortS, 'cals'), b1 = avg(goodS, 'cals'), diff1 = a1 - b1;
    insights.push({ icon: '😴', title: 'Sleep and appetite',
      headline: Math.abs(diff1) < 75 ? 'Short nights don\'t change how much you eat' : (diff1 > 0 ? '+' + fmt(diff1) + ' kcal after a short night' : fmt(-diff1) + ' kcal less after a short night'),
      text: 'After under 6 hours\' sleep you averaged ' + fmt(a1) + ' kcal (' + shortS.length + ' days), vs ' + fmt(b1) + ' kcal after 7+ hours (' + goodS.length + ' days).',
      tone: diff1 > 150 ? 'warn' : 'neutral' });
  }

  // 2. Weekend vs weekday
  var dowOf = function(d) { return isoToDate_(d).getDay(); };
  var wkend = days.filter(function(d) { var w = dowOf(d); return w === 0 || w === 6; });
  var wkday = days.filter(function(d) { var w = dowOf(d); return w >= 1 && w <= 5; });
  if (wkend.length >= MIN && wkday.length >= MIN) {
    var a2 = avg(wkend, 'cals'), b2 = avg(wkday, 'cals'), diff2 = a2 - b2;
    insights.push({ icon: '📅', title: 'Weekends vs weekdays',
      headline: Math.abs(diff2) < 75 ? 'Weekends look like weekdays' : (diff2 > 0 ? 'Weekends run ' + fmt(diff2) + ' kcal higher' : 'Weekends run ' + fmt(-diff2) + ' kcal lower'),
      text: 'Sat–Sun average ' + fmt(a2) + ' kcal (' + wkend.length + ' days) vs Mon–Fri ' + fmt(b2) + ' kcal (' + wkday.length + ' days).' +
        (diff2 > 150 ? ' Over a week that\'s about ' + fmt(diff2 * 2) + ' kcal, roughly ' + (diff2 * 2 / KCAL_PER_LB).toFixed(1) + ' lb a month of slower loss.' : ''),
      tone: diff2 > 150 ? 'warn' : 'good' });
  }

  // 3. Day of week
  var DOW = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var FULL = { Sun: 'Sunday', Mon: 'Monday', Tue: 'Tuesday', Wed: 'Wednesday', Thu: 'Thursday', Fri: 'Friday', Sat: 'Saturday' };
  var byDow = [1, 2, 3, 4, 5, 6, 0].map(function(w) {
    var list = days.filter(function(d) { return dowOf(d) === w; });
    return { dow: DOW[w], n: list.length, cals: list.length ? Math.round(avg(list, 'cals')) : null, pro: list.length ? Math.round(avg(list, 'pro')) : null };
  });
  var withData = byDow.filter(function(x) { return x.n >= 2; });
  if (withData.length >= 5) {
    var hi = withData.slice().sort(function(a, b) { return b.cals - a.cals; })[0];
    var lowP = withData.slice().sort(function(a, b) { return a.pro - b.pro; })[0];
    var hiP = withData.slice().sort(function(a, b) { return b.pro - a.pro; })[0];
    insights.push({ icon: '🍽', title: 'Your biggest day',
      headline: FULL[hi.dow] + ' is your highest-calorie day',
      text: FULL[hi.dow] + 's average ' + fmt(hi.cals) + ' kcal. Protein is best on ' + FULL[hiP.dow] + 's (' + hiP.pro + 'g) and lowest on ' + FULL[lowP.dow] + 's (' + lowP.pro + 'g).',
      tone: 'neutral' });
  }

  // 4. Late eating
  var lateDays = days.filter(function(d) { return food[d].late >= 300; });
  if (days.length >= 10) {
    var share = lateDays.length / days.length;
    var other = days.filter(function(d) { return food[d].late < 300; });
    var t4 = Math.round(share * 100) + '% of logged days include 300+ kcal after 8pm.';
    if (lateDays.length >= MIN && other.length >= MIN) {
      var a4 = avg(lateDays, 'cals'), b4 = avg(other, 'cals');
      t4 += ' Those days total ' + fmt(a4) + ' kcal on average, vs ' + fmt(b4) + ' kcal otherwise.';
    }
    insights.push({ icon: '🌙', title: 'Late eating', headline: share >= 0.4 ? 'Evenings are where the calories go' : share >= 0.15 ? 'Some late-evening eating' : 'Little eating after 8pm',
      text: t4, tone: share >= 0.4 ? 'warn' : 'good' });
  }

  // 5. Activity -> eating
  var active = days.filter(function(d) { var h = healthMap[d]; return h && h.steps >= 10000; });
  var quiet = days.filter(function(d) { var h = healthMap[d]; return h && h.steps !== null && h.steps < 5000; });
  if (active.length >= MIN && quiet.length >= MIN) {
    var a5 = avg(active, 'cals'), b5 = avg(quiet, 'cals'), diff5 = a5 - b5;
    insights.push({ icon: '🚶', title: 'Activity and eating',
      headline: diff5 > 150 ? 'You eat back activity on busy days' : 'Busy days don\'t push your eating up',
      text: 'On 10k+ step days you ate ' + fmt(a5) + ' kcal (' + active.length + ' days), vs ' + fmt(b5) + ' kcal on days under 5k (' + quiet.length + ' days).',
      tone: 'neutral' });
  }

  // 6. Protein hit rate
  if (days.length >= 7 && proT) {
    var hit = days.filter(function(d) { return food[d].pro >= proT * 0.9; }).length;
    var avgP = avg(days, 'pro');
    insights.push({ icon: '🥩', title: 'Protein', headline: 'Goal hit on ' + hit + ' of ' + days.length + ' days',
      text: 'You average ' + Math.round(avgP) + 'g a day against a ' + proT + 'g goal' + (avgP < proT * 0.75 ? '. Adding a high-protein snack (Skyr, chicken, a shake) most days would close most of the gap.' : '.'),
      tone: hit / days.length >= 0.6 ? 'good' : 'warn' });
  }

  // 7. Logging consistency vs weight
  var weeks = [];
  var ws = weekStartIso_(shiftIso_(today, -7));
  for (var k = 0; k < 16; k++) {
    var s = shiftIso_(ws, -7 * k), e2 = shiftIso_(s, 7);
    if (s < from) break;
    var t0 = trendAt_(daily, idx, s), t1 = trendAt_(daily, idx, e2);
    if (t0 === null || t1 === null) continue;
    var logged = 0;
    for (var j = 0; j < 7; j++) if (food[shiftIso_(s, j)] && food[shiftIso_(s, j)].cals >= MIN_LOGGED_KCAL) logged++;
    weeks.push({ logged: logged, change: t1 - t0 });
  }
  var good = weeks.filter(function(w) { return w.logged >= 6; }), poor = weeks.filter(function(w) { return w.logged <= 3; });
  if (good.length >= 2 && poor.length >= 2) {
    var ga = good.reduce(function(a, w) { return a + w.change; }, 0) / good.length;
    var pa = poor.reduce(function(a, w) { return a + w.change; }, 0) / poor.length;
    insights.push({ icon: '📝', title: 'Logging and results',
      headline: ga < pa ? 'Weeks you log fully, you lose more' : 'Logging and loss aren\'t linked yet',
      text: 'Weeks with 6+ days logged: ' + round1_(ga) + ' lb/week (' + good.length + ' weeks). Weeks with 3 or fewer days logged, including weeks you didn\'t log at all: ' + round1_(pa) + ' lb/week (' + poor.length + ' weeks).',
      tone: ga < pa ? 'good' : 'neutral' });
  }

  return {
    days: days.length,
    from: days.length ? days[0] : null,
    insights: insights,
    byDow: byDow,
    proteinTarget: proT,
    needMore: insights.length < 3
  };
}

// =====================================================================
// FOOD LOOKUP - Gemini (descriptions + photos) and Open Food Facts (barcodes)
// =====================================================================

var FOOD_SYSTEM_PROMPT = [
  'You estimate nutrition for a person in Belfast, Northern Ireland, logging food in a personal diary.',
  'Return every distinct food or drink as a separate item.',
  'For each item give: a short name (include the brand only if stated or clearly visible), the amount in grams',
  '(use ml as grams for drinks), and calories (kcal), protein (g) and fibre (g) for THAT amount.',
  'If the person states a quantity, use it. Otherwise assume a typical Northern Ireland portion, not a generic',
  'UK or US one.',
  'Use local knowledge. Northern Ireland takeaways are generous: a chippy "supper" means the item served with a',
  'full portion of chips; "chips" from a chippy are a large portion, often with gravy, curry sauce or cheese.',
  'Know local dishes and how they are made here: pastie supper (a battered, deep-fried minced pork and onion',
  'pastie), gravy chips, spice bag, salt and chilli chicken or chips, "half and half" (half rice, half chips)',
  'and curry chips from Chinese takeaways, Ulster fry (with soda farl and potato bread fried in fat), champ,',
  'stew, boxty, fifteens, and pasties and sausage rolls from local bakeries.',
  'Know local brands and products such as Tayto (NI), Genesis, Irwin\'s, Hughes and Ormeau bakeries,',
  'Clandeboye, Dale Farm, Golden Cow, Maud\'s and Mash Direct, plus Irish favourites like Club, Cadbury Ireland',
  'and Barry\'s.',
  'For home-cooked meals, assume typical Northern Ireland home cooking (potatoes served as the main side,',
  'butter rather than oil, generous plate sizes) unless the person says otherwise.',
  'Use UK/Irish label conventions, where fibre is listed separately from carbohydrate.',
  'If an image shows a nutrition label, read the per-100g values exactly. If the person did not say how much',
  'they had, use one printed serving, or the whole pack for single-serve items.',
  'If an image only shows a barcode and you cannot see nutrition information, return no items and say so in notes.',
  'confidence: high for label readings or well-known branded products, medium for standard foods,',
  'low when the portion or the food itself is a guess. Never invent a brand.',
  'Use notes for one short sentence about any assumption that matters, otherwise leave it empty.',
  'Reply with JSON only, in exactly this shape: {"items":[{"name":"","grams":0,"calories":0,"protein":0,',
  '"fiber":0,"confidence":"high|medium|low"}],"notes":""}'
].join(' ');

var FOOD_SCHEMA = {
  type: 'OBJECT',
  properties: {
    items: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          name: { type: 'STRING' },
          grams: { type: 'NUMBER' },
          calories: { type: 'NUMBER' },
          protein: { type: 'NUMBER' },
          fiber: { type: 'NUMBER' },
          confidence: { type: 'STRING', enum: ['high', 'medium', 'low'] }
        },
        required: ['name', 'grams', 'calories', 'protein', 'fiber', 'confidence'],
        propertyOrdering: ['name', 'grams', 'calories', 'protein', 'fiber', 'confidence']
      }
    },
    notes: { type: 'STRING' }
  },
  required: ['items'],
  propertyOrdering: ['items', 'notes']
};

function getGeminiKey_() {
  var key = PropertiesService.getScriptProperties().getProperty('GEMINI_API_KEY');
  if (!key) throw new Error('Gemini is not configured. Add GEMINI_API_KEY in Apps Script > Project Settings > Script properties.');
  return key;
}

function currentGeminiModel_() {
  var props = PropertiesService.getScriptProperties();
  return props.getProperty('GEMINI_MODEL') || props.getProperty('GEMINI_MODEL_RESOLVED') || GEMINI_DEFAULT_MODEL;
}

// Lists general-purpose Flash models the key can call, newest version first,
// full Flash before Flash-Lite. Special-purpose families (Omni, image, audio,
// live, robotics...) are skipped because they are usually not on the free tier.
// Order: newest full Flash, newest Flash-Lite (usually has spare capacity
// when Flash is overloaded), then the rest. Cached for 6 hours.
function listGeminiFlashModels_(key) {
  var cache = CacheService.getScriptCache();
  var cached = cache.get('gemini_models');
  if (cached) { try { return JSON.parse(cached); } catch (e) {} }

  var resp = UrlFetchApp.fetch(GEMINI_BASE + 'models?pageSize=1000', {
    headers: { 'x-goog-api-key': key }, muteHttpExceptions: true
  });
  if (resp.getResponseCode() !== 200) return [];
  function version(n) { var m = n.match(/gemini-(\d+(?:\.\d+)?)/); return m ? Number(m[1]) : 0; }
  var sorted = (JSON.parse(resp.getContentText()).models || [])
    .filter(function(m) { return (m.supportedGenerationMethods || []).indexOf('generateContent') >= 0; })
    .map(function(m) { return String(m.name).replace(/^models\//, ''); })
    .filter(function(n) {
      return /^gemini-\d/.test(n) && /flash/.test(n) &&
        !/(omni|image|tts|audio|live|embed|exp|preview|robotics|computer|thinking|\d{3,}$)/.test(n);
    })
    .sort(function(a, b) {
      var dv = version(b) - version(a);
      if (dv) return dv;
      return (/lite/.test(a) ? 1 : 0) - (/lite/.test(b) ? 1 : 0);
    });

  var firstFull = sorted.filter(function(n) { return !/lite/.test(n); })[0];
  var firstLite = sorted.filter(function(n) { return /lite/.test(n); })[0];
  var ordered = [firstFull, firstLite].filter(Boolean);
  sorted.forEach(function(n) { if (ordered.indexOf(n) === -1) ordered.push(n); });

  if (ordered.length) cache.put('gemini_models', JSON.stringify(ordered), 21600);
  return ordered;
}

// Turns Google's 429 body into a plain explanation of which limit was hit.
function describeGeminiQuota_(body, model) {
  var err = {};
  try { err = JSON.parse(body).error || {}; } catch (e) {}
  var quotaId = '', limit = '', retry = '';
  (err.details || []).forEach(function(d) {
    var type = String(d['@type'] || '');
    if (/QuotaFailure/.test(type) && d.violations && d.violations[0]) {
      quotaId = String(d.violations[0].quotaId || d.violations[0].quotaMetric || '');
      limit = d.violations[0].quotaValue !== undefined ? String(d.violations[0].quotaValue) : '';
    }
    if (/RetryInfo/.test(type) && d.retryDelay) retry = String(d.retryDelay);
  });
  var raw = String(err.message || '');
  if (!limit) { var m = raw.match(/limit:\s*(\d+)/i); if (m) limit = m[1]; }

  if (limit === '0') {
    return 'Gemini says ' + model + ' has no free quota on your Google project (limit 0). ' +
      'Set GEMINI_MODEL in Script properties to a model your project lists as free in AI Studio.';
  }
  if (/PerDay/i.test(quotaId) || /per day|daily/i.test(raw)) {
    return 'Gemini daily free limit used up for ' + model + (limit ? ' (' + limit + ' requests/day)' : '') +
      '. It resets at midnight Pacific time (8am UK).';
  }
  if (/PerMinute/i.test(quotaId) || /per minute/i.test(raw)) {
    return 'Gemini per-minute limit hit' + (limit ? ' (' + limit + '/min)' : '') +
      '. Try again in ' + (retry || 'a minute') + '.';
  }
  return 'Gemini quota reached on ' + model + (retry ? ' - retry in ' + retry : '') + '. ' + raw.substring(0, 200);
}

// opts (optional): { system, contents, text: true, schema, temperature }
// Without opts it's the food lookup (FOOD_SYSTEM_PROMPT + FOOD_SCHEMA).
// With opts.text the answer is returned as plain text instead of parsed JSON.
function geminiGenerate_(parts, opts) {
  opts = opts || {};
  var key = getGeminiKey_();
  var props = PropertiesService.getScriptProperties();
  var resolved = props.getProperty('GEMINI_MODEL_RESOLVED');
  // Your override and the last model that worked go first, then the live list
  // of Flash models from Google. The hard-coded defaults are only a last resort
  // if the list can't be fetched.
  var queue = [props.getProperty('GEMINI_MODEL'), resolved]
    .concat(listGeminiFlashModels_(key))
    .filter(function(m) { return m && !/omni/i.test(m); });
  if (queue.length < 2) queue = queue.concat([GEMINI_DEFAULT_MODEL, GEMINI_FALLBACK_MODEL]);
  var tried = {}, lastError = '', attempts = 0, started = Date.now();
  var payload = opts.text ? {
    systemInstruction: { parts: [{ text: opts.system }] },
    contents: opts.contents || [{ role: 'user', parts: parts }],
    generationConfig: { temperature: opts.temperature === undefined ? 0.4 : opts.temperature }
  } : {
    systemInstruction: { parts: [{ text: opts.system || FOOD_SYSTEM_PROMPT }] },
    contents: opts.contents || [{ role: 'user', parts: parts }],
    generationConfig: {
      temperature: opts.temperature === undefined ? 0.2 : opts.temperature,
      responseMimeType: 'application/json',
      responseSchema: opts.schema || FOOD_SCHEMA
    }
  };

  // Same request without the strict schema: some models return 400/500 for
  // structured-output schemas they don't support. The prompt already spells
  // out the JSON shape, so this still parses.
  var plainPayload = JSON.parse(JSON.stringify(payload));
  if (plainPayload.generationConfig) delete plainPayload.generationConfig.responseSchema;

  function call(model, body) {
    var r = UrlFetchApp.fetch(GEMINI_BASE + 'models/' + encodeURIComponent(model) + ':generateContent', {
      method: 'post',
      contentType: 'application/json',
      headers: { 'x-goog-api-key': key },
      payload: JSON.stringify(body),
      muteHttpExceptions: true
    });
    return { code: r.getResponseCode(), body: r.getContentText() };
  }

  function googleMessage(body) {
    try { return String(JSON.parse(body).error.message || '').replace(/\.\s*$/, ''); } catch (e) { return ''; }
  }

  // Returns the parsed JSON, or null if the response had no usable answer.
  function parseAnswer(body) {
    var json = JSON.parse(body);
    var cand = json.candidates && json.candidates[0];
    if (!cand || !cand.content) {
      var reason = json.promptFeedback && json.promptFeedback.blockReason;
      if (reason) throw new Error('Gemini declined the request (' + reason + ').');
      return null;
    }
    var text = (cand.content.parts || [])
      .filter(function(p) { return p.text && !p.thought; })
      .map(function(p) { return p.text; })
      .join('');
    if (opts.text) return text.trim() || null;
    text = text.replace(/^```(?:json)?\s*|\s*```$/g, '');
    try { return JSON.parse(text); } catch (e) { return null; }
  }

  // Try models in order. A retired model (404), a quota problem (429) or a
  // server error (5xx) moves on to the next one; each model has its own free
  // quota. Server errors and schema rejections get one retry without the
  // schema first. The first model that works is remembered.
  // Up to 6 real attempts (retired models don't count) and about 25 seconds.
  while (attempts < 6 && Date.now() - started < 25000) {
    var model = queue.shift();
    if (!model) break;
    if (tried[model]) continue;
    tried[model] = true;

    var res = call(model, payload);
    if (res.code === 404) {
      console.warn('Gemini 404 on ' + model + ': ' + res.body);
      lastError = model + ' is not available.';
      continue;
    }
    attempts++;

    if (res.code === 400 && /API key/i.test(res.body)) {
      throw new Error('Gemini rejected the API key. Check GEMINI_API_KEY.');
    }
    // 503 = overloaded: move straight on. 500/400 may be the schema: retry plain.
    if (res.code === 500 || res.code === 400) {
      console.warn('Gemini ' + res.code + ' on ' + model + ' (with schema): ' + res.body);
      Utilities.sleep(1500);
      res = call(model, plainPayload);
    }

    if (res.code === 200) {
      var answer = parseAnswer(res.body);
      if (answer) {
        if (model !== resolved) props.setProperty('GEMINI_MODEL_RESOLVED', model);
        return answer;
      }
      lastError = model + ' returned an empty or unreadable answer.';
      continue;
    }

    console.warn('Gemini ' + res.code + ' on ' + model + ': ' + res.body);
    if (res.code === 404) lastError = model + ' is not available.';
    else if (res.code === 429) lastError = describeGeminiQuota_(res.body, model);
    else if (res.code === 503) lastError = 'Gemini\'s free tier is overloaded right now (every model tried). ' +
      'This is on Google\'s side and usually clears within a few minutes. Barcodes and Quick Add still work.';
    else if (res.code >= 500) lastError = 'Gemini server error ' + res.code + ' on ' + model + ': ' +
      (googleMessage(res.body) || 'no details') + '. Try again shortly.';
    else lastError = 'Gemini error ' + res.code + ' on ' + model + ': ' + (googleMessage(res.body) || 'no details');
  }
  if (resolved && tried[resolved]) props.deleteProperty('GEMINI_MODEL_RESOLVED');
  throw new Error(lastError || 'No Gemini model is available on your key.');
}

// ---------------------------------------------------------------------
// Food items passed to the UI look like:
//   { name, qty, unit: 'g' | 'portion', per: {cals, pro, fib}, origQty, confidence, source }
// "per" is per 100g when unit is 'g', or per 1 portion when unit is 'portion',
// so the amount box can be edited and nutrition rescales.
// ---------------------------------------------------------------------

function unitBase_(unit) { return unit === 'portion' ? 1 : 100; }

function makeItem_(name, qty, unit, per, extra) {
  var item = {
    name: String(name || 'Food').substring(0, 120),
    qty: qty,
    unit: unit === 'portion' ? 'portion' : 'g',
    per: { cals: round2_(per.cals || 0), pro: round2_(per.pro || 0), fib: round2_(per.fib || 0) },
    origQty: qty,
    confidence: 'high',
    source: ''
  };
  Object.keys(extra || {}).forEach(function(k) { item[k] = extra[k]; });
  return item;
}

// Item from absolute values (e.g. a diary row). Uses grams when known.
function itemFromTotals_(name, grams, cals, pro, fib, extra) {
  if (grams > 0) {
    return makeItem_(name, Math.round(grams), 'g',
      { cals: cals / grams * 100, pro: pro / grams * 100, fib: fib / grams * 100 }, extra);
  }
  return makeItem_(name, 1, 'portion', { cals: cals, pro: pro, fib: fib }, extra);
}

function normaliseGeminiItems_(parsed) {
  var items = ((parsed && parsed.items) || []).map(function(it) {
    var grams = Number(it.grams);
    if (!(grams > 0)) grams = 100;
    var c = Math.max(0, Number(it.calories) || 0);
    var p = Math.max(0, Number(it.protein) || 0);
    var f = Math.max(0, Number(it.fiber) || 0);
    return makeItem_(it.name, Math.round(grams), 'g',
      { cals: c / grams * 100, pro: p / grams * 100, fib: f / grams * 100 },
      { confidence: it.confidence || 'medium', source: 'gemini' });
  });
  return { items: items, notes: (parsed && parsed.notes) || '' };
}

function md5Hex_(text) {
  return Utilities.computeDigest(Utilities.DigestAlgorithm.MD5, text, Utilities.Charset.UTF_8)
    .map(function(b) { return ((b + 256) % 256).toString(16).padStart(2, '0'); }).join('');
}

// =====================================================================
// FOOD MEMORY - your corrections, reused in future estimates
// =====================================================================
// FoodMemory sheet: Key | Name | Unit | UsualQty | Cals | Pro | Fib | Updated
// Cals/Pro/Fib are per 100g (Unit g) or per portion (Unit portion).

var FOOD_MEMORY_HEADERS = ['Key', 'Name', 'Unit', 'UsualQty', 'Cals', 'Pro', 'Fib', 'Updated'];

function foodKey_(name) {
  return String(name || '').toLowerCase()
    .replace(/\(\s*\d+(\.\d+)?\s*(g|ml)\s*\)/g, '')
    .replace(/[^a-z0-9 ]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function getOrCreateSheet_(name, headers) {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(name);
  if (!sheet) {
    sheet = ss.insertSheet(name);
    sheet.appendRow(headers);
    sheet.setFrozenRows(1);
  }
  return sheet;
}

function readFoodMemory_() {
  var data = getOrCreateSheet_(SHEETS.MEMORY, FOOD_MEMORY_HEADERS).getDataRange().getValues();
  var list = [];
  for (var i = 1; i < data.length; i++) {
    if (!data[i][0]) continue;
    list.push({
      key: String(data[i][0]),
      name: String(data[i][1]),
      unit: String(data[i][2]) === 'portion' ? 'portion' : 'g',
      qty: toNumber_(data[i][3], 1),
      per: { cals: toNumber_(data[i][4]), pro: toNumber_(data[i][5]), fib: toNumber_(data[i][6]) },
      updated: data[i][7] instanceof Date ? data[i][7].getTime() : 0
    });
  }
  return list;
}

function upsertFoodMemory_(entries) {
  if (!entries.length) return;
  var sheet = getOrCreateSheet_(SHEETS.MEMORY, FOOD_MEMORY_HEADERS);
  var data = sheet.getDataRange().getValues();
  var rowByKey = {};
  for (var i = 1; i < data.length; i++) rowByKey[String(data[i][0])] = i + 1;

  entries.forEach(function(e) {
    var key = foodKey_(e.name);
    if (!key || !e.per) return;
    var unit = e.unit === 'portion' ? 'portion' : 'g';
    var qty = Number(e.qty) > 0 ? Number(e.qty) : (unit === 'g' ? 100 : 1);
    var row = [key, String(e.name).substring(0, 120), unit, round1_(qty),
      round2_(Math.max(0, Number(e.per.cals) || 0)), round2_(Math.max(0, Number(e.per.pro) || 0)),
      round2_(Math.max(0, Number(e.per.fib) || 0)), new Date()];
    if (rowByKey[key]) sheet.getRange(rowByKey[key], 1, 1, row.length).setValues([row]);
    else { sheet.appendRow(row); rowByKey[key] = sheet.getLastRow(); }
  });
  PropertiesService.getScriptProperties().setProperty('FOOD_MEMORY_VER', String(Date.now()));
}

// Picks the remembered foods most relevant to what was typed.
function relevantMemory_(memory, text) {
  if (!memory.length) return [];
  var words = foodKey_(text).split(' ').filter(function(w) { return w.length >= 3; });
  var scored = memory.map(function(m) {
    var mw = m.key.split(' ');
    var hits = mw.filter(function(w) { return w.length >= 3 && words.indexOf(w) >= 0; }).length;
    return { m: m, score: mw.length ? hits / mw.length : 0 };
  }).filter(function(s) { return s.score >= 0.5; });

  if (!scored.length && !words.length) {
    return memory.slice().sort(function(a, b) { return b.updated - a.updated; }).slice(0, 10);
  }
  return scored.sort(function(a, b) { return b.score - a.score; }).slice(0, 15).map(function(s) { return s.m; });
}

function memoryPrompt_(entries) {
  if (!entries.length) return '';
  return '\n\nMy own reference values, saved from my previous corrections. When a food matches one of these, ' +
    'use the reference name exactly as written and these values, and use the usual portion unless I say ' +
    'a different amount:\n' + entries.map(function(m) {
      return m.unit === 'g'
        ? '- "' + m.name + '": usual portion ' + Math.round(m.qty) + 'g; per 100g: ' + Math.round(m.per.cals) +
          ' kcal, ' + round1_(m.per.pro) + 'g protein, ' + round1_(m.per.fib) + 'g fibre'
        : '- "' + m.name + '": per portion: ' + Math.round(m.per.cals) + ' kcal, ' +
          round1_(m.per.pro) + 'g protein, ' + round1_(m.per.fib) + 'g fibre';
    }).join('\n');
}

// True if the text gives an amount ("2 eggs", "half a", "large", "300g"...).
function mentionsAmount_(text) {
  return /\d|\b(half|quarter|double|triple|two|three|four|five|six|large|small|big|medium|mini|regular|extra)\b/i
    .test(String(text || ''));
}

// Overwrite Gemini's numbers with yours when the name matches a remembered food.
// If you didn't give an amount, your usual portion is used rather than Gemini's guess.
function applyMemory_(result, memory, text) {
  if (!memory.length) return result;
  var byKey = {};
  memory.forEach(function(m) { byKey[m.key] = m; });
  var useUsual = !mentionsAmount_(text);
  result.items = result.items.map(function(it) {
    var m = byKey[foodKey_(it.name)];
    if (!m) return it;
    var qty = m.unit === 'portion' ? 1 : (useUsual ? m.qty : it.qty);
    return makeItem_(m.name, qty, m.unit, m.per, { confidence: 'high', source: 'yours' });
  });
  return result;
}

function analyzeFoodText(description) {
  description = String(description || '').trim().substring(0, 600);
  if (!description) throw new Error('Describe what you ate first.');

  var props = PropertiesService.getScriptProperties();
  var cache = CacheService.getScriptCache();
  var cacheKey = 'food_ni2_' + md5Hex_(description.toLowerCase() + '|' + (props.getProperty('FOOD_MEMORY_VER') || ''));
  var cached = cache.get(cacheKey);
  if (cached) { try { return JSON.parse(cached); } catch (e) {} }

  var memory = readFoodMemory_();
  var refs = relevantMemory_(memory, description);
  var result = normaliseGeminiItems_(geminiGenerate_([{ text: 'What I ate: ' + description + memoryPrompt_(refs) }]));
  result = applyMemory_(result, memory, description);
  cache.put(cacheKey, JSON.stringify(result), 21600);
  return result;
}

function analyzeFoodImage(dataUrlOrBase64, mimeType, note) {
  var data = String(dataUrlOrBase64 || '').replace(/^data:[^;]+;base64,/, '');
  if (!data) throw new Error('No image received.');
  if (data.length > 7000000) throw new Error('Image is too large. Try again with a smaller photo.');
  note = String(note || '').trim().substring(0, 300);
  var memory = readFoodMemory_();
  var prompt = 'Identify the food or drink in this photo, or read the nutrition label if one is shown.' +
    (note ? '\nMy note about this photo (I know what it is, so this is correct: where it names the food, ' +
            'type, brand, fat percentage, amount or what was eaten, use it instead of what you would guess ' +
            'from the picture): ' + note : '') +
    memoryPrompt_(relevantMemory_(memory, note));
  var result = normaliseGeminiItems_(geminiGenerate_([
    { inlineData: { mimeType: mimeType || 'image/jpeg', data: data } },
    { text: prompt }
  ]));
  return applyMemory_(result, memory, note);
}

// =====================================================================
// WEIGHT HISTORY FROM A SCREENSHOT (another app's weight list or chart)
// =====================================================================

var WEIGHT_IMAGE_SCHEMA = {
  type: 'OBJECT',
  properties: {
    readings: {
      type: 'ARRAY',
      items: {
        type: 'OBJECT',
        properties: {
          date: { type: 'STRING' },
          weight: { type: 'NUMBER' },
          unit: { type: 'STRING', enum: ['kg', 'lb'] }
        },
        required: ['date', 'weight', 'unit'],
        propertyOrdering: ['date', 'weight', 'unit']
      }
    },
    notes: { type: 'STRING' }
  },
  required: ['readings'],
  propertyOrdering: ['readings', 'notes']
};

// Reads dated weigh-ins from a screenshot of another app (a list, a table or a
// chart with labelled points). Nothing is saved here: the app shows them to
// check first, then sends them through ingestHealth's "weights" list.
function readWeightImage(dataUrlOrBase64, mimeType) {
  var data = String(dataUrlOrBase64 || '').replace(/^data:[^;]+;base64,/, '');
  if (!data) throw new Error('No image received.');
  if (data.length > 7000000) throw new Error('Image is too large. Try again with a smaller screenshot.');
  var today = todayIso_();
  var system = [
    'You read weigh-ins from a screenshot of a weight-tracking app, a smart-scale app, Apple Health or a spreadsheet.',
    'Return every weigh-in that has both a readable date and a weight, one entry each, as JSON matching the schema.',
    'date: YYYY-MM-DD. Today is ' + today + '. Dates in this screenshot are UK style (day before month) unless the app clearly uses US style.',
    'When a year is not shown, use the most recent year that keeps the date on or before today. Words like Today and Yesterday are relative to ' + today + '.',
    'weight: the number shown; unit: kg or lb. Convert stone and pounds (e.g. 15 st 4 lb) to lb (15*14+4 = 214) with unit lb.',
    'Skip averages, goals, BMI, body fat and anything that is not a single weigh-in. Never guess a value you cannot read; for a chart, only use points whose value is labelled.',
    'notes: one short sentence on anything left out or unclear.'
  ].join('\n');
  var result = geminiGenerate_([
    { inlineData: { mimeType: mimeType || 'image/jpeg', data: data } },
    { text: 'Read the weigh-ins in this screenshot.' }
  ], { system: system, schema: WEIGHT_IMAGE_SCHEMA, temperature: 0.1 });
  var list = (result && Array.isArray(result.readings)) ? result.readings : [];
  var seen = {};
  var readings = [];
  list.forEach(function(r) {
    var iso = toIso_(r && r.date);
    var w = cleanNumber_(r && r.weight);
    var unit = String((r && r.unit) || 'kg').toLowerCase() === 'lb' ? 'lb' : 'kg';
    if (!/^\d{4}-\d{2}-\d{2}$/.test(iso) || iso > today || w === null) return;
    var lbs = unit === 'kg' ? w * 2.20462 : w;
    if (lbs < 50 || lbs > 1000) return;
    var key = iso + '|' + round1_(lbs);
    if (seen[key]) return;
    seen[key] = true;
    readings.push({ date: iso, weight: round1_(w), unit: unit, lbs: round1_(lbs) });
  });
  readings.sort(function(a, b) { return a.date < b.date ? -1 : 1; });
  return { readings: readings, notes: (result && result.notes) || '' };
}

function getFoodMemory() {
  return readFoodMemory_().map(function(m) {
    return makeItem_(m.name, m.qty, m.unit, m.per, { source: 'yours' });
  });
}

function forgetFood(name) {
  var key = foodKey_(name);
  var sheet = getOrCreateSheet_(SHEETS.MEMORY, FOOD_MEMORY_HEADERS);
  var data = sheet.getDataRange().getValues();
  for (var i = data.length - 1; i >= 1; i--) {
    if (String(data[i][0]) === key) sheet.deleteRow(i + 1);
  }
  PropertiesService.getScriptProperties().setProperty('FOOD_MEMORY_VER', String(Date.now()));
  return 'Forgotten';
}

// =====================================================================
// BARCODES (Open Food Facts)
// =====================================================================

function lookupBarcode(code) {
  code = String(code || '').replace(/\D/g, '');
  if (code.length < 6 || code.length > 14) throw new Error('That does not look like a barcode number.');

  var cache = CacheService.getScriptCache();
  var cached = cache.get('off2_' + code);
  if (cached) { try { return JSON.parse(cached); } catch (e) {} }

  var url = OFF_PRODUCT_URL + code + '.json?fields=code,product_name,product_name_en,brands,nutriments,serving_quantity,serving_size';
  var resp = UrlFetchApp.fetch(url, { muteHttpExceptions: true });
  var status = resp.getResponseCode();
  if (status === 404) return { found: false, barcode: code };
  if (status !== 200) throw new Error('Open Food Facts is unavailable right now (HTTP ' + status + ').');

  var data = JSON.parse(resp.getContentText());
  if (data.status !== 1 || !data.product) return { found: false, barcode: code };

  var p = data.product, n = p.nutriments || {};
  var kcal = cleanNumber_(n['energy-kcal_100g']);
  if (kcal === null && cleanNumber_(n['energy_100g']) !== null) kcal = cleanNumber_(n['energy_100g']) / 4.184;
  if (kcal === null) return { found: false, barcode: code, incomplete: true };

  var name = String(p.product_name_en || p.product_name || 'Unknown product').trim();
  var brand = String(p.brands || '').split(',')[0].trim();
  if (brand && name.toLowerCase().indexOf(brand.toLowerCase()) === -1) name += ' (' + brand + ')';

  var fib = cleanNumber_(n['fiber_100g']);
  var serving = cleanNumber_(p.serving_quantity);
  var result = {
    found: true,
    barcode: code,
    servingLabel: p.serving_size || '',
    fiberMissing: fib === null,
    items: [makeItem_(name, serving > 0 ? Math.round(serving) : 100, 'g',
      { cals: kcal, pro: cleanNumber_(n['proteins_100g']) || 0, fib: fib || 0 },
      { confidence: 'high', source: 'openfoodfacts' })]
  };
  cache.put('off2_' + code, JSON.stringify(result), 21600);
  return result;
}

// =====================================================================
// FOOD DIARY
// =====================================================================
// DailyLog: Date | Time | Food | Calories | Protein | Fiber | Steps | Meal | Grams
// Meal and Grams (columns H and I) are new; older rows without them still work
// (meal is worked out from the time, grams from a "(120g)" name suffix).

var MEALS = ['Breakfast', 'Lunch', 'Dinner', 'Snacks'];

function ensureDailyHeaders_(sheet) {
  var h = sheet.getRange('H1:I1').getValues()[0];
  if (h[0] !== 'Meal' || h[1] !== 'Grams') sheet.getRange('H1:I1').setValues([['Meal', 'Grams']]);
}

function mealFromTime_(time) {
  var m = String(time || '').match(/^(\d{1,2}):(\d{2})/);
  if (!m) return 'Snacks';
  var mins = Number(m[1]) * 60 + Number(m[2]);
  if (mins < 10 * 60 + 30) return 'Breakfast';
  if (mins < 14 * 60 + 30) return 'Lunch';
  if (mins < 17 * 60) return 'Snacks';
  if (mins < 21 * 60 + 30) return 'Dinner';
  return 'Snacks';
}

function cleanMeal_(meal, time) {
  var m = String(meal || '').trim();
  for (var i = 0; i < MEALS.length; i++) if (MEALS[i].toLowerCase() === m.toLowerCase()) return MEALS[i];
  return mealFromTime_(time);
}

// Reads one DailyLog row into a diary entry.
function diaryEntry_(row, rowNumber) {
  var rawName = String(row[2] || '');
  var name = rawName, grams = toNumber_(row[8]);
  var m = rawName.match(/^(.*?)\s*\((\d+(?:\.\d+)?)\s*g\)\s*$/);
  if (m) { name = m[1]; if (!(grams > 0)) grams = Number(m[2]); }
  var time = timeToString_(row[1]);
  return {
    row: rowNumber,
    time: time,
    rawName: rawName,
    name: name,
    grams: grams > 0 ? Math.round(grams) : null,
    meal: cleanMeal_(row[7], time),
    cals: Math.round(Math.max(0, toNumber_(row[3]))),
    pro: round1_(Math.max(0, toNumber_(row[4]))),
    fib: round1_(Math.max(0, toNumber_(row[5])))
  };
}

function validFood_(name, cals, pro, fib) {
  if (!name) throw new Error('Food name is required.');
  if (!isFinite(cals) || cals < 0) throw new Error('Invalid calories.');
  if (!isFinite(pro) || pro < 0) throw new Error('Invalid protein.');
  if (!isFinite(fib) || fib < 0) throw new Error('Invalid fiber.');
}

function saveFoodToSheet(foodName, calories, protein, fiber, dateString) {
  return saveFoodItems([{ name: foodName, cals: calories, pro: protein, fib: fiber }], dateString);
}

// items: [{ name, cals, pro, fib, grams?, remember?: {unit, qty, per} }]
function saveFoodItems(items, dateString, meal) {
  if (!Array.isArray(items) || !items.length) throw new Error('Nothing to save.');
  var dateKey = isoToKey_(inputIso_(dateString));
  var timeString = Utilities.formatDate(new Date(), tz_(), 'HH:mm');
  var mealName = cleanMeal_(meal, timeString);
  var toRemember = [];

  var rows = items.slice(0, 30).map(function(it) {
    var name = String(it.name || '').trim().substring(0, 150);
    var cals = Number(it.cals), pro = Number(it.pro), fib = Number(it.fib);
    validFood_(name, cals, pro, fib);
    var grams = Number(it.grams) > 0 ? Math.round(Number(it.grams)) : '';
    if (it.remember && it.remember.per) {
      toRemember.push({ name: name, unit: it.remember.unit, qty: it.remember.qty, per: it.remember.per });
    }
    return [dateKey, timeString, name, Math.round(cals), round1_(pro), round1_(fib), 0, mealName, grams];
  });

  var sheet = getSheet_(SHEETS.DAILY);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    ensureDailyHeaders_(sheet);
    sheet.getRange(sheet.getLastRow() + 1, 1, rows.length, rows[0].length).setValues(rows);
  } finally {
    lock.releaseLock();
  }
  if (toRemember.length) upsertFoodMemory_(toRemember);
  return { saved: rows.length, remembered: toRemember.map(function(r) { return r.name; }) };
}

// Finds a DailyLog row and checks it is still the entry the app thinks it is
// (rows move when others are deleted).
function verifiedDiaryRow_(sheet, rowNumber, dateString, rawName) {
  var row = Number(rowNumber);
  var targetKey = isoToKey_(inputIso_(dateString));
  if (isFinite(row) && row >= 2 && row <= sheet.getLastRow()) {
    var v = sheet.getRange(row, 1, 1, 9).getValues()[0];
    if (dateToKey_(v[0]) === targetKey && String(v[2]) === String(rawName)) return row;
  }
  var data = sheet.getDataRange().getValues();
  for (var i = data.length - 1; i >= 1; i--) {
    if (dateToKey_(data[i][0]) === targetKey && String(data[i][2]) === String(rawName)) return i + 1;
  }
  throw new Error('Could not find that diary entry. It may have been changed or deleted - refresh and try again.');
}

function deleteDiaryEntry(rowNumber, dateString, rawName) {
  var sheet = getSheet_(SHEETS.DAILY);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    sheet.deleteRow(verifiedDiaryRow_(sheet, rowNumber, dateString, rawName));
  } finally {
    lock.releaseLock();
  }
  return 'Success';
}

// changes: { name, meal, grams, cals, pro, fib, remember }
function updateDiaryEntry(rowNumber, dateString, rawName, changes) {
  changes = changes || {};
  var name = String(changes.name || '').trim().substring(0, 150);
  var cals = Number(changes.cals), pro = Number(changes.pro), fib = Number(changes.fib);
  validFood_(name, cals, pro, fib);
  var grams = Number(changes.grams) > 0 ? Math.round(Number(changes.grams)) : '';

  var sheet = getSheet_(SHEETS.DAILY);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    ensureDailyHeaders_(sheet);
    var row = verifiedDiaryRow_(sheet, rowNumber, dateString, rawName);
    var time = timeToString_(sheet.getRange(row, 2).getValue());
    sheet.getRange(row, 3, 1, 4).setValues([[name, Math.round(cals), round1_(pro), round1_(fib)]]);
    sheet.getRange(row, 8, 1, 2).setValues([[cleanMeal_(changes.meal, time), grams]]);
  } finally {
    lock.releaseLock();
  }

  if (changes.remember) {
    var it = itemFromTotals_(name, grams || 0, cals, pro, fib);
    upsertFoodMemory_([{ name: name, unit: it.unit, qty: it.qty, per: it.per }]);
  }
  return 'Updated';
}

// Copies one day's entries (optionally one meal) onto another day.
function copyDiary(fromDate, toDate, meal) {
  var fromKey = isoToKey_(inputIso_(fromDate));
  var toKey = isoToKey_(inputIso_(toDate));
  var onlyMeal = meal ? cleanMeal_(meal, '') : '';
  var sheet = getSheet_(SHEETS.DAILY);
  var data = sheet.getDataRange().getValues();
  var timeString = Utilities.formatDate(new Date(), tz_(), 'HH:mm');

  var rows = [];
  for (var i = 1; i < data.length; i++) {
    if (dateToKey_(data[i][0]) !== fromKey || String(data[i][2]) === STEPS_ROW_NAME) continue;
    var e = diaryEntry_(data[i], i + 1);
    if (onlyMeal && e.meal !== onlyMeal) continue;
    rows.push([toKey, timeString, e.name, e.cals, e.pro, e.fib, 0, e.meal, e.grams || '']);
  }
  if (!rows.length) return 0;

  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    ensureDailyHeaders_(sheet);
    sheet.getRange(sheet.getLastRow() + 1, 1, rows.length, rows[0].length).setValues(rows);
  } finally {
    lock.releaseLock();
  }
  return rows.length;
}

// Foods you log most, from the last ~2000 diary rows, most frequent/recent first.
function getRecentFoods() {
  var sheet = getSheet_(SHEETS.DAILY);
  var last = sheet.getLastRow();
  if (last < 2) return [];
  var start = Math.max(2, last - 1999);
  var data = sheet.getRange(start, 1, last - start + 1, 9).getValues();
  var today = todayIso_();
  var byKey = {};

  for (var i = data.length - 1; i >= 0; i--) {
    if (String(data[i][2]) === STEPS_ROW_NAME || !data[i][2]) continue;
    var e = diaryEntry_(data[i], start + i);
    var key = foodKey_(e.name);
    if (!key) continue;
    var iso = toIso_(data[i][0]);
    var age = iso ? Math.max(0, daysBetween_(isoToDate_(iso), isoToDate_(today))) : 365;
    if (!byKey[key]) {
      byKey[key] = { entry: e, count: 0, score: 0, lastIso: iso };
    }
    byKey[key].count++;
    byKey[key].score += 1 / (1 + age / 14); // recent logs count more
  }

  return Object.keys(byKey).map(function(k) { return byKey[k]; })
    .sort(function(a, b) { return b.score - a.score; })
    .slice(0, 40)
    .map(function(r) {
      var e = r.entry;
      return itemFromTotals_(e.name, e.grams || 0, e.cals, e.pro, e.fib,
        { source: 'recent', count: r.count, lastIso: r.lastIso });
    });
}

// =====================================================================
// FAVOURITES (stored in the sheet so they work on any device)
// =====================================================================
// Favourites: Name | Unit | Qty | Cals | Pro | Fib | Added  (values per 100g or per portion)

var FAV_HEADERS = ['Name', 'Unit', 'Qty', 'Cals', 'Pro', 'Fib', 'Added'];

function getFavorites() {
  var data = getOrCreateSheet_(SHEETS.FAVS, FAV_HEADERS).getDataRange().getValues();
  var list = [];
  for (var i = 1; i < data.length; i++) {
    if (!data[i][0]) continue;
    list.push(makeItem_(data[i][0], toNumber_(data[i][2], 100), String(data[i][1]),
      { cals: toNumber_(data[i][3]), pro: toNumber_(data[i][4]), fib: toNumber_(data[i][5]) },
      { source: 'favourite', row: i + 1 }));
  }
  return list.sort(function(a, b) { return a.name.localeCompare(b.name); });
}

function addFavorites_(items) {
  var sheet = getOrCreateSheet_(SHEETS.FAVS, FAV_HEADERS);
  var data = sheet.getDataRange().getValues();
  var existing = {};
  for (var i = 1; i < data.length; i++) existing[foodKey_(data[i][0])] = true;
  var added = 0;
  items.forEach(function(it) {
    var name = String(it.name || '').trim().substring(0, 120);
    var key = foodKey_(name);
    if (!key || existing[key] || !it.per) return;
    var unit = it.unit === 'portion' ? 'portion' : 'g';
    sheet.appendRow([name, unit, Number(it.qty) > 0 ? Number(it.qty) : (unit === 'g' ? 100 : 1),
      round2_(Number(it.per.cals) || 0), round2_(Number(it.per.pro) || 0), round2_(Number(it.per.fib) || 0), new Date()]);
    existing[key] = true;
    added++;
  });
  return added;
}

function addFavorite(item) {
  if (!addFavorites_([item])) return 'Already a favourite';
  return 'Added';
}

// One-off import of the favourites the old version kept in the browser.
// Old format: { name, cals, pro, fib (per 100g), grams }
function importFavorites(list) {
  if (!Array.isArray(list)) return 0;
  return addFavorites_(list.slice(0, 200).map(function(f) {
    return { name: f.name, unit: 'g', qty: Number(f.grams) || 100,
      per: { cals: Number(f.cals) || 0, pro: Number(f.pro) || 0, fib: Number(f.fib) || 0 } };
  }));
}

function deleteFavorite(rowNumber, name) {
  var sheet = getOrCreateSheet_(SHEETS.FAVS, FAV_HEADERS);
  var row = Number(rowNumber);
  if (isFinite(row) && row >= 2 && row <= sheet.getLastRow() && String(sheet.getRange(row, 1).getValue()) === String(name)) {
    sheet.deleteRow(row);
    return 'Deleted';
  }
  var data = sheet.getDataRange().getValues();
  for (var i = data.length - 1; i >= 1; i--) {
    if (String(data[i][0]) === String(name)) { sheet.deleteRow(i + 1); return 'Deleted'; }
  }
  throw new Error('Favourite not found. Refresh and try again.');
}

// =====================================================================
// WORKOUTS
// =====================================================================
// Workouts: Date | Start | Type | DurationMin | Calories | DistanceKm | AvgHR | Source

var WORKOUT_HEADERS = ['Date', 'Start', 'Type', 'DurationMin', 'Calories', 'DistanceKm', 'AvgHR', 'Source'];

function numOrNull_(v) { var n = cleanNumber_(v); return n === null ? null : n; }

// "TraditionalStrengthTraining", "traditional strength training", "HKWorkoutActivityTypeWalking" -> tidy label
function workoutType_(raw) {
  var s = String(raw || 'Other').replace(/^HKWorkoutActivityType/, '')
    .replace(/([a-z])([A-Z])/g, '$1 $2').replace(/\s+/g, ' ').trim().toLowerCase();
  var map = { 'traditional strength training': 'Strength training', 'high intensity interval training': 'HIIT' };
  if (map[s]) return map[s];
  return s ? s.charAt(0).toUpperCase() + s.slice(1) : 'Other';
}

function readWorkouts_() {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.WORKOUTS);
  if (!sheet || sheet.getLastRow() < 2) return [];
  var data = sheet.getDataRange().getValues();
  var head = data[0].map(function(h) { return String(h).trim(); });
  function col(name, dflt) { var i = head.indexOf(name); return i >= 0 ? i : dflt; }
  var cD = col('Date', 0), cS = col('Start', 1), cT = col('Type', 2), cM = col('DurationMin', 3),
      cK = col('Calories', 4), cX = col('DistanceKm', 5), cH = col('AvgHR', 6);
  var out = [];
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][cD]);
    if (!iso) continue;
    var km = numOrNull_(data[i][cX]);
    out.push({
      iso: iso,
      start: timeToString_(data[i][cS]),
      type: String(data[i][cT] || 'Other').trim() || 'Other',
      mins: numOrNull_(data[i][cM]),
      kcal: numOrNull_(data[i][cK]),
      km: km === null ? null : round2_(km),
      hr: numOrNull_(data[i][cH])
    });
  }
  out.sort(function(a, b) { return (b.iso + b.start).localeCompare(a.iso + a.start); });
  return out;
}

function weekStartIso_(iso) {
  var dow = (isoToDate_(iso).getDay() + 6) % 7; // Monday = 0
  return shiftIso_(iso, -dow);
}

function getWorkouts(endDateString) {
  var endIso = inputIso_(endDateString);
  var list = readWorkouts_();
  var thisWeek = weekStartIso_(endIso);
  var weekEnd = shiftIso_(thisWeek, 6);

  var weeks = [], byStart = {};
  for (var k = 11; k >= 0; k--) {
    var ws = shiftIso_(thisWeek, -7 * k);
    var w = { start: ws, label: Utilities.formatDate(isoToDate_(ws), tz_(), 'dd MMM'),
              sessions: 0, mins: 0, kcal: 0, km: 0, byType: {} };
    weeks.push(w);
    byStart[ws] = w;
  }

  var typeCounts = {};
  list.forEach(function(wo) {
    typeCounts[wo.type] = (typeCounts[wo.type] || 0) + 1;
    if (wo.iso > weekEnd) return;
    var wk = byStart[weekStartIso_(wo.iso)];
    if (!wk) return;
    wk.sessions++;
    wk.mins += wo.mins || 0;
    wk.kcal += wo.kcal || 0;
    wk.km += wo.km || 0;
    wk.byType[wo.type] = (wk.byType[wo.type] || 0) + (wo.mins || 0);
  });
  weeks.forEach(function(w) { w.mins = Math.round(w.mins); w.kcal = Math.round(w.kcal); w.km = round1_(w.km); });

  var types = Object.keys(typeCounts).map(function(t) { return { type: t, count: typeCounts[t] }; })
    .sort(function(a, b) { return b.count - a.count; });

  return {
    endIso: endIso,
    weeks: weeks,
    thisWeek: weeks[11],
    lastWeek: weeks[10],
    types: types,
    workouts: list,
    sheetMissing: !SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.WORKOUTS)
  };
}

// From the Shortcut webhook: "workouts": [{ start, type, durationMin, calories, distanceKm, avgHR }]
// Also accepts duration / durationSeconds, distance + distanceUnit (km, mi, m), heartRate.
// Matching Date + Start + Type rows are updated, so re-sending is harmless.
function upsertWorkouts_(items) {
  var sheet = getOrCreateSheet_(SHEETS.WORKOUTS, WORKOUT_HEADERS);
  var data = sheet.getDataRange().getValues();
  var rowByKey = {};
  for (var i = 1; i < data.length; i++) {
    rowByKey[toIso_(data[i][0]) + '|' + timeToString_(data[i][1]) + '|' + String(data[i][2]).toLowerCase()] = i + 1;
  }
  var saved = 0;
  items.forEach(function(w) {
    if (!w) return;
    var d = new Date(w.start || w.startDate || '');
    if (isNaN(d.getTime())) return;
    var iso = Utilities.formatDate(d, tz_(), 'yyyy-MM-dd');
    var hm = Utilities.formatDate(d, tz_(), 'HH:mm');
    var type = workoutType_(w.type);

    var mins = numOrNull_(w.durationMin);
    if (mins === null && w.durationSeconds !== undefined) mins = (numOrNull_(w.durationSeconds) || 0) / 60;
    if (mins === null) mins = numOrNull_(w.duration);
    if (mins === null && w.end) mins = (new Date(w.end) - d) / 60000;

    var km = numOrNull_(w.distanceKm !== undefined ? w.distanceKm : w.distance);
    var unit = String(w.distanceUnit || '').toLowerCase();
    if (km !== null && unit.indexOf('mi') === 0) km *= 1.609344;
    else if (km !== null && unit === 'm') km /= 1000;

    var kcal = numOrNull_(w.calories !== undefined ? w.calories : w.activeEnergy);
    var hr = numOrNull_(w.avgHR !== undefined ? w.avgHR : w.heartRate);

    var row = [iso, hm, type,
      mins !== null && isFinite(mins) ? Math.round(mins) : '',
      kcal !== null ? Math.round(kcal) : '',
      km !== null && km > 0 ? round2_(km) : '',
      hr !== null ? Math.round(hr) : '',
      String(w.source || 'Apple Watch')];
    var key = iso + '|' + hm + '|' + type.toLowerCase();
    if (rowByKey[key]) sheet.getRange(rowByKey[key], 1, 1, row.length).setValues([row]);
    else { sheet.appendRow(row); rowByKey[key] = sheet.getLastRow(); }
    saved++;
  });
  return saved;
}

// =====================================================================
// PROGRESS: milestones, streaks and body composition (Weight tab)
// =====================================================================

function stoneLabel_(lbs) {
  var st = Math.floor(lbs / 14), lb = Math.round(lbs - st * 14);
  if (lb === 14) { st++; lb = 0; }
  return st + 'st' + (lb ? ' ' + lb + 'lb' : '');
}

// Longest and current run of consecutive days in a set of ISO dates.
// The current run may end today or yesterday (today isn't over yet).
function streaks_(isoSet, todayIso) {
  var days = Object.keys(isoSet).sort();
  var best = 0, run = 0, prev = null;
  days.forEach(function(iso) {
    run = (prev && shiftIso_(prev, 1) === iso) ? run + 1 : 1;
    if (run > best) best = run;
    prev = iso;
  });
  var cur = 0, d = isoSet[todayIso] ? todayIso : shiftIso_(todayIso, -1);
  while (isoSet[d]) { cur++; d = shiftIso_(d, -1); }
  return { current: cur, best: best };
}

function getProgress() {
  var profile = readProfile_();
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var today = todayIso_();
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var totalInches = profile.feet * 12 + profile.inches;
  var heightM = totalInches * 0.0254;

  // --- Start, peak, current ---
  var peak = null;
  series.forEach(function(s) { if (!peak || s.weight > peak.weight) peak = { weight: s.weight, iso: s.iso }; });
  var lastTrend = null;
  for (var t = daily.length - 1; t >= 0; t--) { if (daily[t].trend !== null) { lastTrend = daily[t]; break; } }
  var latest = series.length ? series[series.length - 1] : null;
  var current = lastTrend ? lastTrend.trend : (latest ? latest.weight : null);
  // Start = your earliest weigh-in (so history brought in from Apple Health or another app counts),
  // falling back to the weight entered at setup when there's no history.
  var first = series.length ? series[0] : null;
  series.forEach(function(s) { if (!first || s.iso < first.iso) first = s; });
  var start = first ? first.weight : (profile.startWeight || (peak ? peak.weight : null));
  var startIso = first ? first.iso : null;
  var ach = null;
  try { ach = achievements_(profile, series, daily, logData, calsByIso, healthMap, today); } catch (e) { console.warn(e.message); }
  if (current === null || start === null) return { empty: true, achievements: ach };

  var goal = profile.goalWeight;
  var lost = start - current;
  var pctToGoal = goal && start > goal ? Math.max(0, Math.min(100, lost / (start - goal) * 100)) : null;

  // --- Milestones: every whole stone, BMI bands, and the goal ---
  var marks = [];
  for (var st = Math.floor(start / 14); st * 14 > (goal || current - 28); st--) {
    if (st * 14 < start) marks.push({ weight: st * 14, label: st + ' stone', kind: 'stone' });
  }
  if (heightM > 0) {
    [40, 35, 30, 25].forEach(function(bmi) {
      var w = round1_(bmi * heightM * heightM * 2.20462);
      if (w < start && w > (goal ? goal - 1 : current - 28)) {
        marks.push({ weight: w, label: bmi === 25 ? 'Healthy BMI (under 25)' : 'BMI under ' + bmi, kind: 'bmi' });
      }
    });
  }
  if (goal && goal < start) marks.push({ weight: goal, label: 'Goal ' + stoneLabel_(goal), kind: 'goal' });
  marks.sort(function(a, b) { return b.weight - a.weight; });

  // A milestone counts as reached the first day the smoothed trend is at or
  // below it after your peak. Milestones above your highest recorded weight
  // were passed before your records start.
  var peakIso = peak ? peak.iso : '';
  marks.forEach(function(m) {
    m.stoneText = stoneLabel_(m.weight);
    if (peak && m.weight >= peak.weight) { m.reached = true; m.date = null; m.beforeRecords = true; return; }
    m.reached = false; m.date = null;
    var prevWeighIn = null;
    for (var i = 0; i < daily.length; i++) {
      var dd = daily[i];
      if (dd.weight !== null && dd.iso < peakIso) prevWeighIn = dd.iso;
      if (dd.iso < peakIso || dd.trend === null) continue;
      if (dd.trend <= m.weight) {
        m.reached = true; m.date = dd.iso;
        // First reading after a 2-week+ gap: it happened some time during the gap.
        m.approx = !!(prevWeighIn && daysBetween_(isoToDate_(prevWeighIn), isoToDate_(dd.iso)) > MAX_GAP_DAYS);
        break;
      }
      if (dd.weight !== null) prevWeighIn = dd.iso;
    }
    if (!m.reached) m.toGo = round1_(current - m.weight);
  });
  var next = marks.filter(function(m) { return !m.reached; })[0] || null;

  // --- Streaks ---
  var weighSet = {};
  series.forEach(function(s) { weighSet[s.iso] = true; });
  var foodSet = {};
  Object.keys(calsByIso).forEach(function(iso) { if (calsByIso[iso] >= MIN_LOGGED_KCAL) foodSet[iso] = true; });

  // --- Body composition (days with both a weigh-in and a body-fat reading) ---
  var comp = [];
  series.forEach(function(s) {
    var h = healthMap[s.iso];
    if (h && h.bodyFat !== null && h.bodyFat > 0 && h.bodyFat < 80) {
      var fat = s.weight * h.bodyFat / 100;
      comp.push({ iso: s.iso, weight: round1_(s.weight), bf: round1_(h.bodyFat), fat: round1_(fat), lean: round1_(s.weight - fat) });
    }
  });
  // Drop misreads (e.g. a 5% reading from a bad contact): anything more than
  // 6 points away from your median body fat.
  if (comp.length >= 3) {
    var bfs = comp.map(function(p) { return p.bf; }).sort(function(a, b) { return a - b; });
    var med = bfs[Math.floor(bfs.length / 2)];
    var kept = comp.filter(function(p) { return Math.abs(p.bf - med) <= 6; });
    var dropped = comp.length - kept.length;
    comp = kept;
  }
  var composition = null;
  if (comp.length) {
    // Average the first and last few readings: scale body-fat readings are noisy.
    var n = Math.min(3, Math.floor(comp.length / 2)) || 1;
    function avg(list, key) { return list.reduce(function(a, p) { return a + p[key]; }, 0) / list.length; }
    var first = comp.slice(0, n), last = comp.slice(-n);
    var dFat = avg(last, 'fat') - avg(first, 'fat'), dLean = avg(last, 'lean') - avg(first, 'lean');
    var dTotal = dFat + dLean;
    composition = {
      points: comp,
      latest: comp[comp.length - 1],
      from: comp[0].iso,
      fatChange: round1_(dFat),
      leanChange: round1_(dLean),
      fatShareOfLoss: dTotal < -0.5 ? Math.round(Math.max(0, Math.min(150, dFat / dTotal * 100))) : null,
      readings: comp.length,
      ignored: dropped || 0
    };
  }

  // --- Forecast: when the goal and next milestone arrive at the recent pace of the trend ---
  var forecast = null;
  if (lastTrend) {
    var idxF = trendIndex_(daily), basis = 0, then = null;
    [28, 21, 14].some(function(n) {
      var v = trendAt_(daily, idxF, shiftIso_(lastTrend.iso, -n));
      if (v !== null) { basis = n; then = v; return true; }
      return false;
    });
    if (then !== null) {
      var perWeek = (then - current) / basis * 7; // positive = losing
      forecast = { perWeek: round1_(perWeek), basisDays: basis, from: lastTrend.iso };
      var eta = function(target) {
        if (!(perWeek > 0.1) || target === null || target === undefined || target >= current) return null;
        var days = Math.ceil((current - target) / perWeek * 7);
        return days > 3650 ? null : shiftIso_(lastTrend.iso, days);
      };
      if (goal && goal < current) {
        forecast.goalIso = eta(goal);
        // A faster and a slower pace either side, so the date isn't read as a promise.
        if (forecast.goalIso && perWeek > 0.3) {
          forecast.goalIsoFast = shiftIso_(lastTrend.iso, Math.ceil((current - goal) / (perWeek * 1.25) * 7));
          forecast.goalIsoSlow = shiftIso_(lastTrend.iso, Math.ceil((current - goal) / (perWeek * 0.75) * 7));
        }
      }
      if (next) { forecast.nextIso = eta(next.weight); forecast.nextLabel = next.label; }
      forecast.status = perWeek > 0.1 ? 'losing' : (perWeek < -0.1 ? 'gaining' : 'steady');
    }
  }

  return {
    forecast: forecast,
    start: round1_(start),
    startSource: first ? 'first' : (profile.startWeight ? 'profile' : 'peak'),
    startIso: startIso,
    peak: peak ? { weight: round1_(peak.weight), iso: peak.iso } : null,
    current: round1_(current),
    currentStone: stoneLabel_(current),
    lost: round1_(lost),
    goal: goal,
    pctToGoal: pctToGoal === null ? null : Math.round(pctToGoal),
    milestones: marks,
    next: next,
    streaks: { weighIn: streaks_(weighSet, today), food: streaks_(foodSet, today) },
    composition: composition,
    achievements: ach
  };
}

// --- Workouts sent as text lines from a Shortcut (or any other source) ---
// One per line: "start | end | type | calories | distance | avgHR"
// Distance may include a unit ("3.2 km", "2 mi", "850 m"); missing fields are fine.
function parseWorkoutLines_(raw) {
  var lines = Array.isArray(raw) ? raw : String(raw || '').split(/\r?\n/);
  var out = [];
  lines.forEach(function(line) {
    var p = String(line || '').split('|').map(function(s) { return s.trim(); });
    if (p.length < 3 || !p[0]) return;
    var dist = p[4] || '', unit = '';
    var um = dist.match(/(km|mi|miles?|m)\b/i);
    if (um) unit = um[1].toLowerCase().indexOf('mi') === 0 ? 'mi' : um[1].toLowerCase();
    out.push({ start: p[0], end: p[1], type: p[2], calories: p[3], distance: dist, distanceUnit: unit || 'km', avgHR: p[5] });
  });
  return out;
}

// =====================================================================
// MOUNJARO (tirzepatide) - doses, injection sites, side effects, report
// =====================================================================
// Mounjaro:    Date | Time | Dose (mg) | Site | Notes
// SideEffects: Date | Symptom | Severity | Notes
// Levels are estimated in the browser from published average
// pharmacokinetics (see MJ_PK in Index.html); nothing here is a blood test.

var MJ_HEADERS = ['Date', 'Time', 'Dose (mg)', 'Site', 'Notes', 'Pen (mg)', 'Clicks'];
// A KwikPen delivers a full dose in 60 clicks, so each click is pen strength / 60.
var MJ_CLICKS_PER_DOSE = 60;
var SE_HEADERS = ['Date', 'Symptom', 'Severity', 'Notes'];
var MJ_SITES = ['Abdomen left', 'Abdomen right', 'Thigh left', 'Thigh right', 'Arm left', 'Arm right'];
var MJ_DOSES = [2.5, 5, 7.5, 10, 12.5, 15];

function readDoses_() {
  var sheet = getOrCreateSheet_(SHEETS.MOUNJARO, MJ_HEADERS);
  var data = sheet.getDataRange().getValues();
  var out = [];
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    var dose = cleanNumber_(data[i][2]);
    if (!iso || dose === null) continue;
    var pen = cleanNumber_(data[i][5]), clicks = cleanNumber_(data[i][6]);
    out.push({ row: i + 1, iso: iso, time: timeToString_(data[i][1]) || '08:00', dose: dose,
               site: String(data[i][3] || ''), notes: String(data[i][4] || ''),
               pen: (pen && clicks) ? pen : null, clicks: (pen && clicks) ? clicks : null });
  }
  out.sort(function(a, b) { return (a.iso + a.time).localeCompare(b.iso + b.time); });
  return out;
}

function readSideEffects_() {
  var sheet = getOrCreateSheet_(SHEETS.SIDE_EFFECTS, SE_HEADERS);
  var data = sheet.getDataRange().getValues();
  var out = [];
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    if (!iso || !data[i][1]) continue;
    out.push({ row: i + 1, iso: iso, symptom: String(data[i][1]), severity: String(data[i][2] || 'Mild'), notes: String(data[i][3] || '') });
  }
  out.sort(function(a, b) { return b.iso.localeCompare(a.iso); });
  return out;
}

// Weight change during each dose level (dose periods run until the dose changes).
function dosePeriods_(doses, daily, idx) {
  var periods = [];
  doses.forEach(function(d) {
    var last = periods[periods.length - 1];
    if (!last || last.dose !== d.dose) periods.push({ dose: d.dose, from: d.iso, to: d.iso, injections: 1 });
    else { last.to = d.iso; last.injections++; }
  });
  var today = todayIso_();
  periods.forEach(function(p, i) {
    var end = i < periods.length - 1 ? periods[i + 1].from : today;
    p.until = end;
    p.days = Math.max(1, daysBetween_(isoToDate_(p.from), isoToDate_(end)));
    var w0 = trendAt_(daily, idx, p.from), w1 = trendAt_(daily, idx, end);
    p.startWeight = w0 === null ? null : round1_(w0);
    p.endWeight = w1 === null ? null : round1_(w1);
    p.change = (w0 !== null && w1 !== null) ? round1_(w1 - w0) : null;
    p.perWeek = p.change !== null ? round2_(p.change / (p.days / 7)) : null;
  });
  return periods;
}

function getMounjaro() {
  var doses = readDoses_();
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var idx = trendIndex_(daily);
  var first = doses.length ? doses[0].iso : null;

  // Weight trend from 2 weeks before the first dose (or the last 90 days).
  var fromIso = first ? shiftIso_(first, -14) : shiftIso_(todayIso_(), -90);
  var weight = daily.filter(function(d) { return d.iso >= fromIso && d.trend !== null; })
    .map(function(d) { return { iso: d.iso, trend: round1_(d.trend), weight: d.weight }; });

  var startW = first ? trendAt_(daily, idx, first) : null;
  var nowW = daily.length ? daily[daily.length - 1].trend : null;

  return {
    doses: doses,
    sideEffects: readSideEffects_(),
    sites: MJ_SITES,
    doseOptions: MJ_DOSES,
    clicksPerDose: MJ_CLICKS_PER_DOSE,
    weight: weight,
    sinceStart: (startW !== null && nowW !== null) ? {
      from: first, startWeight: round1_(startW), current: round1_(nowW), change: round1_(nowW - startW),
      weeks: round1_(daysBetween_(isoToDate_(first), isoToDate_(todayIso_())) / 7)
    } : null,
    periods: dosePeriods_(doses, daily, idx),
    costs: mjCosts_(doses, readPens_(), (startW !== null && nowW !== null) ? round1_(nowW - startW) : null)
  };
}

// ---------------------------------------------------------------------
// Cost tracker. MounjaroPens: Date | Pen (mg) | Price (£) | Supplier | Notes
// A KwikPen holds 4 full doses (4 x 60 clicks). Each logged dose is costed
// from the most recent pen of that strength bought on or before that day.
// ---------------------------------------------------------------------
var PEN_HEADERS = ['Date', 'Pen (mg)', 'Price (£)', 'Supplier', 'Notes'];
var MJ_DOSES_PER_PEN = 4;

function readPens_() {
  var data = getOrCreateSheet_(SHEETS.PENS, PEN_HEADERS).getDataRange().getValues();
  var out = [];
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]), pen = cleanNumber_(data[i][1]), price = cleanNumber_(data[i][2]);
    if (!iso || pen === null || price === null) continue;
    out.push({ row: i + 1, iso: iso, pen: pen, price: price, supplier: String(data[i][3] || ''), notes: String(data[i][4] || '') });
  }
  out.sort(function(a, b) { return a.iso.localeCompare(b.iso); });
  return out;
}

function penPriceFor_(pens, strength, iso) {
  var before = null, after = null;
  pens.forEach(function(p) {
    if (p.pen !== strength) return;
    if (p.iso <= iso) before = p;
    else if (!after) after = p;
  });
  return before || after; // a dose taken before any logged purchase uses the first known price
}

function mjCosts_(doses, pens, weightChange) {
  var today = todayIso_();
  var spent = 0;
  pens.forEach(function(p) { spent += p.price; });
  var used = 0, costed = 0, uncosted = 0;
  var doseCosts = doses.map(function(d) {
    var strength = d.clicks ? d.pen : d.dose;
    var p = penPriceFor_(pens, strength, d.iso);
    if (!p) { uncosted++; return null; }
    var fraction = d.clicks ? d.clicks / (MJ_DOSES_PER_PEN * MJ_CLICKS_PER_DOSE) : 1 / MJ_DOSES_PER_PEN;
    var c = p.price * fraction;
    used += c; costed++;
    return round2_(c);
  });

  // Spend by month (purchases) and value used by month (doses), last 12 months.
  var months = [];
  var cur = today.substring(0, 7);
  for (var k = 11; k >= 0; k--) {
    var dt = isoToDate_(cur + '-01'); dt.setMonth(dt.getMonth() - k);
    months.push({ month: dt.getFullYear() + '-' + ('0' + (dt.getMonth() + 1)).slice(-2), spent: 0, used: 0 });
  }
  var mIdx = {};
  months.forEach(function(m, i) { mIdx[m.month] = i; });
  pens.forEach(function(p) { var i = mIdx[p.iso.substring(0, 7)]; if (i !== undefined) months[i].spent += p.price; });
  doses.forEach(function(d, j) { var i = mIdx[d.iso.substring(0, 7)]; if (i !== undefined && doseCosts[j] !== null) months[i].used += doseCosts[j]; });
  months.forEach(function(m) { m.spent = round2_(m.spent); m.used = round2_(m.used); });
  while (months.length && !months[0].spent && !months[0].used) months.shift();

  var firstIso = pens.length ? pens[0].iso : null;
  var monthsSince = firstIso ? Math.max(1, daysBetween_(isoToDate_(firstIso), isoToDate_(today)) / 30.44) : null;
  var lastCost = null;
  for (var j = doseCosts.length - 1; j >= 0; j--) { if (doseCosts[j] !== null) { lastCost = doseCosts[j]; break; } }
  var lost = (weightChange !== null && weightChange < 0) ? -weightChange : null;

  return {
    pens: pens.slice().reverse(),
    spent: round2_(spent),
    used: round2_(used),
    inHand: round2_(Math.max(0, spent - used)),
    perMonth: monthsSince ? round2_(spent / monthsSince) : null,
    lastDoseCost: lastCost,
    monthlyAtCurrent: lastCost !== null ? round2_(lastCost * 52 / 12) : null,
    perLb: (lost && costed) ? round2_(used / lost) : null,
    lost: lost,
    costedDoses: costed,
    uncostedDoses: uncosted,
    doseCosts: doseCosts,
    months: months
  };
}

function logPen(p) {
  p = p || {};
  var iso = inputIso_(p.date);
  var pen = cleanNumber_(p.pen), price = cleanNumber_(p.price);
  if (MJ_DOSES.indexOf(pen) < 0) throw new Error('Choose the pen strength.');
  if (price === null || price <= 0 || price > 2000) throw new Error('Enter the price you paid in £.');
  var sheet = getOrCreateSheet_(SHEETS.PENS, PEN_HEADERS);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    sheet.appendRow([isoToKey_(iso), pen, round2_(price), String(p.supplier || '').substring(0, 80), String(p.notes || '').substring(0, 300)]);
  } finally { lock.releaseLock(); }
  return 'Logged';
}

function deletePen(rowNumber, iso, price) {
  var sheet = getOrCreateSheet_(SHEETS.PENS, PEN_HEADERS);
  var row = Number(rowNumber);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    if (isFinite(row) && row >= 2 && row <= sheet.getLastRow()) {
      var v = sheet.getRange(row, 1, 1, 3).getValues()[0];
      if (toIso_(v[0]) === iso && Math.abs(Number(v[2]) - Number(price)) < 0.005) { sheet.deleteRow(row); return 'Deleted'; }
    }
  } finally { lock.releaseLock(); }
  throw new Error('Could not find that purchase. Refresh and try again.');
}

function logDose(d) {
  d = d || {};
  var iso = inputIso_(d.date);
  var time = /^\d{1,2}:\d{2}$/.test(String(d.time || '')) ? String(d.time) : Utilities.formatDate(new Date(), tz_(), 'HH:mm');
  var dose = cleanNumber_(d.dose);
  var pen = cleanNumber_(d.pen), clicks = cleanNumber_(d.clicks);
  if (pen !== null || clicks !== null) {
    if (MJ_DOSES.indexOf(pen) < 0) throw new Error('Choose your pen strength.');
    if (clicks === null || clicks < 1 || clicks > MJ_CLICKS_PER_DOSE || Math.round(clicks) !== clicks)
      throw new Error('Clicks must be a whole number from 1 to ' + MJ_CLICKS_PER_DOSE + '.');
    dose = Math.round(pen * clicks / MJ_CLICKS_PER_DOSE * 100) / 100;
  } else { pen = ''; clicks = ''; }
  if (dose === null || dose <= 0 || dose > 20) throw new Error('Choose a dose between 2.5 and 15 mg.');
  var site = MJ_SITES.indexOf(d.site) >= 0 ? d.site : '';
  var sheet = getOrCreateSheet_(SHEETS.MOUNJARO, MJ_HEADERS);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    if (String(sheet.getRange(1, 6, 1, 1).getValues()[0][0] || '') !== 'Pen (mg)') sheet.getRange(1, 6, 1, 2).setValues([['Pen (mg)', 'Clicks']]);
    sheet.appendRow([isoToKey_(iso), time, dose, site, String(d.notes || '').substring(0, 300), pen, clicks]);
  } finally { lock.releaseLock(); }
  return 'Logged';
}

function deleteDose(rowNumber, iso, time) {
  var sheet = getOrCreateSheet_(SHEETS.MOUNJARO, MJ_HEADERS);
  var row = Number(rowNumber);
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    if (isFinite(row) && row >= 2 && row <= sheet.getLastRow()) {
      var v = sheet.getRange(row, 1, 1, 2).getValues()[0];
      if (toIso_(v[0]) === iso && timeToString_(v[1]) === time) { sheet.deleteRow(row); return 'Deleted'; }
    }
  } finally { lock.releaseLock(); }
  throw new Error('Could not find that dose. Refresh and try again.');
}

function logSideEffects(entry) {
  entry = entry || {};
  var iso = inputIso_(entry.date);
  var symptoms = Array.isArray(entry.symptoms) ? entry.symptoms : [entry.symptoms];
  var severity = ['Mild', 'Moderate', 'Severe'].indexOf(entry.severity) >= 0 ? entry.severity : 'Mild';
  var rows = symptoms.filter(Boolean).slice(0, 12).map(function(s) {
    return [isoToKey_(iso), String(s).substring(0, 60), severity, String(entry.notes || '').substring(0, 300)];
  });
  if (!rows.length) throw new Error('Pick at least one symptom.');
  var sheet = getOrCreateSheet_(SHEETS.SIDE_EFFECTS, SE_HEADERS);
  sheet.getRange(sheet.getLastRow() + 1, 1, rows.length, 4).setValues(rows);
  return rows.length;
}

function deleteSideEffect(rowNumber, iso, symptom) {
  var sheet = getOrCreateSheet_(SHEETS.SIDE_EFFECTS, SE_HEADERS);
  var row = Number(rowNumber);
  if (isFinite(row) && row >= 2 && row <= sheet.getLastRow()) {
    var v = sheet.getRange(row, 1, 1, 2).getValues()[0];
    if (toIso_(v[0]) === iso && String(v[1]) === symptom) { sheet.deleteRow(row); return 'Deleted'; }
  }
  throw new Error('Could not find that entry. Refresh and try again.');
}

// ---------------------------------------------------------------------
// PDF report for appointments (saved to Google Drive, link returned)
// Needs the https://www.googleapis.com/auth/drive scope in appsscript.json.
// ---------------------------------------------------------------------
// ---------------------------------------------------------------------
// Ask Gemini about Mounjaro, with your own dose / level / side-effect data
// ---------------------------------------------------------------------
var MJ_SYSTEM_PROMPT = [
  'You answer questions about Mounjaro (tirzepatide) for one person who uses it for weight loss.',
  'They live in Northern Ireland, use the UK Mounjaro KwikPen, weigh themselves in lb, and track everything in a personal app.',
  'Use UK terms and services: GP, pharmacist, prescriber, NHS 111, 999, the patient information leaflet, the MHRA Yellow Card scheme.',
  '',
  'A snapshot of their own data comes with each question. Use it when it helps: refer to their actual doses, timing, estimated levels, side effects and weight trend.',
  'The "estimated level" figures come from a simple model using published average tirzepatide pharmacokinetics (absorption peak about 24 h after injection, half-life about 5 days, about 80% bioavailable). They are estimates of the amount in the body, not blood tests. Say so if they lean on them.',
  'Some doses are logged as "clicks" from a multi-dose KwikPen (pen strength / 60 per click). Clicking out part of a dose is not covered by the licence. Explain facts about it plainly if asked, but do not encourage it, and never give a schedule for changing clicks or dose.',
  '',
  'How to answer:',
  '- Be practical, direct and warm. Lead with the answer. Usually under 200 words; longer only if the question needs it.',
  '- Plain text. Short paragraphs, and "- " bullets when listing. You may use **bold** sparingly. No headings, no tables.',
  '- Base answers on the Mounjaro SmPC / patient leaflet, NICE guidance and good clinical evidence. If something is uncertain or not well studied, say so rather than guessing.',
  '- You are not their doctor. For any decision about starting, stopping, changing or skipping doses, or about other medicines, tell them to check with their prescriber or pharmacist. Do not end every answer with a generic disclaimer; only add it where it matters.',
  '- Missed dose (leaflet): take it as soon as possible within 4 days (96 hours) of the due time; if more than 4 days have passed, skip it and take the next dose on the usual day. At least 3 days (72 h) must separate two doses.',
  '- Urgent warning signs: say clearly to get help now (999 or A&E, or NHS 111 if unsure) for severe, persistent stomach pain that may spread to the back, with or without vomiting (possible pancreatitis); severe upper-right abdominal pain, fever or yellowing skin/eyes (gallbladder); signs of a severe allergic reaction; severe or persistent vomiting/diarrhoea with signs of dehydration; or thoughts of self-harm.',
  '- Useful facts to bring in when relevant: nausea and other stomach side effects are most common in the days after starting or increasing a dose and usually ease; smaller meals, eating slowly, stopping when full and avoiding very fatty food help; protein and fluids matter on a reduced appetite; Mounjaro can reduce how well oral contraceptive pills work for 4 weeks after starting and after each dose increase.',
  '- If the question is not about Mounjaro, weight loss, diet or related health, answer briefly or steer back.'
].join('\n');

function askMounjaro(question, history, context) {
  question = String(question || '').trim().substring(0, 1000);
  if (!question) throw new Error('Type a question first.');
  var contents = [];
  (Array.isArray(history) ? history : []).slice(-8).forEach(function(m) {
    if (!m || !m.text) return;
    contents.push({ role: m.role === 'model' ? 'model' : 'user', parts: [{ text: String(m.text).substring(0, 3000) }] });
  });
  var snapshot = 'MY DATA (as of ' + Utilities.formatDate(new Date(), tz_(), 'EEE d MMM yyyy HH:mm') + '):\n' +
    String(context || 'No Mounjaro data logged yet.').substring(0, 6000);
  contents.push({ role: 'user', parts: [{ text: snapshot + '\n\nMY QUESTION: ' + question }] });
  return geminiGenerate_(null, { text: true, system: MJ_SYSTEM_PROMPT, contents: contents, temperature: 0.4 });
}

function createMounjaroReport(weeks) {
  weeks = Math.min(260, Math.max(4, Number(weeks) || 12));
  var today = todayIso_();
  var fromIso = shiftIso_(today, -weeks * 7);
  var profile = readProfile_();
  var mj = getMounjaro();
  var series = readWeightSeries_();
  var daily = computeTrend_(series);
  var idx = trendIndex_(daily);
  var heightM = (profile.feet * 12 + profile.inches) * 0.0254;
  function bmi(lbs) { return heightM > 0 ? round1_(lbs / 2.20462 / (heightM * heightM)) : ''; }
  function fmt(iso) { return Utilities.formatDate(isoToDate_(iso), tz_(), 'd MMM yyyy'); }
  function esc(s) { return String(s === null || s === undefined ? '' : s).replace(/[&<>"]/g, function(c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }

  var doses = mj.doses.filter(function(d) { return d.iso >= fromIso; });
  var effects = mj.sideEffects.filter(function(e) { return e.iso >= fromIso; });
  var wNow = daily.length ? daily[daily.length - 1].trend : null;
  var wFrom = trendAt_(daily, idx, fromIso);

  // Weekly average weights (Mon-Sun) with the dose in effect that week.
  var weekRows = [];
  for (var ws = weekStartIso_(fromIso); ws <= today; ws = shiftIso_(ws, 7)) {
    var we = shiftIso_(ws, 6);
    var avg = averageBetween_(series, ws, we);
    var wkDoses = mj.doses.filter(function(d) { return d.iso <= we; }); // dose in effect by the end of the week
    var wkFx = mj.sideEffects.filter(function(e) { return e.iso >= ws && e.iso <= we; });
    weekRows.push({ ws: ws, avg: avg, dose: wkDoses.length ? wkDoses[wkDoses.length - 1].dose : null, fx: wkFx.length });
  }
  var minW = Infinity, maxW = -Infinity;
  weekRows.forEach(function(r) { if (r.avg !== null) { minW = Math.min(minW, r.avg); maxW = Math.max(maxW, r.avg); } });

  var symptomCounts = {};
  effects.forEach(function(e) {
    var k = e.symptom;
    symptomCounts[k] = symptomCounts[k] || { n: 0, worst: 'Mild' };
    symptomCounts[k].n++;
    if (['Mild', 'Moderate', 'Severe'].indexOf(e.severity) > ['Mild', 'Moderate', 'Severe'].indexOf(symptomCounts[k].worst)) symptomCounts[k].worst = e.severity;
  });

  var css = 'body{font-family:Arial,Helvetica,sans-serif;color:#111;font-size:11px;margin:24px}' +
    'h1{font-size:20px;margin:0 0 4px}h2{font-size:14px;margin:18px 0 6px;border-bottom:2px solid #2563eb;padding-bottom:3px}' +
    'table{border-collapse:collapse;width:100%}th,td{border:1px solid #ccc;padding:4px 6px;text-align:left}th{background:#eef2ff}' +
    '.muted{color:#666}.kpi td{border:none;padding:2px 12px 2px 0}.bar{background:#60a5fa;height:9px}';
  var h = '<html><head><style>' + css + '</style></head><body>';
  h += '<h1>Mounjaro (tirzepatide) treatment report</h1>';
  h += '<div class="muted">' + fmt(fromIso) + ' to ' + fmt(today) + ' &middot; generated ' + Utilities.formatDate(new Date(), tz_(), 'd MMM yyyy HH:mm') + '</div>';

  h += '<h2>Summary</h2><table class="kpi">';
  if (mj.sinceStart) {
    h += '<tr><td>Started Mounjaro</td><td><b>' + fmt(mj.sinceStart.from) + '</b> (' + mj.sinceStart.weeks + ' weeks)</td></tr>';
    h += '<tr><td>Weight at first dose</td><td><b>' + mj.sinceStart.startWeight + ' lb</b> (BMI ' + bmi(mj.sinceStart.startWeight) + ')</td></tr>';
  }
  if (wNow !== null) h += '<tr><td>Current weight (trend)</td><td><b>' + round1_(wNow) + ' lb</b> (' + round1_(wNow / 2.20462) + ' kg, BMI ' + bmi(wNow) + ')</td></tr>';
  if (mj.sinceStart) h += '<tr><td>Change since first dose</td><td><b>' + (mj.sinceStart.change > 0 ? '+' : '') + mj.sinceStart.change + ' lb</b></td></tr>';
  if (wFrom !== null && wNow !== null) h += '<tr><td>Change in this report period</td><td><b>' + (wNow - wFrom > 0 ? '+' : '') + round1_(wNow - wFrom) + ' lb</b></td></tr>';
  var lastDose = mj.doses[mj.doses.length - 1];
  if (lastDose) h += '<tr><td>Current dose</td><td><b>' + lastDose.dose + ' mg weekly</b> (last taken ' + fmt(lastDose.iso) + ')</td></tr>';
  if (profile.goalWeight) h += '<tr><td>Goal weight</td><td>' + profile.goalWeight + ' lb</td></tr>';
  h += '</table>';

  if (mj.periods.length) {
    h += '<h2>Weight change by dose</h2><table><tr><th>Dose</th><th>From</th><th>Weeks</th><th>Injections</th><th>Start (lb)</th><th>End (lb)</th><th>Change</th><th>Per week</th></tr>';
    mj.periods.forEach(function(p) {
      h += '<tr><td>' + p.dose + ' mg</td><td>' + fmt(p.from) + '</td><td>' + round1_(p.days / 7) + '</td><td>' + p.injections + '</td><td>' + esc(p.startWeight) +
        '</td><td>' + esc(p.endWeight) + '</td><td>' + (p.change === null ? '' : (p.change > 0 ? '+' : '') + p.change + ' lb') + '</td><td>' + (p.perWeek === null ? '' : p.perWeek + ' lb') + '</td></tr>';
    });
    h += '</table>';
  }

  h += '<h2>Weekly average weight</h2><table><tr><th>Week of</th><th>Avg (lb)</th><th style="width:38%"></th><th style="white-space:nowrap">Dose</th><th>Side effects</th></tr>';
  weekRows.forEach(function(r) {
    var pct = (r.avg !== null && maxW > minW) ? Math.round(15 + 85 * (r.avg - minW) / (maxW - minW)) : (r.avg !== null ? 60 : 0);
    h += '<tr><td>' + fmt(r.ws) + '</td><td>' + (r.avg === null ? '&ndash;' : round1_(r.avg)) + '</td><td>' +
      (r.avg === null ? '' : '<div class="bar" style="width:' + pct + '%"></div>') + '</td><td>' + (r.dose === null ? '' : r.dose + ' mg') + '</td><td>' + (r.fx || '') + '</td></tr>';
  });
  h += '</table>';

  h += '<h2>Injection log</h2>';
  if (!doses.length) h += '<div class="muted">No injections logged in this period.</div>';
  else {
    h += '<table><tr><th>Date</th><th>Time</th><th>Dose</th><th>Site</th><th>Days since previous</th><th>Notes</th></tr>';
    doses.forEach(function(d) {
      var k = mj.doses.indexOf(d), prev = k > 0 ? mj.doses[k - 1] : null;
      var gap = prev ? daysBetween_(isoToDate_(prev.iso), isoToDate_(d.iso)) : '';
      h += '<tr><td>' + fmt(d.iso) + '</td><td>' + esc(d.time) + '</td><td>' + d.dose + ' mg' + (d.clicks ? '<div class="muted">' + d.clicks + ' clicks, ' + d.pen + ' mg pen</div>' : '') + '</td><td>' + esc(d.site) + '</td><td>' + gap + '</td><td>' + esc(d.notes) + '</td></tr>';
    });
    h += '</table>';
  }

  h += '<h2>Side effects</h2>';
  if (!effects.length) h += '<div class="muted">None logged in this period.</div>';
  else {
    h += '<table><tr><th>Symptom</th><th>Times logged</th><th>Worst severity</th></tr>';
    Object.keys(symptomCounts).sort(function(a, b) { return symptomCounts[b].n - symptomCounts[a].n; }).forEach(function(k) {
      h += '<tr><td>' + esc(k) + '</td><td>' + symptomCounts[k].n + '</td><td>' + symptomCounts[k].worst + '</td></tr>';
    });
    h += '</table><br><table><tr><th>Date</th><th>Symptom</th><th>Severity</th><th>Notes</th></tr>';
    effects.slice().reverse().forEach(function(e) {
      h += '<tr><td>' + fmt(e.iso) + '</td><td>' + esc(e.symptom) + '</td><td>' + e.severity + '</td><td>' + esc(e.notes) + '</td></tr>';
    });
    h += '</table>';
  }

  h += '<p class="muted" style="margin-top:18px">Weights are smoothed trend values from daily weigh-ins. Prepared from self-recorded data in a personal tracking app.</p>';
  h += '</body></html>';

  var name = 'Mounjaro report ' + today + '.pdf';
  var blob = HtmlService.createHtmlOutput(h).getAs('application/pdf').setName(name);
  var folders = DriveApp.getFoldersByName('Team PR Fitness Reports');
  var folder = folders.hasNext() ? folders.next() : DriveApp.createFolder('Team PR Fitness Reports');
  var file = folder.createFile(blob);
  return { url: file.getUrl(), name: name };
}

// =====================================================================
// SETTINGS
// =====================================================================

function getSettings() {
  var profile = readProfile_();
  var url = '';
  try { url = ScriptApp.getService().getUrl() || ''; } catch (e) {}
  return {
    goalWeight: profile.goalWeight,
    deficit: profile.deficit,
    exerciseMode: profile.exerciseMode,
    exercisePct: profile.exercisePct,
    plan: profile.plan,
    pace: profile.pace,
    waterTarget: profile.waterMl,
    stepTarget: profile.stepTarget,
    stepGoalMode: profile.stepGoalMode,
    stepGoalMax: profile.stepGoalMax,
    defaultWater: waterTarget_({ weightLbs: profile.weightLbs }, profile.weightLbs),
    geminiConfigured: !!PropertiesService.getScriptProperties().getProperty('GEMINI_API_KEY'),
    geminiModel: currentGeminiModel_(),
    webhookUrl: url
  };
}

function saveSettings(settings) {
  settings = settings || {};
  var goal = cleanNumber_(settings.goalWeight);
  var deficit = cleanNumber_(settings.deficit);
  if (goal !== null && (goal < 50 || goal > 1000)) throw new Error('Goal weight should be between 50 and 1000 lbs.');
  if (deficit === null) deficit = DEFAULT_DEFICIT;
  if (deficit < -1000 || deficit > 1500) throw new Error('Daily deficit should be between -1000 and 1500 kcal.');

  var mode = String(settings.exerciseMode || 'sedentary').toLowerCase();
  if (['sedentary', 'above', 'off'].indexOf(mode) < 0) mode = 'sedentary';
  var pct = cleanNumber_(settings.exercisePct);
  if (pct === null) pct = 100;
  pct = Math.min(100, Math.max(0, Math.round(pct)));

  ensureProfileHeaders_();
  var sheet = getSheet_(SHEETS.PROFILE);
  sheet.getRange('K2:L2').setValues([[goal === null ? '' : goal, Math.round(deficit)]]);
  sheet.getRange('O2:P2').setValues([[mode, pct]]);
  if (settings.plan !== undefined) savePlan_(settings);
  try { calculateTargets(); } catch (e) {}
  return getSettings();
}

// Writes plan, pace, water and step targets (UserProfile Q2:T2). Blank = default.
function savePlan_(settings) {
  var plan = String(settings.plan || '').toLowerCase();
  if (plan && !PLAN_LABELS[plan]) throw new Error('Unknown plan: ' + settings.plan);
  var pace = String(settings.pace || 'moderate').toLowerCase() === 'intense' ? 'intense' : 'moderate';
  var water = cleanNumber_(settings.waterTarget), steps = cleanNumber_(settings.stepTarget);
  var stepMode = String(settings.stepGoalMode || 'fixed').toLowerCase() === 'grow' ? 'grow' : 'fixed';
  var stepMax = cleanNumber_(settings.stepGoalMax);
  if (water !== null && (water < 500 || water > 6000)) throw new Error('Water target should be between 500 and 6000 ml.');
  if (steps !== null && (steps < 1000 || steps > 50000)) throw new Error('Step target should be between 1,000 and 50,000.');
  if (stepMax !== null && (stepMax < 1000 || stepMax > 50000)) throw new Error('Maximum step target should be between 1,000 and 50,000.');
  ensureProfileHeaders_();
  getSheet_(SHEETS.PROFILE).getRange('Q2:T2').setValues([[plan, pace,
    water === null ? '' : Math.round(water), steps === null ? '' : Math.round(steps)]]);
  getSheet_(SHEETS.PROFILE).getRange('U2:V2').setValues([[stepMode, stepMax === null ? '' : Math.round(stepMax)]]);
}

// Calories banked (or overspent) earlier in the week, spread over the days left.
// Days with under 800 kcal logged count as on target, so a forgotten log doesn't "bank".
function weekBudget_(profile, targets, healthMap, calsByIso, iso) {
  var ws = weekStartIso_(iso);
  var floorK = targets.maintenance.floor || 0;
  var banked = 0, bankedDays = 0, todayTarget = 0, days = [];
  for (var k = 0; k < 7; k++) {
    var d = shiftIso_(ws, k);
    var bonus = d <= iso ? exerciseCalories_(profile, healthMap, d).bonus : 0;
    var t = Math.max(floorK, targets.targetCalories + bonus);
    var ate = calsByIso[d] || 0;
    var logged = ate >= MIN_LOGGED_KCAL;
    if (d < iso && logged) { banked += t - ate; bankedDays++; }
    if (d === iso) todayTarget = t;
    days.push({ iso: d, target: Math.round(t), eaten: Math.round(ate), logged: logged });
  }
  var remaining = 7 - Math.round(daysBetween_(isoToDate_(ws), isoToDate_(iso)));
  var perDay = remaining > 0 ? banked / remaining : 0;
  return {
    start: ws,
    banked: Math.round(banked),
    loggedDays: bankedDays,
    remainingDays: remaining,
    perDay: Math.round(perDay),
    todayTarget: Math.round(todayTarget),
    todayWithBank: Math.round(Math.max(floorK, todayTarget + perDay)),
    days: days
  };
}

// =====================================================================
// REPORTS FOR YOUR GP OR PRESCRIBER
// =====================================================================

// Per-day totals: calories, protein, fibre (diary) plus health and water.
function dailyTotals_(logData) {
  var totals = {};
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2] || '') === STEPS_ROW_NAME) continue;
    var iso = toIso_(logData[i][0]);
    if (!iso) continue;
    var o = totals[iso] || (totals[iso] = { c: 0, p: 0, f: 0 });
    o.c += Math.max(0, toNumber_(logData[i][3]));
    o.p += Math.max(0, toNumber_(logData[i][4]));
    o.f += Math.max(0, toNumber_(logData[i][5]));
  }
  return totals;
}

// A CSV of every day: weight, trend, food, steps, activity, sleep and water.
function exportCsv(days) {
  days = Math.min(3650, Math.max(7, Number(days) || 365));
  var today = todayIso_(), fromIso = shiftIso_(today, -(days - 1));
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var weights = {};
  series.forEach(function(w) { weights[w.iso] = w.weight; });
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var totals = dailyTotals_(logData);
  var health = mergeLegacySteps_(readHealthMap_(), logData);
  var water = readWaterMap_();
  var lines = ['Date,Weight (lb),Weight (kg),Trend (lb),Calories,Protein (g),Fibre (g),Steps,Active energy (kcal),Sleep (h),Water (ml)'];
  function v(x, dp) { return x === null || x === undefined || x === '' ? '' : (dp === undefined ? x : Number(x).toFixed(dp)); }
  for (var d = fromIso; d <= today; d = shiftIso_(d, 1)) {
    var t = totals[d], h = health[d] || {}, w = weights[d];
    var tr = trendAt_(daily, idx, d);
    if (!t && !w && !h.steps && !water[d]) continue;
    lines.push([d, v(w, 1), w ? (w / 2.20462).toFixed(1) : '', v(tr, 1),
                t ? Math.round(t.c) : '', t ? Math.round(t.p) : '', t ? Math.round(t.f) : '',
                v(h.steps), v(h.activeEnergy), v(h.sleepHours, 2), v(water[d])].join(','));
  }
  return lines.join('\n');
}

// A PDF summary: weight trend, weekly averages of food, steps and sleep, and
// (only if asked) medication doses. Written to be read by a GP or prescriber.
function createProgressReport(weeks, includeMedication) {
  weeks = Math.min(260, Math.max(4, Number(weeks) || 12));
  var today = todayIso_(), fromIso = shiftIso_(today, -weeks * 7);
  var profile = readProfile_();
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var totals = dailyTotals_(logData);
  var health = mergeLegacySteps_(readHealthMap_(), logData);
  var heightM = (profile.feet * 12 + profile.inches) * 0.0254;
  function bmi(lbs) { return heightM > 0 && lbs ? round1_(lbs / 2.20462 / (heightM * heightM)) : ''; }
  function st(lbs) { if (!lbs) return ''; var s = Math.floor(lbs / 14); return s + ' st ' + round1_(lbs - s * 14) + ' lb'; }
  function wt(lbs) { return lbs ? round1_(lbs / 2.20462) + ' kg (' + st(lbs) + ')' : '–'; }
  function fmt(iso) { return Utilities.formatDate(isoToDate_(iso), tz_(), 'd MMM yyyy'); }
  function esc(x) { return String(x === null || x === undefined ? '' : x).replace(/[&<>"]/g, function(c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function avg(a) { return a.length ? a.reduce(function(x, y) { return x + y; }, 0) / a.length : null; }

  var wNow = daily.length ? daily[daily.length - 1].trend : null;
  var wFrom = trendAt_(daily, idx, fromIso);
  var rows = [];
  for (var ws = weekStartIso_(fromIso); ws <= today; ws = shiftIso_(ws, 7)) {
    var we = shiftIso_(ws, 6), cals = [], pro = [], fib = [], steps = [], sleep = [];
    for (var d = ws; d <= we && d <= today; d = shiftIso_(d, 1)) {
      var t = totals[d];
      if (t && t.c >= MIN_LOGGED_KCAL) { cals.push(t.c); pro.push(t.p); fib.push(t.f); }
      var h = health[d] || {};
      if (h.steps) steps.push(h.steps);
      if (h.sleepHours) sleep.push(h.sleepHours);
    }
    rows.push({ ws: ws, w: averageBetween_(series, ws, we), cals: avg(cals), pro: avg(pro), fib: avg(fib),
                steps: avg(steps), sleep: avg(sleep), logged: cals.length });
  }

  var h = '<html><head><style>body{font-family:Helvetica,Arial,sans-serif;font-size:11px;color:#111;margin:24px}' +
    'h1{font-size:18px;margin:0 0 4px}h2{font-size:13px;margin:18px 0 6px}table{border-collapse:collapse;width:100%}' +
    'th,td{border:1px solid #ccc;padding:4px 6px;text-align:right}th:first-child,td:first-child{text-align:left}' +
    'th{background:#f2f2f2}.muted{color:#666}</style></head><body>';
  h += '<h1>Weight and lifestyle summary</h1>';
  h += '<div class="muted">' + esc(fmt(fromIso)) + ' to ' + esc(fmt(today)) + ' · from the PR Weight and Fitness app (self-recorded)</div>';
  h += '<h2>Weight</h2><table><tr><th></th><th>Weight</th><th>BMI</th></tr>';
  h += '<tr><td>Start of period (trend)</td><td>' + wt(wFrom) + '</td><td>' + bmi(wFrom) + '</td></tr>';
  h += '<tr><td>Now (trend)</td><td>' + wt(wNow) + '</td><td>' + bmi(wNow) + '</td></tr>';
  if (wFrom && wNow) {
    var ch = wNow - wFrom;
    h += '<tr><td>Change</td><td>' + (ch > 0 ? '+' : '') + round1_(ch / 2.20462) + ' kg (' + (ch > 0 ? '+' : '') + round1_(ch) + ' lb, ' +
         (ch > 0 ? '+' : '') + round1_(ch / wFrom * 100) + '%)</td><td></td></tr>';
  }
  h += '</table><div class="muted">Trend weight smooths day-to-day water changes.</div>';
  h += '<h2>Weekly averages</h2><table><tr><th>Week starting</th><th>Avg weight</th><th>Calories</th><th>Protein g</th>' +
       '<th>Fibre g</th><th>Steps</th><th>Sleep h</th><th>Days logged</th></tr>';
  rows.forEach(function(r) {
    h += '<tr><td>' + esc(fmt(r.ws)) + '</td><td>' + (r.w ? round1_(r.w / 2.20462) + ' kg' : '–') + '</td>' +
      '<td>' + (r.cals ? Math.round(r.cals) : '–') + '</td><td>' + (r.pro ? Math.round(r.pro) : '–') + '</td>' +
      '<td>' + (r.fib ? Math.round(r.fib) : '–') + '</td><td>' + (r.steps ? Math.round(r.steps).toLocaleString() : '–') + '</td>' +
      '<td>' + (r.sleep ? r.sleep.toFixed(1) : '–') + '</td><td>' + r.logged + '</td></tr>';
  });
  h += '</table><div class="muted">Food averages only include days with at least ' + MIN_LOGGED_KCAL + ' kcal logged.</div>';

  if (includeMedication) {
    var mj = getMounjaro();
    var doses = mj.doses.filter(function(x) { return x.iso >= fromIso; });
    if (doses.length) {
      h += '<h2>Medication doses recorded</h2><table><tr><th>Date</th><th>Dose (mg)</th><th>Site</th></tr>';
      doses.forEach(function(x) { h += '<tr><td>' + esc(fmt(x.iso)) + '</td><td>' + esc(x.dose) + '</td><td>' + esc(x.site) + '</td></tr>'; });
      h += '</table>';
    }
  }
  h += '<p class="muted">Recorded by the patient in a personal app. Weights from home scales; food logged by the patient. Not a clinical record.</p></body></html>';

  var name = 'Progress report ' + today + '.pdf';
  var blob = HtmlService.createHtmlOutput(h).getAs('application/pdf').setName(name);
  var folders = DriveApp.getFoldersByName('Team PR Fitness Reports');
  var folder = folders.hasNext() ? folders.next() : DriveApp.createFolder('Team PR Fitness Reports');
  var file = folder.createFile(blob);
  return { url: file.getUrl(), name: name };
}

// =====================================================================
// FOOD SEARCH (Open Food Facts, by name), USUAL MEALS, DIARY SEARCH
// =====================================================================

// Products by name, UK first. Each result is an item per 100 g with a serving as the amount.
function searchFoods(query) {
  query = String(query || '').trim().substring(0, 80);
  if (query.length < 2) return [];
  var cache = CacheService.getScriptCache();
  var key = 'offs_' + query.toLowerCase().replace(/\s+/g, ' ').substring(0, 60);
  var cached = cache.get(key);
  if (cached) { try { return JSON.parse(cached); } catch (e) {} }
  var url = 'https://world.openfoodfacts.org/cgi/search.pl?search_terms=' + encodeURIComponent(query) +
    '&search_simple=1&action=process&json=1&page_size=30&tagtype_0=countries&tag_contains_0=contains&tag_0=united-kingdom' +
    '&fields=code,product_name,product_name_en,brands,nutriments,serving_quantity';
  var resp = UrlFetchApp.fetch(url, { muteHttpExceptions: true });
  if (resp.getResponseCode() !== 200) throw new Error('Food search is unavailable right now (HTTP ' + resp.getResponseCode() + ').');
  var data = JSON.parse(resp.getContentText());
  var seen = {}, out = [];
  (data.products || []).forEach(function(p) {
    var n = p.nutriments || {};
    var kcal = cleanNumber_(n['energy-kcal_100g']);
    if (kcal === null && cleanNumber_(n['energy_100g']) !== null) kcal = Math.round(cleanNumber_(n['energy_100g']) / 4.184);
    var name = String(p.product_name_en || p.product_name || '').trim();
    if (kcal === null || !name) return;
    var brand = String(p.brands || '').split(',')[0].trim();
    if (brand && name.toLowerCase().indexOf(brand.toLowerCase()) === -1) name += ' (' + brand + ')';
    var k = name.toLowerCase();
    if (seen[k]) return;
    seen[k] = true;
    var serving = cleanNumber_(p.serving_quantity);
    out.push(makeItem_(name, serving > 0 && serving < 2000 ? Math.round(serving) : 100, 'g',
      { cals: kcal, pro: cleanNumber_(n.proteins_100g) || 0, fib: cleanNumber_(n.fiber_100g) || 0 },
      { source: 'Open Food Facts', barcode: String(p.code || '') }));
  });
  out = out.slice(0, 20);
  try { cache.put(key, JSON.stringify(out), 21600); } catch (e) {}
  return out;
}

// What you usually have for a meal: most-logged entries for that meal in the last 60 days.
function usualFoods(meal, count) {
  meal = MEALS.indexOf(meal) >= 0 ? meal : 'Lunch';
  count = Math.min(10, Math.max(1, Number(count) || 3));
  var data = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var cutoff = shiftIso_(todayIso_(), -60), by = {};
  for (var i = data.length - 1; i >= 1; i--) {
    if (String(data[i][2] || '') === STEPS_ROW_NAME) continue;
    var iso = toIso_(data[i][0]);
    if (!iso || iso < cutoff) continue;
    var e = diaryEntry_(data[i], i + 1);
    if (e.meal !== meal) continue;
    var k = foodKey_(e.name);
    if (!k) continue;
    if (!by[k]) by[k] = { name: e.name, cals: e.cals, pro: e.pro, fib: e.fib, grams: e.grams, n: 0 };
    by[k].n++;
  }
  return Object.keys(by).map(function(k) { return by[k]; })
    .sort(function(a, b) { return b.n - a.n; }).slice(0, count);
}

// Diary entries whose name contains the words, newest first.
function searchDiary(query, limit) {
  var words = String(query || '').toLowerCase().split(/\s+/).filter(function(w) { return w.length > 1; });
  if (!words.length) return [];
  limit = Math.min(200, Math.max(1, Number(limit) || 60));
  var data = getSheet_(SHEETS.DAILY).getDataRange().getValues(), out = [];
  for (var i = data.length - 1; i >= 1 && out.length < limit; i--) {
    if (String(data[i][2] || '') === STEPS_ROW_NAME) continue;
    var name = String(data[i][2] || '').toLowerCase();
    if (!words.every(function(w) { return name.indexOf(w) >= 0; })) continue;
    var e = diaryEntry_(data[i], i + 1);
    out.push({ iso: toIso_(data[i][0]), time: e.time, meal: e.meal, name: e.name, cals: e.cals, pro: e.pro, fib: e.fib, grams: e.grams });
  }
  out.sort(function(a, b) { return (b.iso + b.time).localeCompare(a.iso + a.time); });
  return out;
}

// Logs food described in words (Siri, the watch). Returns what was saved.
function logFoodText(text, meal, dateString) {
  var r = analyzeFoodText(text);
  var items = (r && r.items) || [];
  if (!items.length) throw new Error((r && r.notes) || "I couldn't work out any food from that.");
  var rows = items.map(function(it) {
    var b = it.unit === 'portion' ? 1 : 100;
    var o = { name: it.name, cals: Math.round(it.per.cals * it.qty / b), pro: round1_(it.per.pro * it.qty / b), fib: round1_(it.per.fib * it.qty / b) };
    if (it.unit === 'g') o.grams = Math.round(it.qty);
    return o;
  });
  var m = MEALS.indexOf(meal) >= 0 ? meal : mealFromTime_(Utilities.formatDate(new Date(), tz_(), 'HH:mm'));
  saveFoodItems(rows, dateString, m);
  return { meal: m, items: rows, cals: rows.reduce(function(t, x) { return t + x.cals; }, 0) };
}

// UK alcohol units this week, from drinks logged with "(2.3 units)" in the name.
function alcoholUnits_(logData, startIso, endIso) {
  var units = 0;
  for (var i = 1; i < logData.length; i++) {
    var iso = toIso_(logData[i][0]);
    if (!iso || iso < startIso || iso > endIso) continue;
    var m = String(logData[i][2] || '').match(/\((\d+(?:\.\d+)?)\s*units?\)/i);
    if (m) units += Number(m[1]);
  }
  return { units: round1_(units), weekStart: startIso, guideline: 14 };
}

// =====================================================================
// FREEZER (batch-cooked portions)
// =====================================================================

var FREEZER_HEADERS = ['Name', 'Portions', 'Calories', 'Protein', 'Fibre', 'Added'];

function getFreezer() {
  var sheet = getOrCreateSheet_(SHEETS.FREEZER, FREEZER_HEADERS);
  var data = sheet.getDataRange().getValues(), out = [];
  for (var i = 1; i < data.length; i++) {
    var n = toNumber_(data[i][1]);
    if (!data[i][0] || n <= 0) continue;
    out.push({ row: i + 1, name: String(data[i][0]), portions: n, cals: toNumber_(data[i][2]), pro: toNumber_(data[i][3]),
               fib: toNumber_(data[i][4]), added: toIso_(data[i][5]) });
  }
  return out.sort(function(a, b) { return String(a.added).localeCompare(String(b.added)); });
}

function addToFreezer(name, portions, cals, pro, fib) {
  name = String(name || '').trim().substring(0, 100);
  portions = Math.round(Number(portions) || 0);
  if (!name || portions < 1 || portions > 50) throw new Error('Give a name and between 1 and 50 portions.');
  var sheet = getOrCreateSheet_(SHEETS.FREEZER, FREEZER_HEADERS);
  sheet.appendRow([name, portions, Math.round(Number(cals) || 0), round1_(Number(pro) || 0), round1_(Number(fib) || 0), isoToDate_(todayIso_())]);
  return getFreezer();
}

// Takes one portion out (logging it to the meal) or just removes portions.
function useFromFreezer(rowNumber, meal, dateString, logIt) {
  var sheet = getOrCreateSheet_(SHEETS.FREEZER, FREEZER_HEADERS);
  var r = Number(rowNumber);
  if (!(r >= 2 && r <= sheet.getLastRow())) throw new Error('That freezer item has gone.');
  var v = sheet.getRange(r, 1, 1, 5).getValues()[0];
  var left = toNumber_(v[1]) - 1;
  if (logIt !== false) {
    saveFoodItems([{ name: String(v[0]), cals: toNumber_(v[2]), pro: toNumber_(v[3]), fib: toNumber_(v[4]) }], dateString,
      MEALS.indexOf(meal) >= 0 ? meal : 'Dinner');
  }
  if (left <= 0) sheet.deleteRow(r); else sheet.getRange(r, 2).setValue(left);
  return getFreezer();
}

function removeFromFreezer(rowNumber) {
  var sheet = getOrCreateSheet_(SHEETS.FREEZER, FREEZER_HEADERS);
  var r = Number(rowNumber);
  if (r >= 2 && r <= sheet.getLastRow()) sheet.deleteRow(r);
  return getFreezer();
}

// =====================================================================
// WHY DID MY WEIGHT JUMP?
// =====================================================================

var SALTY_WORDS = ['curry', 'pizza', 'chinese', 'chips', 'kebab', 'takeaway', 'burger', 'crisps', 'bacon', 'ham', 'sausage',
                   'soy', 'ramen', 'noodle', 'fried', 'indian', 'thai', 'mcdonald', 'kfc', 'nando', 'pie', 'gravy', 'cheese'];

function explainWeight(dateString) {
  var iso = inputIso_(dateString);
  var profile = readProfile_();
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var w = null, prev = null;
  for (var i = series.length - 1; i >= 0; i--) {
    if (series[i].iso === iso) w = series[i];
    else if (series[i].iso < iso) { prev = series[i]; break; }
  }
  if (!w) return { jump: 0, reasons: [], note: 'No weigh-in on this day.' };
  var trend = trendAt_(daily, idx, shiftIso_(iso, -1));
  var vsTrend = trend !== null ? round1_(w.weight - trend) : null;
  var vsLast = prev ? round1_(w.weight - prev.weight) : null;

  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var targets = computeTargets_(profile, daily, calsByIso, healthMap);
  var water = readWaterMap_();
  var workouts = readWorkouts_();
  var reasons = [];
  var y = shiftIso_(iso, -1);

  var yCals = calsByIso[y] || 0;
  if (targets && yCals >= MIN_LOGGED_KCAL) {
    var yTarget = Math.max(targets.maintenance.floor || 0, targets.targetCalories + exerciseCalories_(profile, healthMap, y).bonus);
    if (yCals > yTarget + 300) reasons.push({ icon: 'fork.knife', title: 'A bigger day yesterday',
      detail: Math.round(yCals) + ' kcal, ' + Math.round(yCals - yTarget) + ' over. More food means more food and water in your body overnight; most of it passes in 1–3 days.' });
  }
  var salty = [], late = null, units = 0;
  for (var r = 1; r < logData.length; r++) {
    if (toIso_(logData[r][0]) !== y) continue;
    var name = String(logData[r][2] || '').toLowerCase();
    SALTY_WORDS.forEach(function(wd) { if (name.indexOf(wd) >= 0 && salty.indexOf(wd) < 0) salty.push(wd); });
    var t = timeToString_(logData[r][1]);
    if (t >= '21:00' && (!late || t > late)) late = t;
    var u = String(logData[r][2] || '').match(/\((\d+(?:\.\d+)?)\s*units?\)/i);
    if (u) units += Number(u[1]);
  }
  if (salty.length) reasons.push({ icon: 'takeoutbag.and.cup.and.straw', title: 'Salty food',
    detail: 'Yesterday included ' + salty.slice(0, 3).join(', ') + '. Salt makes the body hold extra water for a day or two.' });
  if (late) reasons.push({ icon: 'moon', title: 'Eating late', detail: 'Food logged at ' + late + ' is still being digested when you weigh in.' });
  if (units >= 3) reasons.push({ icon: 'wineglass', title: 'Alcohol', detail: round1_(units) + ' units yesterday. Alcohol upsets the body\'s water balance and often comes with salty food.' });
  var h = healthMap[iso] || {};
  if (h.sleepHours && h.sleepHours < 6) reasons.push({ icon: 'bed.double', title: 'Short sleep', detail: Fmt_hm_(h.sleepHours) + ' last night. Poor sleep raises stress hormones that hold water.' });
  var wt = waterTargetForProfile_(profile, w.weight);
  if (water[y] !== undefined && water[y] < wt * 0.6) reasons.push({ icon: 'drop', title: 'Less water than usual', detail: 'Only ' + water[y] + ' ml logged yesterday. The body holds on to water when you drink less.' });
  var hard = workouts.filter(function(x) { return x.iso === y || x.iso === shiftIso_(iso, -2); });
  if (hard.length) reasons.push({ icon: 'dumbbell', title: 'A workout', detail: hard[0].type + ' on ' + hard[0].iso + '. Muscles hold extra water while they repair, often for 2–3 days.' });
  if (!reasons.length) reasons.push({ icon: 'questionmark.circle', title: 'Normal day-to-day change',
    detail: 'Nothing stands out. Weight moves 1–4 lb a day with water, the toilet and timing.' });
  return {
    iso: iso, weight: w.weight, vsTrend: vsTrend, vsLast: vsLast, reasons: reasons,
    note: 'Fat can\'t change by more than a fraction of a pound in a day, so a jump like this is water. Your trend weight smooths it out.'
  };
}

// =====================================================================
// WHAT AFFECTS YOUR WEIGHT
// Compares the morning weigh-in against the trend (which strips out fat change, so
// what's left is mostly water and food in the gut) after days with and without each
// habit. Only shows a factor with enough mornings on both sides.
// =====================================================================

function weightFactors() {
  var profile = readProfile_();
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var targets = computeTargets_(profile, daily, calsByIso, healthMap);
  var water = readWaterMap_(), workouts = readWorkouts_();
  var fromIso = shiftIso_(todayIso_(), -365);

  // What happened on each day, from the food log.
  var food = {};
  for (var r = 1; r < logData.length; r++) {
    var d = toIso_(logData[r][0]);
    if (!d || d < shiftIso_(fromIso, -2)) continue;
    var f = food[d] || (food[d] = { salty: false, late: false, units: 0 });
    var name = String(logData[r][2] || '').toLowerCase();
    if (name === STEPS_ROW_NAME.toLowerCase()) continue;
    SALTY_WORDS.forEach(function(wd) { if (name.indexOf(wd) >= 0) f.salty = true; });
    if (timeToString_(logData[r][1]) >= '21:00') f.late = true;
    var u = String(logData[r][2] || '').match(/\((\d+(?:\.\d+)?)\s*units?\)/i);
    if (u) f.units += Number(u[1]);
  }
  var workoutDays = {};
  workouts.forEach(function(w) { workoutDays[w.iso] = true; });

  // Each factor: a test for the day before a weigh-in that says yes (true), no (false) or unknown (null).
  var factors = [
    { key: 'sleep', icon: 'bed.double', title: 'Short sleep', yes: 'nights under 6 hours', no: 'nights of 7 hours or more',
      test: function(iso, y) { var h = healthMap[iso] || {}; if (!h.sleepHours) return null; return h.sleepHours < 6 ? true : (h.sleepHours >= 7 ? false : null); } },
    { key: 'steps', icon: 'figure.walk', title: 'Fewer steps', yes: 'days under 5,000 steps', no: 'days over 8,000 steps',
      test: function(iso, y) { var h = healthMap[y] || {}; if (!h.steps) return null; return h.steps < 5000 ? true : (h.steps > 8000 ? false : null); } },
    { key: 'alcohol', icon: 'wineglass', title: 'Alcohol', yes: 'days with 3 or more units', no: 'days with none',
      test: function(iso, y) { var f = food[y]; if (!f || (calsByIso[y] || 0) < MIN_LOGGED_KCAL) return null; return f.units >= 3 ? true : (f.units === 0 ? false : null); } },
    { key: 'salty', icon: 'takeoutbag.and.cup.and.straw', title: 'Salty food', yes: 'days with salty food', no: 'days without',
      test: function(iso, y) { var f = food[y]; if (!f || (calsByIso[y] || 0) < MIN_LOGGED_KCAL) return null; return f.salty; } },
    { key: 'late', icon: 'moon', title: 'Eating late', yes: 'days with food after 9pm', no: 'days without',
      test: function(iso, y) { var f = food[y]; if (!f || (calsByIso[y] || 0) < MIN_LOGGED_KCAL) return null; return f.late; } },
    { key: 'big', icon: 'fork.knife', title: 'Bigger days', yes: 'days over 300 kcal above target', no: 'days at or under target',
      test: function(iso, y) {
        var c = calsByIso[y] || 0; if (!targets || c < MIN_LOGGED_KCAL) return null;
        var t = Math.max(targets.maintenance.floor || 0, targets.targetCalories + exerciseCalories_(profile, healthMap, y).bonus);
        return c > t + 300 ? true : (c <= t ? false : null); } },
    { key: 'water', icon: 'drop', title: 'Less water', yes: 'days under 60% of your water target', no: 'days at your target',
      test: function(iso, y) {
        if (water[y] === undefined) return null; var t = waterTargetForProfile_(profile, series.length ? series[series.length - 1].weight : 200);
        return water[y] < t * 0.6 ? true : (water[y] >= t ? false : null); } },
    { key: 'workout', icon: 'dumbbell', title: 'A workout', yes: 'the 2 days after a workout', no: 'other days',
      test: function(iso, y) { if (!workouts.length) return null; return !!(workoutDays[y] || workoutDays[shiftIso_(iso, -2)]); } }
  ];
  factors.forEach(function(f) { f.y = []; f.n = []; });

  var mornings = 0;
  series.forEach(function(s) {
    if (s.iso < fromIso) return;
    var trend = trendAt_(daily, idx, shiftIso_(s.iso, -1));
    if (trend === null) return;
    var resid = s.weight - trend;
    if (Math.abs(resid) > 8) return; // a misread or a long gap
    mornings++;
    var y = shiftIso_(s.iso, -1);
    factors.forEach(function(f) {
      var t = f.test(s.iso, y);
      if (t === true) f.y.push(resid); else if (t === false) f.n.push(resid);
    });
  });

  function mean(a) { return a.reduce(function(x, v) { return x + v; }, 0) / a.length; }
  var MIN = 4, out = [], notEnough = [];
  factors.forEach(function(f) {
    if (f.y.length < MIN || f.n.length < MIN) { notEnough.push(f.title); return; }
    var diff = mean(f.y) - mean(f.n);
    out.push({
      key: f.key, icon: f.icon, title: f.title, diff: round1_(diff), withCount: f.y.length, withoutCount: f.n.length,
      detail: (Math.abs(diff) < 0.2
        ? 'Little difference: about the same the morning after ' + f.yes + ' as after ' + f.no + '.'
        : 'On average ' + round1_(Math.abs(diff)) + ' lb ' + (diff > 0 ? 'higher' : 'lower') + ' the morning after ' + f.yes +
          ' (' + f.y.length + ' times) than after ' + f.no + ' (' + f.n.length + ').')
    });
  });
  out.sort(function(a, b) { return Math.abs(b.diff) - Math.abs(a.diff); });
  return {
    mornings: mornings, factors: out, notEnough: notEnough,
    note: 'Each morning is compared with your trend weight, so fat loss is taken out and what\'s left is mostly water and food still being digested. ' +
      'These are patterns in your own data, not proof that one thing causes another, and they get more reliable the more you log.'
  };
}

function Fmt_hm_(h) { var m = Math.round(h * 60); return Math.floor(m / 60) + 'h ' + ('0' + (m % 60)).slice(-2) + 'm'; }
function waterTargetForProfile_(profile, lbs) { return waterTarget_(profile, lbs); }

// =====================================================================
// WEEKLY REVIEW (AI) AND PLATEAU CHECK
// =====================================================================

// Figures for one Monday-Sunday week (or the week so far).
function weekStats_(ws, endIso) {
  var profile = readProfile_();
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var calsByIso = caloriesByIso_(logData);
  var healthMap = mergeLegacySteps_(readHealthMap_(), logData);
  var targets = computeTargets_(profile, daily, calsByIso, healthMap);
  var totals = dailyTotals_(logData), water = readWaterMap_(), workouts = readWorkouts_();
  var days = [], logged = 0, onTarget = 0, kc = [], pr = [], fb = [], st = [], sl = [], wa = [], wk = [], we = [], wd = [];
  for (var d = ws; d <= endIso; d = shiftIso_(d, 1)) {
    var t = totals[d] || { c: 0, p: 0, f: 0 };
    var isLogged = t.c >= MIN_LOGGED_KCAL;
    var tgt = targets ? Math.max(targets.maintenance.floor || 0, targets.targetCalories + exerciseCalories_(profile, healthMap, d).bonus) : null;
    var h = healthMap[d] || {};
    if (isLogged) {
      logged++; kc.push(t.c); pr.push(t.p); fb.push(t.f);
      if (tgt && t.c <= tgt + 50) onTarget++;
      var dow = isoToDate_(d).getDay();
      (dow === 0 || dow === 6 ? we : wd).push(t.c);
    }
    if (h.steps) st.push(h.steps);
    if (h.sleepHours) sl.push(h.sleepHours);
    if (water[d]) wa.push(water[d]);
    days.push({ iso: d, cals: Math.round(t.c), target: tgt ? Math.round(tgt) : null, logged: isLogged });
  }
  workouts.forEach(function(x) { if (x.iso >= ws && x.iso <= endIso) wk.push(x); });
  function avg(a) { return a.length ? a.reduce(function(x, y) { return x + y; }, 0) / a.length : null; }
  var tStart = trendAt_(daily, idx, shiftIso_(ws, -1)), tEnd = trendAt_(daily, idx, endIso);
  return {
    start: ws, end: endIso, days: days, loggedDays: logged, onTargetDays: onTarget,
    avgCals: avg(kc) ? Math.round(avg(kc)) : null, avgTarget: targets ? Math.round(targets.targetCalories) : null,
    avgProtein: avg(pr) ? Math.round(avg(pr)) : null, proteinTarget: targets ? targets.targetProtein : null,
    avgFibre: avg(fb) ? Math.round(avg(fb)) : null, fibreTarget: targets ? targets.targetFiber : null,
    avgSteps: avg(st) ? Math.round(avg(st)) : null, stepTarget: stepTarget_(profile),
    avgSleep: avg(sl) ? round1_(avg(sl)) : null, avgWater: avg(wa) ? Math.round(avg(wa)) : null,
    workouts: wk.length, weekendAvg: avg(we) ? Math.round(avg(we)) : null, weekdayAvg: avg(wd) ? Math.round(avg(wd)) : null,
    trendStart: tStart !== null ? round1_(tStart) : null, trendEnd: tEnd !== null ? round1_(tEnd) : null, trendChange: tStart !== null && tEnd !== null ? round1_(tEnd - tStart) : null,
    plan: targets ? targets.plan.label : ''
  };
}

var REVIEW_SYSTEM_PROMPT = [
  'You are a friendly, practical UK weight-loss coach writing a short weekly review for one person, using only their figures.',
  'Write in plain British English, second person, no headings, no tables, under 170 words.',
  'Start with one sentence on how the week went overall, naming the trend weight change in lb.',
  'Then give exactly three specific, doable suggestions for next week as a numbered list, each tied to a figure from their week',
  '(e.g. weekend calories, protein short of target, low steps, short sleep, few days logged).',
  'Be encouraging but honest. No banned foods. Do not give medical advice or mention medication.'
].join(' ');

// which: 'last' (the previous full week) or 'this' (Monday to today). Cached per week.
function weeklyReview(which, force) {
  var today = todayIso_();
  var thisWs = weekStartIso_(today);
  var ws = which === 'this' ? thisWs : shiftIso_(thisWs, -7);
  var end = which === 'this' ? today : shiftIso_(ws, 6);
  var stats = weekStats_(ws, end);
  var props = PropertiesService.getScriptProperties();
  var key = 'review_' + ws + (which === 'this' ? '_' + today : '');
  if (!force) {
    var saved = props.getProperty(key);
    if (saved) { try { var o = JSON.parse(saved); o.stats = stats; o.cached = true; return o; } catch (e) {} }
  }
  if (stats.loggedDays === 0 && stats.trendChange === null) {
    return { start: ws, end: end, stats: stats, text: 'Nothing logged that week, so there is nothing to review yet.', cached: false };
  }
  var lines = [
    'Week ' + ws + ' to ' + end + (stats.plan ? ' (plan: ' + stats.plan + ')' : '') + '.',
    'Trend weight: ' + (stats.trendStart !== null ? stats.trendStart + ' lb to ' + stats.trendEnd + ' lb (change ' + stats.trendChange + ' lb)' : 'not enough weigh-ins') + '.',
    'Days with food logged: ' + stats.loggedDays + ' of ' + stats.days.length + '; on calorie target: ' + stats.onTargetDays + '.',
    'Average calories (logged days): ' + stats.avgCals + ' vs target about ' + stats.avgTarget + '.',
    'Weekday average ' + stats.weekdayAvg + ', weekend average ' + stats.weekendAvg + '.',
    'Protein average ' + stats.avgProtein + ' g vs target ' + stats.proteinTarget + ' g. Fibre ' + stats.avgFibre + ' g vs ' + stats.fibreTarget + ' g.',
    'Steps average ' + stats.avgSteps + ' vs target ' + stats.stepTarget + '. Sleep average ' + stats.avgSleep + ' h. Water average ' + stats.avgWater + ' ml.',
    'Workouts: ' + stats.workouts + '.',
    'Daily calories: ' + stats.days.map(function(x) { return x.iso.slice(5) + ' ' + (x.logged ? x.cals : 'not logged'); }).join(', ') + '.'
  ];
  var text = geminiGenerate_(null, { text: true, system: REVIEW_SYSTEM_PROMPT, temperature: 0.5,
    contents: [{ role: 'user', parts: [{ text: lines.join('\n') }] }] });
  var out = { start: ws, end: end, text: String(text || '').trim(), generated: new Date().toISOString() };
  try { props.setProperty(key, JSON.stringify(out)); } catch (e) {}
  out.stats = stats;
  out.cached = false;
  return out;
}

// Has the trend stalled for three weeks? If so, what in your own data might explain it.
function plateauCheck() {
  var profile = readProfile_();
  var today = todayIso_();
  var series = readWeightSeries_(), daily = computeTrend_(series), idx = trendIndex_(daily);
  var plan = planOf_(profile);
  var now = daily.length ? daily[daily.length - 1].trend : null;
  var then = trendAt_(daily, idx, shiftIso_(today, -21));
  if (now === null || then === null) return { flat: false, enough: false, findings: [] };
  var change = round1_(now - then);
  var losing = plan.key !== 'maintain' && (plan.deficit || 0) > 0;
  var flat = losing && change > -0.5;
  var a = periodStats_(shiftIso_(today, -20), today), b = periodStats_(shiftIso_(today, -41), shiftIso_(today, -21));
  var f = [];
  function add(icon, title, detail) { f.push({ icon: icon, title: title, detail: detail }); }
  if (a.logged < 15) add('list.bullet', 'Gaps in logging', 'Food logged on ' + a.logged + ' of the last 21 days. Unlogged days are often the bigger ones, so the real average is probably higher than it looks.');
  if (a.avgCals !== null && b.avgCals !== null && a.avgCals - b.avgCals > 120) add('chart.line.uptrend.xyaxis', 'Eating a little more', 'Logged days average ' + a.avgCals + ' kcal, up ' + (a.avgCals - b.avgCals) + ' on the three weeks before. Portions creep up; weighing a few foods again helps.');
  if (a.weekend !== null && a.weekday !== null && a.weekend - a.weekday > 350) add('calendar', 'Weekends', 'Weekends average ' + a.weekend + ' kcal against ' + a.weekday + ' on weekdays. Two big days can cancel most of a week\'s deficit.');
  if (a.avgSteps !== null && b.avgSteps !== null && a.avgSteps < b.avgSteps * 0.85) add('figure.walk', 'Fewer steps', 'Averaging ' + a.avgSteps.toLocaleString() + ' steps, down from ' + b.avgSteps.toLocaleString() + '. That can be 100–200 kcal a day less burned.');
  if (a.avgSleep !== null && a.avgSleep < 6.5) add('bed.double', 'Short sleep', 'Averaging ' + Fmt_hm_(a.avgSleep) + '. Short sleep raises appetite and water retention.');
  var t = computeTargets_(profile, daily, caloriesByIso_(getSheet_(SHEETS.DAILY).getDataRange().getValues()), readHealthMap_());
  if (t && t.maintenance.maintenance && a.avgCals !== null && a.avgCals > t.maintenance.maintenance - 150)
    add('equal.circle', 'Close to maintenance', 'Your logged average (' + a.avgCals + ') is near your estimated maintenance (' + t.maintenance.maintenance + '). As weight drops, maintenance drops too.');
  if (a.workouts > b.workouts + 2) add('dumbbell', 'More training', a.workouts + ' workouts in the last three weeks, up from ' + b.workouts + '. New or harder training makes muscles hold water for a while, hiding fat loss.');
  if (!f.length) add('hourglass', 'Nothing obvious', 'Your figures look steady. Stalls of 2–4 weeks happen; keep going and check again in a week.');
  return { flat: flat, enough: true, change: change, plan: plan.label, findings: f };
}

function periodStats_(fromIso, toIso) {
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var totals = dailyTotals_(logData), health = mergeLegacySteps_(readHealthMap_(), logData), workouts = readWorkouts_();
  var kc = [], st = [], sl = [], we = [], wd = [];
  for (var d = fromIso; d <= toIso; d = shiftIso_(d, 1)) {
    var t = totals[d];
    if (t && t.c >= MIN_LOGGED_KCAL) { kc.push(t.c); var dow = isoToDate_(d).getDay(); (dow === 0 || dow === 6 ? we : wd).push(t.c); }
    var h = health[d] || {};
    if (h.steps) st.push(h.steps);
    if (h.sleepHours) sl.push(h.sleepHours);
  }
  function avg(a) { return a.length ? Math.round(a.reduce(function(x, y) { return x + y; }, 0) / a.length) : null; }
  function avgf(a) { return a.length ? a.reduce(function(x, y) { return x + y; }, 0) / a.length : null; }
  return { logged: kc.length, avgCals: avg(kc), weekend: avg(we), weekday: avg(wd), avgSteps: avg(st), avgSleep: avgf(sl),
           workouts: workouts.filter(function(x) { return x.iso >= fromIso && x.iso <= toIso; }).length };
}

// =====================================================================
// MEDICATION PATTERNS (appetite by day since injection; foods before side effects)
// =====================================================================

function mjPatterns() {
  var mj = getMounjaro();
  var doses = (mj.doses || []).map(function(d) { return d.iso; }).sort();
  if (!doses.length) return { byDay: [], foods: [], doses: 0 };
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var totals = dailyTotals_(logData);
  var byDay = [];
  for (var k = 0; k < 7; k++) byDay.push({ day: k, cals: [], pro: [] });
  Object.keys(totals).forEach(function(iso) {
    var t = totals[iso];
    if (t.c < MIN_LOGGED_KCAL) return;
    var last = null;
    for (var i = doses.length - 1; i >= 0; i--) if (doses[i] <= iso) { last = doses[i]; break; }
    if (!last) return;
    var n = Math.round(daysBetween_(isoToDate_(last), isoToDate_(iso)));
    if (n >= 0 && n < 7) { byDay[n].cals.push(t.c); byDay[n].pro.push(t.p); }
  });
  function avg(a) { return a.length ? Math.round(a.reduce(function(x, y) { return x + y; }, 0) / a.length) : null; }
  var days = byDay.map(function(b) { return { day: b.day, cals: avg(b.cals), pro: avg(b.pro), n: b.cals.length }; });

  // Foods eaten the day of / before a side effect, compared with how often they're eaten at all.
  var foodsByIso = {}, allCount = {}, totalDays = 0;
  for (var r = 1; r < logData.length; r++) {
    if (String(logData[r][2] || '') === STEPS_ROW_NAME) continue;
    var iso2 = toIso_(logData[r][0]);
    if (!iso2) continue;
    var key = foodKey_(diaryEntry_(logData[r], r + 1).name);
    if (!key) continue;
    (foodsByIso[iso2] = foodsByIso[iso2] || {})[key] = diaryEntry_(logData[r], r + 1).name;
  }
  Object.keys(foodsByIso).forEach(function(iso3) {
    totalDays++;
    Object.keys(foodsByIso[iso3]).forEach(function(k2) { allCount[k2] = (allCount[k2] || 0) + 1; });
  });
  var seDays = {};
  (mj.sideEffects || []).forEach(function(e) {
    if (/injection site/i.test(e.symptom)) return;
    [e.iso, shiftIso_(e.iso, -1)].forEach(function(d) { seDays[d] = seDays[d] || []; seDays[d].push(e.symptom); });
  });
  var hit = {}, names = {}, symptoms = {};
  Object.keys(seDays).forEach(function(d) {
    var f = foodsByIso[d] || {};
    Object.keys(f).forEach(function(k3) {
      hit[k3] = (hit[k3] || 0) + 1; names[k3] = f[k3];
      symptoms[k3] = symptoms[k3] || {};
      seDays[d].forEach(function(s) { symptoms[k3][s] = (symptoms[k3][s] || 0) + 1; });
    });
  });
  var seDayCount = Object.keys(seDays).length;
  var foods = Object.keys(hit).filter(function(k4) { return hit[k4] >= 2; }).map(function(k4) {
    var base = totalDays ? allCount[k4] / totalDays : 0;
    var rate = seDayCount ? hit[k4] / seDayCount : 0;
    var top = Object.keys(symptoms[k4]).sort(function(a, b) { return symptoms[k4][b] - symptoms[k4][a]; })[0];
    return { food: names[k4], times: hit[k4], lift: base > 0 ? round1_(rate / base) : null, symptom: top };
  }).filter(function(x) { return x.lift === null || x.lift >= 1.5; })
    .sort(function(a, b) { return (b.lift || 0) - (a.lift || 0); }).slice(0, 8);
  return { byDay: days, foods: foods, doses: doses.length, sideEffectDays: seDayCount };
}

// =====================================================================
// WATER
// =====================================================================

function readWaterMap_() {
  var sheet = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(SHEETS.WATER);
  var map = {};
  if (!sheet || sheet.getLastRow() < 2) return map;
  var data = sheet.getDataRange().getValues();
  for (var i = 1; i < data.length; i++) {
    var iso = toIso_(data[i][0]);
    if (iso) map[iso] = toNumber_(data[i][1]);
  }
  return map;
}

// Adds (or with a negative amount, takes away) water for a day. Returns the day's total.
function addWater(ml, dateString) {
  var iso = inputIso_(dateString);
  var add = cleanNumber_(ml);
  if (add === null || Math.abs(add) > 5000) throw new Error('Water amount should be up to 5000 ml.');
  var sheet = getOrCreateSheet_(SHEETS.WATER, ['Date', 'Ml', 'Updated']);
  var data = sheet.getDataRange().getValues();
  var row = -1, cur = 0;
  for (var i = data.length - 1; i >= 1; i--) {
    if (toIso_(data[i][0]) === iso) { row = i + 1; cur = toNumber_(data[i][1]); break; }
  }
  var total = Math.max(0, Math.min(10000, Math.round(cur + add)));
  if (row === -1) {
    sheet.appendRow([isoToDate_(iso), total, new Date()]);
    sheet.getRange(sheet.getLastRow(), 1).setNumberFormat('dd/mm/yyyy');
  } else {
    sheet.getRange(row, 2, 1, 2).setValues([[total, new Date()]]);
  }
  return { iso: iso, ml: total };
}

// =====================================================================
// ACHIEVEMENTS: daily goals, streaks and badges (Progress tab)
// =====================================================================

function achievements_(profile, series, daily, logData, calsByIso, healthMap, today) {
  var t = computeTargets_(profile, daily, calsByIso, healthMap);
  var water = readWaterMap_();
  var workouts = readWorkouts_();
  var workoutSet = {}, weighSet = {};
  workouts.forEach(function(w) { workoutSet[w.iso] = true; });
  series.forEach(function(s) { weighSet[s.iso] = true; });

  var totals = {};
  for (var i = 1; i < logData.length; i++) {
    if (String(logData[i][2] || '') === STEPS_ROW_NAME) continue;
    var iso = toIso_(logData[i][0]);
    if (!iso) continue;
    var o = totals[iso] || (totals[iso] = { c: 0, p: 0, f: 0 });
    o.c += Math.max(0, toNumber_(logData[i][3]));
    o.p += Math.max(0, toNumber_(logData[i][4]));
    o.f += Math.max(0, toNumber_(logData[i][5]));
  }

  var stepGoal = stepTarget_(profile);
  var waterGoal = waterTarget_(profile, t ? t.basisWeight : null);
  var KEYS = ['calories', 'protein', 'fibre', 'steps', 'water', 'workout'];
  var sets = {};
  KEYS.forEach(function(k) { sets[k] = {}; });
  var days = [];
  for (var d = 89; d >= 0; d--) {
    var iso2 = shiftIso_(today, -d);
    var tot = totals[iso2] || { c: 0, p: 0, f: 0 };
    var logged = tot.c >= MIN_LOGGED_KCAL;
    var h = healthMap[iso2] || {};
    var hit = { iso: iso2, logged: logged, calories: false, protein: false, fibre: false,
                steps: h.steps !== null && h.steps !== undefined && h.steps >= stepGoal,
                water: (water[iso2] || 0) >= waterGoal,
                workout: !!workoutSet[iso2], weighIn: !!weighSet[iso2] };
    if (t && logged) {
      var ex = exerciseCalories_(profile, healthMap, iso2);
      var dayTarget = Math.max(t.maintenance.floor || 0, t.targetCalories + ex.bonus);
      hit.calories = tot.c <= dayTarget + 50 && (t.plan.key !== 'glp1' || tot.c >= (t.maintenance.floor || 0));
      hit.protein = tot.p >= t.targetProtein * 0.9;
      hit.fibre = tot.f >= t.targetFiber * 0.9;
    }
    KEYS.forEach(function(k) { if (hit[k]) sets[k][iso2] = true; });
    days.push(hit);
  }
  var week = days.slice(-7);
  var streaks = {};
  KEYS.forEach(function(k) { streaks[k] = streaks_(sets[k], today); });
  var weekScore = 0;
  week.forEach(function(w) { KEYS.forEach(function(k) { if (w[k]) weekScore++; }); });

  // Badges
  var foodSet = {};
  Object.keys(calsByIso).forEach(function(iso3) { if (calsByIso[iso3] >= MIN_LOGGED_KCAL) foodSet[iso3] = true; });
  var foodBest = streaks_(foodSet, today).best, weighBest = streaks_(weighSet, today).best;
  var maxSteps = 0;
  Object.keys(healthMap).forEach(function(k) { var s = healthMap[k].steps; if (s > maxSteps) maxSteps = s; });
  var start = null, current = daily.length ? daily[daily.length - 1].trend : null;
  var firstIso = null;
  series.forEach(function(s) { if (firstIso === null || s.iso < firstIso) { firstIso = s.iso; start = s.weight; } });
  if (!start) start = profile.startWeight;
  var lost = start && current ? start - current : 0;
  var waterDays = Object.keys(water).filter(function(k) { return water[k] >= waterGoal; }).length;

  function b(id, icon, title, detail, earned) { return { id: id, icon: icon, title: title, detail: detail, earned: !!earned }; }
  var badges = [
    b('first-weigh', '⚖️', 'First weigh-in', 'Log your first weight', series.length > 0),
    b('weigh-7', '📅', 'Week of weigh-ins', 'Weigh in 7 days running', weighBest >= 7),
    b('log-7', '📝', 'Logging habit', 'Log your food 7 days running', foodBest >= 7),
    b('log-30', '🗓️', 'Month of logging', 'Log your food 30 days running', foodBest >= 30),
    b('log-100', '💯', 'Logging legend', 'Log your food 100 days running', foodBest >= 100),
    b('cal-7', '🎯', 'On target week', 'Hit your calorie target 7 days running', streaks.calories.best >= 7),
    b('protein-7', '💪', 'Protein pro', 'Hit protein 7 days running', streaks.protein.best >= 7),
    b('fibre-7', '🥦', 'Fibre fan', 'Hit fibre 7 days running', streaks.fibre.best >= 7),
    b('steps-10k', '👟', '10k day', 'Walk 10,000 steps in a day', maxSteps >= 10000),
    b('steps-7', '🚶', 'Step streak', 'Hit your step target 7 days running', streaks.steps.best >= 7),
    b('water-7', '💧', 'Hydrated', 'Hit your water target 7 days running', streaks.water.best >= 7),
    b('water-30', '🌊', 'Water habit', 'Hit your water target on 30 days', waterDays >= 30),
    b('workouts-10', '🏋️', '10 workouts', 'Log 10 workouts', workouts.length >= 10),
    b('workouts-50', '🏆', '50 workouts', 'Log 50 workouts', workouts.length >= 50),
    b('lost-5', '⭐', 'First 5 lb', 'Trend weight down 5 lb', lost >= 5),
    b('lost-14', '🪨', 'A stone down', 'Trend weight down 14 lb', lost >= 14),
    b('lost-28', '🔥', 'Two stone down', 'Trend weight down 28 lb', lost >= 28),
    b('lost-42', '🚀', 'Three stone down', 'Trend weight down 42 lb', lost >= 42),
    b('goal', '🥇', 'Goal reached', 'Reach your goal weight', profile.goalWeight && current !== null && current <= profile.goalWeight + 0.5)
  ];

  return {
    week: week,
    weekScore: weekScore,
    weekMax: KEYS.length * 7,
    streaks: streaks,
    badges: badges,
    earned: badges.filter(function(x) { return x.earned; }).length,
    targets: { steps: stepGoal, water: waterGoal,
               protein: t ? t.targetProtein : null, fibre: t ? t.targetFiber : null }
  };
}

// =====================================================================
// ONE-OFF SETUP (run from the editor)
// =====================================================================

function setup() {
  ensureProfileHeaders_();
  getHealthSheet_();
  getOrCreateMealSheet();
  ensureDailyHeaders_(getSheet_(SHEETS.DAILY));
  getOrCreateSheet_(SHEETS.FAVS, FAV_HEADERS);
  getOrCreateSheet_(SHEETS.MEMORY, FOOD_MEMORY_HEADERS);

  // Copy legacy step rows into HealthMetrics where there's no value yet.
  var map = readHealthMap_();
  var logData = getSheet_(SHEETS.DAILY).getDataRange().getValues();
  var legacy = mergeLegacySteps_({}, logData);
  var copied = 0;
  Object.keys(legacy).forEach(function(iso) {
    if (!map[iso] || map[iso].steps === null) {
      upsertHealth_(iso, { steps: legacy[iso].steps });
      copied++;
    }
  });

  ScriptApp.getProjectTriggers().forEach(function(t) {
    if (t.getHandlerFunction() === 'dailyRecalc') ScriptApp.deleteTrigger(t);
  });
  ScriptApp.newTrigger('dailyRecalc').timeBased().everyDays(1).atHour(4).create();

  var msg = 'Setup complete. Copied ' + copied + ' days of steps into ' + SHEETS.HEALTH + '. Daily recalculation scheduled for 4am.';
  try {
    var t = calculateTargets();
    msg += ' Target: ' + t.targetCalories + ' kcal (maintenance ' + t.maintenance.maintenance + ', ' + t.maintenance.source + ').';
  } catch (e) {
    msg += ' Targets not calculated: ' + e.message;
  }
  console.log(msg);
  return msg;
}

// =====================================================================
// SAVED MEALS (unchanged)
// =====================================================================

function getOrCreateMealSheet() {
  var ss = SpreadsheetApp.getActiveSpreadsheet();
  var sheet = ss.getSheetByName(SHEETS.MEALS);
  if (!sheet) {
    sheet = ss.insertSheet(SHEETS.MEALS);
    sheet.appendRow(['MealName', 'TotalCals', 'TotalPro', 'TotalFib', 'IngredientsJSON']);
  }
  return sheet;
}

function safeIngredients_(value) {
  if (!value) return [];
  try {
    var parsed = JSON.parse(String(value));
    return Array.isArray(parsed) ? parsed : [];
  } catch (e) {
    return [];
  }
}

function getSavedMeals() {
  var data = getOrCreateMealSheet().getDataRange().getValues();
  var meals = [];
  for (var i = 1; i < data.length; i++) {
    if (!data[i][0]) continue;
    meals.push({
      row: i + 1,
      name: String(data[i][0]),
      cals: Math.round(toNumber_(data[i][1])),
      pro: round1_(toNumber_(data[i][2])),
      fib: round1_(toNumber_(data[i][3])),
      ingredients: safeIngredients_(data[i][4])
    });
  }
  return meals;
}

function saveMealRecipe(mealData) {
  if (!mealData) throw new Error('No meal data supplied.');
  var name = String(mealData.name || '').trim().substring(0, 100);
  var ingredients = Array.isArray(mealData.ingredients) ? mealData.ingredients : [];
  if (!name || !ingredients.length) throw new Error('A meal needs a name and at least one ingredient.');

  var cals = Number(mealData.cals), pro = Number(mealData.pro), fib = Number(mealData.fib);
  if (![cals, pro, fib].every(isFinite)) throw new Error('Invalid meal nutrition.');

  var sheet = getOrCreateMealSheet();
  var lock = LockService.getDocumentLock();
  lock.waitLock(5000);
  try {
    var data = sheet.getDataRange().getValues();
    var row = [Math.round(cals), round1_(pro), round1_(fib), JSON.stringify(ingredients)];
    for (var i = 1; i < data.length; i++) {
      if (String(data[i][0]).toLowerCase() === name.toLowerCase()) {
        sheet.getRange(i + 1, 2, 1, 4).setValues([row]);
        return 'Updated';
      }
    }
    sheet.appendRow([name].concat(row));
  } finally {
    lock.releaseLock();
  }
  return 'Saved';
}

function deleteMealRecipe(rowNumber) {
  var row = Number(rowNumber);
  var sheet = getOrCreateMealSheet();
  if (!isFinite(row) || row < 2 || row > sheet.getLastRow()) throw new Error('Invalid meal.');
  sheet.deleteRow(row);
  return 'Deleted';
}