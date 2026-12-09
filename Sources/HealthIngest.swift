import Foundation
import SwiftData
import AppIntents

/// The database shared by the app's screens and its Shortcuts actions.
@MainActor
enum AppData {
    static let container: ModelContainer = {
        do {
            return try ModelContainer(for: Schema(AppSchema.models))
        } catch {
            fatalError("Couldn't open the app's database: \(error)")
        }
    }()
}

struct IngestError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

// MARK: - Shortcuts action

/// Replaces the web app's doPost webhook. Each value has its own box, so the
/// Shortcut just picks the same variables it used to send to the web app.
/// Health samples arrive as text such as "222.4 lb" or "21.3 %", which is fine.
struct SendHealthDataIntent: AppIntent {
    static var title: LocalizedStringResource = "Send health data to PR Weight and Fitness"
    static var description = IntentDescription(
        "Saves Health values in PR Weight and Fitness. Fill in whichever boxes you have; empty ones are skipped.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Steps") var steps: String?
    @Parameter(title: "Active energy (kcal)") var activeEnergy: String?
    @Parameter(title: "Exercise minutes") var exerciseMinutes: String?
    @Parameter(title: "Resting heart rate") var restingHR: String?
    @Parameter(title: "HRV (ms)") var hrv: String?
    @Parameter(title: "Weight") var weight: String?
    @Parameter(title: "Weight unit", description: "lb, kg or st. Used when the weight has no unit of its own.", default: "lb")
    var weightUnit: String?
    @Parameter(title: "Body fat %") var bodyFat: String?
    @Parameter(title: "Sleep samples", description: "One line per sample: start | end | stage") var sleepSamples: String?
    @Parameter(title: "Workout lines", description: "One line per workout: start | end | type | calories | distance | avgHR")
    var workoutLines: String?
    @Parameter(title: "Date", description: "Leave empty for today.") var date: String?
    @Parameter(title: "Dictionary (advanced)", description: "Optional: the whole web-app dictionary instead of the boxes above.")
    var data: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Send health data to PR Weight and Fitness") {
            \.$steps; \.$activeEnergy; \.$exerciseMinutes; \.$restingHR; \.$hrv
            \.$weight; \.$weightUnit; \.$bodyFat; \.$sleepSamples; \.$workoutLines; \.$date; \.$data
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        var p: [String: Any] = [:]
        if let data, !data.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let d = data.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            p = obj
        }
        func put(_ key: String, _ v: String?) {
            if let v, !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { p[key] = v }
        }
        put("steps", steps); put("activeEnergy", activeEnergy); put("exerciseMinutes", exerciseMinutes)
        put("restingHR", restingHR); put("hrv", hrv); put("bodyFat", bodyFat)
        put("sleepSamples", sleepSamples); put("workoutLines", workoutLines); put("date", date)
        if let weight, !weight.trimmingCharacters(in: .whitespaces).isEmpty {
            p["weight"] = weight
            let lower = weight.lowercased()
            if lower.contains("kg") { p["weightUnit"] = "kg" }
            else if lower.range(of: #"\bst\b"#, options: .regularExpression) != nil { p["weightUnit"] = "st" }
            else if lower.contains("lb") { p["weightUnit"] = "lb" }
            else { p["weightUnit"] = weightUnit ?? "lb" }
        }
        let summary = try HealthIngest.ingest(p, ctx: AppData.container.mainContext)
        if API.mode == .phone {
            try await API.run("ingestHealth", [p])
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct TeamPRShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SendHealthDataIntent(),
                    phrases: ["Send health data to \(.applicationName)"],
                    shortTitle: "Send health data",
                    systemImageName: "heart.text.square")
        AppShortcut(intent: LogFoodIntent(),
                    phrases: ["Log food in \(.applicationName)", "Log what I ate in \(.applicationName)",
                              "I ate something in \(.applicationName)"],
                    shortTitle: "Log food",
                    systemImageName: "fork.knife.circle")
        AppShortcut(intent: LogWaterIntent(),
                    phrases: ["Add water in \(.applicationName)", "Log water in \(.applicationName)", "I drank water in \(.applicationName)"],
                    shortTitle: "Add water",
                    systemImageName: "drop")
        AppShortcut(intent: CaloriesLeftIntent(),
                    phrases: ["How many calories have I got left in \(.applicationName)", "Calories left in \(.applicationName)",
                              "How am I doing in \(.applicationName)"],
                    shortTitle: "Calories left",
                    systemImageName: "flame")
        AppShortcut(intent: LogRecipeIntent(),
                    phrases: ["Log a recipe in \(.applicationName)", "Log my usual in \(.applicationName)"],
                    shortTitle: "Log a recipe",
                    systemImageName: "fork.knife")
        AppShortcut(intent: LogWeightIntent(),
                    phrases: ["Log my weight in \(.applicationName)", "Save my weight in \(.applicationName)"],
                    shortTitle: "Log weight",
                    systemImageName: "scalemass")
        AppShortcut(intent: GetLatestWeighInIntent(),
                    phrases: ["Get my latest weigh-in from \(.applicationName)"],
                    shortTitle: "Get latest weigh-in",
                    systemImageName: "scalemass")
    }
}

// MARK: - Copy weigh-ins back to Apple Health

enum WeighInValue: String, AppEnum {
    case weightKg, weightLb, bodyFat
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Weigh-in value"
    static var caseDisplayRepresentations: [WeighInValue: DisplayRepresentation] = [
        .weightKg: "Weight (kg)", .weightLb: "Weight (lb)", .bodyFat: "Body fat %",
    ]
}

/// Returns your latest weigh-in so a Shortcut can log it in Apple Health
/// (free sideloading can't write to Health directly). Returns 0 when there's nothing to copy.
struct GetLatestWeighInIntent: AppIntent {
    static var title: LocalizedStringResource = "Get latest weigh-in from PR Weight and Fitness"
    static var description = IntentDescription(
        "Gives your latest weight or body fat from PR Weight and Fitness, for copying into the Health app. Gives 0 when there isn't one (for today, if Only today's is on).")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Value", default: .weightKg) var value: WeighInValue
    @Parameter(title: "Only today's", default: true) var onlyToday: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$value) from PR Weight and Fitness") { \.$onlyToday }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        let today = Parse.isoString(Date())
        let d = try await API.call("getUserData", [today], as: UserData.self)
        switch value {
        case .bodyFat:
            guard let bf = d.bodyFatLatest, !onlyToday || bf.iso == today else { return .result(value: 0) }
            return .result(value: bf.value)
        case .weightKg, .weightLb:
            guard let lb = d.weight?.latest, let iso = d.weight?.latestDate, !onlyToday || iso == today else {
                return .result(value: 0)
            }
            return .result(value: value == .weightKg ? (lb / 2.20462 * 100).rounded() / 100 : lb)
        }
    }
}

// MARK: - Ingest (port of ingestHealthPayload_ in Code.gs)

@MainActor
enum HealthIngest {

    private static let london = TimeZone(identifier: "Europe/London")!

    static func ingest(text: String, ctx: ModelContext) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let d = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d),
              let payload = obj as? [String: Any] else {
            throw IngestError("PR Weight and Fitness expected a dictionary of health values (like the one your Shortcut sent to the web app), but got: \(String(trimmed.prefix(80)))")
        }
        return try ingest(payload, ctx: ctx)
    }

    static func ingest(_ p: [String: Any], ctx: ModelContext) throws -> String {
        let iso = { let i = Parse.iso(str(p["date"])); return i.isEmpty ? Parse.isoString(Date()) : i }()
        var parts: [String] = []

        // --- Daily health values ---
        var h: [String: Double] = [:]
        if let v = num(p["steps"]), (0...200000).contains(v) { h["steps"] = v.rounded() }
        if let v = num(p["activeEnergy"]), (0...10000).contains(v) { h["activeEnergy"] = v.rounded() }
        if let v = num(p["restingHR"]), (20...250).contains(v) { h["restingHR"] = v.rounded() }
        if let v = num(p["hrv"]), (1...400).contains(v) { h["hrv"] = v.rounded() }
        if let v = num(p["exerciseMinutes"]), (0...1440).contains(v) { h["exerciseMinutes"] = v.rounded() }

        var sleep: Double? = num(p["sleepHours"]) ?? num(p["sleepMinutes"]).map { $0 / 60 } ?? num(p["sleepSeconds"]).map { $0 / 3600 }
        if p["sleepSamples"] != nil, let fromSamples = sleepFromSamples(p["sleepSamples"]!, iso: iso), fromSamples.samples > 0 {
            sleep = fromSamples.hours
        }
        if let s = sleep, (0...24).contains(s) { h["sleepHours"] = round2(s) }

        if var bf = num(p["bodyFat"]) {
            if bf > 0 && bf <= 1 { bf *= 100 }
            if (1...80).contains(bf) { h["bodyFat"] = round1(bf) }
        }

        if !h.isEmpty {
            let day = try healthDay(iso, ctx)
            if let v = h["steps"] { day.steps = v }
            if let v = h["activeEnergy"] { day.activeEnergy = v }
            if let v = h["restingHR"] { day.restingHR = v }
            if let v = h["hrv"] { day.hrv = v }
            if let v = h["exerciseMinutes"] { day.exerciseMinutes = v }
            if let v = h["sleepHours"] { day.sleepHours = v }
            if let v = h["bodyFat"] { day.bodyFat = v }
            day.updated = Date()
            if let v = h["steps"] { parts.append("\(Int(v)) steps") }
            if let v = h["activeEnergy"] { parts.append("\(Int(v)) active kcal") }
            if let v = h["sleepHours"] { parts.append("\(Fmt.hoursMinutes(v)) sleep") }
            if let v = h["restingHR"] { parts.append("resting HR \(Int(v))") }
            if let v = h["hrv"] { parts.append("HRV \(Int(v))") }
            if let v = h["exerciseMinutes"] { parts.append("\(Int(v)) exercise min") }
            if let v = h["bodyFat"] { parts.append(String(format: "body fat %.1f%%", v)) }
        }

        // --- Weights ---
        var weights: [(iso: String, value: Any?, unit: String)] = []
        if let w = p["weight"], !str(w).isEmpty {
            weights.append((iso, w, str(p["weightUnit"] ?? p["unit"])))
        }
        if let list = p["weights"] as? [Any] {
            for case let w as [String: Any] in list {
                let wi = Parse.iso(str(w["date"]))
                weights.append((wi.isEmpty ? iso : wi, w["weight"] ?? w["value"], str(w["unit"] ?? p["weightUnit"])))
            }
        }
        var savedWeights = 0
        for w in weights {
            guard let lbs = toLbs(w.value, unit: w.unit) else { continue }
            try upsertWeight(w.iso, lbs: lbs, ctx)
            savedWeights += 1
            if savedWeights == 1 { parts.append(String(format: "weight %.1f lb", lbs)) }
        }
        if savedWeights > 1 { parts.append("\(savedWeights) weigh-ins") }
        if savedWeights > 0 { try syncProfileWeight(ctx) }

        // --- Workouts ---
        var wl: [[String: Any]] = []
        if let list = p["workouts"] as? [Any] { wl += list.compactMap { $0 as? [String: Any] } }
        if let one = p["workout"] as? [String: Any] { wl.append(one) }
        if let lines = p["workoutLines"] { wl += parseWorkoutLines(lines) }
        let savedWorkouts = try upsertWorkouts(wl, ctx)
        if savedWorkouts > 0 { parts.append("\(savedWorkouts) workout\(savedWorkouts == 1 ? "" : "s")") }

        if parts.isEmpty {
            throw IngestError("Nothing recognised. Expected keys such as steps, weight, sleepHours, sleepSamples, restingHR, hrv, activeEnergy, exerciseMinutes, bodyFat, workouts.")
        }
        try ctx.save()
        return "Saved for \(iso): " + parts.joined(separator: ", ") + "."
    }

    // MARK: Sleep (port of sleepFromSamples_)

    /// Lines "start | end | stage". Only the night ending on the morning of `iso`
    /// counts (samples starting 6pm the evening before to midday). Awake / In Bed
    /// are dropped and overlaps merged.
    static func sleepFromSamples(_ raw: Any, iso: String) -> (samples: Int, hours: Double)? {
        let lines: [String]
        if let arr = raw as? [Any] { lines = arr.map { str($0) } }
        else { lines = str(raw).components(separatedBy: .newlines) }

        guard let day = Parse.isoDate(iso) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = london
        let winFrom = cal.date(byAdding: .hour, value: -6, to: cal.startOfDay(for: day))!
        let winTo = cal.date(byAdding: .hour, value: 12, to: cal.startOfDay(for: day))!

        var intervals: [(Date, Date)] = []
        for line in lines {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 2, !parts[0].isEmpty else { continue }
            let stage = parts.count > 2 ? parts[2].lowercased() : ""
            if stage.range(of: #"awake|in ?bed"#, options: .regularExpression) != nil { continue }
            guard let a = dateTime(parts[0]), let b = dateTime(parts[1]), b > a else { continue }
            if a < winFrom || a >= winTo { continue }
            intervals.append((a, b))
        }
        intervals.sort { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for iv in intervals {
            if let last = merged.last, iv.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, iv.1)
            } else {
                merged.append(iv)
            }
        }
        let secs = merged.reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
        return (intervals.count, secs / 3600)
    }

    // MARK: Weights

    /// toLbs_: kg / st / lb (default), 50–1000 lb.
    static func toLbs(_ value: Any?, unit: String) -> Double? {
        let text = str(value)
        guard let n = Parse.number(text), n > 0 else { return nil }
        var u = unit.lowercased().trimmingCharacters(in: .whitespaces)
        if u.isEmpty {
            if text.lowercased().contains("kg") { u = "kg" }
            else if text.lowercased().contains("st") { u = "st" }
        }
        var lbs = n
        if u.hasPrefix("kg") || u.hasPrefix("kilo") { lbs = n * 2.20462 }
        else if u.hasPrefix("st") { lbs = n * 14 }
        lbs = round1(lbs)
        return (50...1000).contains(lbs) ? lbs : nil
    }

    static func upsertWeight(_ iso: String, lbs: Double, _ ctx: ModelContext, source: String = "shortcut") throws {
        let existing = try ctx.fetch(FetchDescriptor<WeighIn>(predicate: #Predicate { $0.iso == iso }))
        if let w = existing.first {
            w.lbs = lbs
            w.source = source
            existing.dropFirst().forEach { ctx.delete($0) }
        } else {
            ctx.insert(WeighIn(iso: iso, lbs: lbs, source: source))
        }
    }

    /// Keep the profile's weight equal to the most recent weigh-in.
    static func syncProfileWeight(_ ctx: ModelContext) throws {
        var d = FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\.iso, order: .reverse)])
        d.fetchLimit = 1
        guard let latest = try ctx.fetch(d).first else { return }
        let profile = try ctx.fetch(FetchDescriptor<Profile>()).first ?? {
            let p = Profile(); ctx.insert(p); return p
        }()
        profile.weightLbs = latest.lbs
    }

    // MARK: Health day

    static func healthDay(_ iso: String, _ ctx: ModelContext) throws -> HealthDay {
        if let h = try ctx.fetch(FetchDescriptor<HealthDay>(predicate: #Predicate { $0.iso == iso })).first {
            return h
        }
        let h = HealthDay(iso: iso)
        ctx.insert(h)
        return h
    }

    // MARK: Workouts (port of upsertWorkouts_ / parseWorkoutLines_)

    static func parseWorkoutLines(_ raw: Any) -> [[String: Any]] {
        let lines: [String]
        if let arr = raw as? [Any] { lines = arr.map { str($0) } }
        else { lines = str(raw).components(separatedBy: .newlines) }
        var out: [[String: Any]] = []
        for line in lines {
            let p = line.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count >= 3, !p[0].isEmpty else { continue }
            let dist = p.count > 4 ? p[4] : ""
            var unit = "km"
            if let m = dist.lowercased().firstMatch(#"(km|mi|miles?|m)\b"#) {
                unit = m[1].hasPrefix("mi") ? "mi" : m[1]
            }
            out.append(["start": p[0], "end": p[1], "type": p[2],
                        "calories": p.count > 3 ? p[3] : "", "distance": dist,
                        "distanceUnit": unit, "avgHR": p.count > 5 ? p[5] : ""])
        }
        return out
    }

    static func upsertWorkouts(_ items: [[String: Any]], _ ctx: ModelContext) throws -> Int {
        var saved = 0
        let hm = DateFormatter()
        hm.timeZone = london
        hm.locale = Locale(identifier: "en_GB")
        hm.dateFormat = "HH:mm"
        for w in items {
            guard let start = dateTime(str(w["start"] ?? w["startDate"])) else { continue }
            let iso = Parse.isoString(start)
            let time = hm.string(from: start)
            let type = FoodRules.workoutType(str(w["type"]))

            var mins = num(w["durationMin"])
            if mins == nil, let s = num(w["durationSeconds"]) { mins = s / 60 }
            if mins == nil { mins = num(w["duration"]) }
            if mins == nil, let end = dateTime(str(w["end"])) { mins = end.timeIntervalSince(start) / 60 }

            var km = num(w["distanceKm"] ?? w["distance"])
            let unit = str(w["distanceUnit"]).lowercased()
            if let k = km, unit.hasPrefix("mi") { km = k * 1.609344 }
            else if let k = km, unit == "m" { km = k / 1000 }

            let kcal = num(w["calories"] ?? w["activeEnergy"])
            let hr = num(w["avgHR"] ?? w["heartRate"])
            let source = str(w["source"]).isEmpty ? "Apple Watch" : str(w["source"])

            let sameDay = try ctx.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.iso == iso }))
            let match = sameDay.first { $0.start == time && $0.type.lowercased() == type.lowercased() }
            let target = match ?? {
                let n = Workout(iso: iso, start: time, type: type, mins: nil, kcal: nil, km: nil, hr: nil, source: source)
                ctx.insert(n)
                return n
            }()
            target.type = type
            target.mins = mins.map { $0.rounded() }
            target.kcal = kcal.map { $0.rounded() }
            target.km = km.flatMap { $0 > 0 ? round2($0) : nil }
            target.hr = hr.map { $0.rounded() }
            target.source = source
            saved += 1
        }
        return saved
    }

    // MARK: Helpers

    static func str(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return "\(v)"
    }

    static func num(_ v: Any?) -> Double? { Parse.number(str(v)) }

    /// ISO 8601 (with or without fractional seconds / offset) or a few common Shortcuts formats.
    static func dateTime(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = london
        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "d MMM yyyy 'at' HH:mm",
                    "d MMM yyyy, HH:mm", "dd/MM/yyyy, HH:mm", "dd/MM/yyyy HH:mm"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return d }
        }
        return nil
    }
}
