# Fitness features: design and contract (v2.8)

Every agent works from this file. Don't change another agent's files; if you need something
from them, use the interfaces below exactly as written.

## Ground rules

- **Platform:** iOS 17 and watchOS 10 are the minimums. The build uses the iOS 26.2 SDK with Swift 5 language mode.
  - Gate anything newer with `if #available(iOS 26, *)` and give it a fallback.
  - No Xcode here: you can't compile Swift, so write carefully. The orchestrator compiles in CI.
- **Style:** match the app. Use the colours in `Brand.swift` (`Color.brand`, `.protein`, `.fibre`, `.water`, `.steps`, `.over`, `.brandMuted`, `.brandCard`, `.onBrand`).
  - Use `.brandedList()` on lists and `IconLabel(title, symbol, tint:)` for list rows.
  - Use `.scaledFont(...)` or text styles, never fixed font sizes; Dynamic Type must work.
  - Every icon-only button needs an `accessibilityLabel`. Tap targets must be at least 44 pt. No emoji.
  - UK English. Plain, friendly wording. No medical claims.
- **Discretion:** never show GLP-1 or Mounjaro wording on Today, widgets or notifications.
- **Do not edit:** `project.yml`. New files under `Sources/`, `Sources/Runtime/` and `Watch/` are picked up automatically.
- **Backend logic lives in JavaScript, one file per feature, in `Sources/Runtime/`.**
  - The app loads `AppsScriptShim.js`, then `Code.js`, then every other `.js` in name order, all in one shared context.
  - So a module can use anything in Code.js: `getOrCreateSheet_`, `toIso_`, `inputIso_`, `todayIso_`, `shiftIso_`, `toNumber_`, `cleanNumber_`, `round1_`, `readHealthMap_`, `readProfile_`, `SHEETS`, and the rest.
  - Register each public function with `API_FUNCTIONS.name = name;`. Swift then calls it with `API.call("name", [args], as: T.self)` or `API.run("name", [args])`.
  - Add each new sheet to `SHEETS` inside your own file (`SHEETS.STRENGTH = 'Strength';`) and create it with `getOrCreateSheet_(name, headers)`. Sheets are included in backups automatically.
  - Don't edit `Code.js` unless your task says so. `Code.js` is a copy of `/home/claude/appsscript/Code.gs`; edit both identically.
- **Tests:** `node Tests/js/<feature>.test.js`. `Tests/js/host.js` loads the runtime exactly like the app and exports `{call, setup, isoDaysAgo}`. Every JS function needs tests: normal case, empty data, and bad input.
- **Git:**
  - Work in your own worktree: `git -C /home/claude/teampr-fitness-ios worktree add /home/claude/wt/<name> -b feat/<name>`.
  - Commit there. Do not push, and do not touch `main`.
- **Report back:** the files changed, the functions and views you added with their signatures, the tests run, and anything you're unsure would compile.

## Shared data

- **Weights in the gym:** store kilograms. Display in the user's choice, using the app setting `@AppStorage("strengthUnit")`: `"kg"` (default) or `"lb"`. Plates move in 1 kg or 2.5 lb steps.
- **Exercise catalogue** (owned by Strength.js; Plans.js uses these exact names):

| Exercise | Group |
|---|---|
| Goblet squat, Back squat, Leg press, Lunge | quads |
| Romanian deadlift, Deadlift | hamstrings |
| Glute bridge, Hip thrust | glutes |
| Push-up, Bench press, Dumbbell bench press | chest |
| Dumbbell row, Seated cable row, Lat pulldown, Pull-up | back |
| Overhead press, Lateral raise | shoulders |
| Bicep curl, Tricep extension | arms |
| Plank, Dead bug | core |
| Calf raise | calves |

Bodyweight exercises (Push-up, Pull-up, Plank, Dead bug, Lunge) allow weightKg 0. Plank and Dead bug count reps as seconds.

## Interfaces

### Strength.js (agent: strength)
- `getExerciseCatalogue()` → `[{name, group, bodyweight: bool, timed: bool}]`
- `logStrengthSet(o)` with `o = {iso?, exercise, reps, weightKg, note?}` → `{id, set, isPR: bool, prKind: 'weight'|'reps'|'e1rm'|null, suggestion: string|null}`
  - Exercise names not in the catalogue are allowed (custom); their group is `other`.
- `deleteStrengthSet(id)` → `true`
- `getStrengthDay(iso)` → `{iso, exercises: [{name, group, sets: [{id, set, reps, weightKg, time}]}]}`
- `getExerciseHistory(name, days)` → `{name, sessions: [{iso, topWeightKg, bestE1rm, totalReps, sets}], bestWeightKg, bestE1rm, last: {iso, sets}, suggestion}`
- `getStrengthSummary()` → `{exercises: [{name, group, lastIso, lastTop, bestE1rm, suggestion}], sessionsThisWeek}`
- `getMuscleBalance(days)` (default 7) → `{days, groups: [{group, sets, lastIso}], missing: [group]}`
- `getActivityGuideline(iso)` (week Monday–Sunday containing iso) → `{weekStart, weekEnd, activeMinutes, activeTarget: 150, strengthDays, strengthTarget: 2, days: [{iso, minutes, strength: bool}], met: bool, message}`
  - `activeMinutes` = sum of HealthMetrics `exerciseMinutes`. A strength day is any day with a Strength set or a Workouts row whose type matches strength, functional or core.
- **e1RM:** Epley `w * (1 + reps/30)` for reps up to 12, else null.
- **Suggestion (double progression):** if every set last session hit the top of the rep range (default 8–12), suggest `+2.5 kg` (upper body) or `+5 kg` (lower body), or `+1 rep` for bodyweight.

### Plans.js (agent: plans)
- `getPlans()` → `[{id, title, summary, weeks, perWeek, kind: 'strength'|'walking'|'running', level}]`
- `getPlan(id)` → full plan `{..., schedule: [{week, sessions: [{n, title, items: [...] }]}]}`
  - Strength items: `{exercise, sets, reps}`, using catalogue names. Cardio items: `{label, minutes, effort: 'easy'|'brisk'|'run'|'walk'}`.
- `startPlan(id, startIso?)` → active plan; one at a time; starting another replaces it.
- `stopPlan()` → `true`
- `getActivePlan(iso)` → `null` or `{id, title, week, weeks, todaySession: {week, n, title, items}|null, nextSession, done: n, total: n, sessionsThisWeek: [{n, done}]}`
- `markPlanSession(week, n, done)` → `getActivePlan(today)`
- **Auto-tick:** a strength session counts as done when the day has Strength sets. A walking or running session counts as done when the Workouts sheet has a walking or running workout of at least 80% of the session minutes. Detect this inside `getActivePlan`.
- `getRoutines()` → `[{id, title, minutes, moves: [{name, seconds, cue, symbol}]}]` for morning mobility (8 min), after a walk (6 min) and desk break (5 min). Gentle, safe moves only.
- **Plans:**
  - **Beginner strength:** 8 weeks, 3 a week, full body, A/B alternating, 2–3 sets of 8–12, from the catalogue.
  - **Walking:** 8 weeks, 5 a week, 20 minutes building to 45, some brisk sections.
  - **Couch to 5k:** 9 weeks, 3 a week. Use the NHS-style run/walk progression, written in your own words.

### Readiness.js (agent: readiness)
- `getReadiness(iso)` → `{enough: bool, level: 'go'|'steady'|'easy', score: 0-100, headline, detail, factors: [{key: 'sleep'|'hrv'|'rhr'|'load', label, value, usual, effect: -1|0|1}]}`
  - Compares last night's sleep and today's HRV and resting heart rate with a 28-day baseline from `readHealthMap_()`, plus yesterday's active minutes or strength.
  - Needs at least 2 of the 3 signals and 10 baseline days; otherwise `enough: false`.
  - Wording example: "A good day for a harder session" or "Take it easier today: sleep was short and resting heart rate is up." No medical claims.

### Watch (agent: watch)
- **Phone message:** `{"strengthSet": {"exercise", "reps", "weightKg"}}` → reply `{"ok": true, "isPR", "suggestion"}`.
  - The watch agent adds the handler in `Sources/WatchBridge.swift`; it calls `logStrengthSet`.
  - The watch may ask for `{"strengthRecent": true}` → reply `{"exercises": [{name, lastTop}]}`, built from `getStrengthSummary`.
- **HR zones (Karvonen):** max HR = 208 − 0.7 × age; reserve = max − resting.
  - Zone bands: Z1 50–60 %, Z2 60–70 %, Z3 70–80 %, Z4 80–90 %, Z5 90–100 %.
  - The phone sends `{"zones": {"rest", "max"}}` in the application context.
  - Age comes from `UserDefaults "birthday"`; resting HR from the latest health data. The watch falls back to its own HealthKit reads.

## Who owns what

| Agent | Model | Tasks | Owns |
|---|---|---|---|
| strength | Sonnet | 1.1, 1.3, 1.8 | `Sources/Runtime/Strength.js`, `Sources/StrengthViews.swift`, `Tests/js/strength.test.js` |
| watch | Sonnet | 1.2, 1.6, 1.11 | `Watch/*` (new and existing), `Sources/HeartZonesView.swift`, `Sources/WatchBridge.swift` |
| plans | Sonnet | 1.4, 1.10 | `Sources/Runtime/Plans.js`, `Sources/PlansViews.swift`, `Sources/RoutinesView.swift`, `Sources/PlanReminders.swift`, `Tests/js/plans.test.js` |
| readiness | Sonnet | 1.9, 0.2 | `Sources/Runtime/Readiness.js`, `Sources/ReadinessCard.swift`, `Tests/js/readiness.test.js`; for 0.2: `TodayView.swift`, `Recipes.swift` (FoodTab), `ProgressViews.swift` (ProgressHero) |
| upkeep | Sonnet | 0.5, 0.6 | `BodyFat.swift`, the body composition section of `Scale.swift`, `API.swift` (Keychain), `Gemini.swift` |
| small | Haiku | 0.3, 0.4, 1.5, 1.7 | `SettingsView.swift` (SettingsView only), `TeamPRFitnessApp.swift`, `Scale.swift` `notifySaved` only, `Code.gs`/`Code.js` step target only, `Sources/CardioFitnessView.swift`, `HealthSync.swift` read types only |
| orchestrator | Opus | 2.1, wiring | `AutoBackup.swift`, `RecipeShare.swift` (`FullBackup`), `PhoneDataView.swift`, links in More, cards on Today |

Agents build views but **do not** add entry points to More or Today; the orchestrator wires them in.
Expose these: `StrengthHomeView`, `MuscleBalanceView`, `ActivityGuidelineView`, `ActivityGuidelineCard`, `PlansHomeView`, `ActivePlanCard`, `RoutinesView`, `ReadinessCard(iso:)`, `HeartZonesView`, `CardioFitnessView`.
