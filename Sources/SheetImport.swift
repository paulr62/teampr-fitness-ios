import Foundation
import SwiftData
import CoreXLSX

/// A spreadsheet reduced to plain text: sheet name -> rows -> cells.
/// The Google Sheet export (.xlsx) and the app's own backup (.json) both
/// become one of these, so a single importer handles both.
typealias Workbook = [String: [[String]]]

enum ImportError: LocalizedError {
    case unreadable(String)
    case nothingFound

    var errorDescription: String? {
        switch self {
        case .unreadable(let why): return "Couldn't read that file: \(why)"
        case .nothingFound: return "That file doesn't contain any of the app's tabs (UserProfile, DailyLog, WeightHistory…)."
        }
    }
}

// MARK: - Reading files

enum WorkbookReader {

    /// Reads an .xlsx (File > Download > Microsoft Excel in Google Sheets).
    static func xlsx(_ data: Data) throws -> Workbook {
        let file: XLSXFile
        do {
            file = try XLSXFile(data: data)
        } catch {
            throw ImportError.unreadable("it isn't a valid .xlsx file (\(error.localizedDescription))")
        }
        let shared = try? file.parseSharedStrings()
        var book: Workbook = [:]
        for wb in try file.parseWorkbooks() {
            for (name, path) in try file.parseWorksheetPathsAndNames(workbook: wb) {
                guard let name else { continue }
                let sheet = try file.parseWorksheet(at: path)
                var rows: [[String]] = []
                for row in sheet.data?.rows ?? [] {
                    var cells: [String] = []
                    for cell in row.cells {
                        let col = columnIndex(cell.reference.column.value)
                        if col < 0 { continue }
                        while cells.count < col { cells.append("") }
                        let text: String
                        if let shared, let s = cell.stringValue(shared) {
                            text = s
                        } else if let inline = cell.inlineString?.text {
                            text = inline
                        } else {
                            text = cell.value ?? ""
                        }
                        if cells.count == col { cells.append(text) } else { cells[col] = text }
                    }
                    // Keep row positions (row 2 of UserProfile matters).
                    let r = Int(row.reference)
                    while rows.count < max(0, r - 1) { rows.append([]) }
                    rows.append(cells)
                }
                book[name] = rows
            }
        }
        return book
    }

    /// "A" -> 0, "Z" -> 25, "AA" -> 26
    static func columnIndex(_ letters: String) -> Int {
        var n = 0
        for ch in letters.uppercased().unicodeScalars {
            guard ch.value >= 65 && ch.value <= 90 else { return -1 }
            n = n * 26 + Int(ch.value - 64)
        }
        return n - 1
    }
}

// MARK: - Value parsing (same rules as Code.gs)

enum Parse {
    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let utcISO: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// cleanNumber_: first number in the text, commas ignored. nil if none.
    static func number(_ raw: String) -> Double? {
        let s = trim(raw).replacingOccurrences(of: ",", with: "")
        if s.isEmpty { return nil }
        if let d = Double(s), d.isFinite { return d }
        guard let r = s.range(of: #"-?\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(s[r])
    }

    /// toNumber_: number or fallback.
    static func num(_ raw: String, _ fallback: Double = 0) -> Double { number(raw) ?? fallback }

    /// toIso_: Excel serial dates, "yyyy-MM-dd…", "dd/MM/yyyy" (US-style swapped
    /// when the month can't be right), and other date strings. "" if not a date.
    static func iso(_ raw: String) -> String {
        let s = trim(raw)
        if s.isEmpty { return "" }

        // Excel / Sheets serial date (days since 1899-12-30), as exported to .xlsx
        if let serial = Double(s), serial > 20000, serial < 80000 {
            let base = Date(timeIntervalSince1970: -2209161600) // 1899-12-30T00:00:00Z
            let day = base.addingTimeInterval(floor(serial) * 86400)
            return utcISO.string(from: day)
        }
        if let m = s.firstMatch(#"^(\d{4})-(\d{2})-(\d{2})"#) {
            return "\(m[1])-\(m[2])-\(m[3])"
        }
        if let m = s.firstMatch(#"^(\d{1,2})/(\d{1,2})/(\d{4})"#) {
            var day = Int(m[1])!, month = Int(m[2])!
            if month > 12 && day <= 12 { swap(&day, &month) }
            guard (1...12).contains(month), (1...31).contains(day) else { return "" }
            return "\(m[3])-\(pad(month))-\(pad(day))"
        }
        if let d = ISO8601DateFormatter().date(from: s) { return isoFormatter.string(from: d) }
        return ""
    }

    /// timeToString_: "HH:mm" from an Excel time fraction or a time string.
    static func time(_ raw: String) -> String {
        let s = trim(raw)
        if s.isEmpty { return "" }
        if let v = Double(s) {
            let frac = v - floor(v)
            let mins = Int((frac * 1440).rounded()) % 1440
            return "\(pad(mins / 60)):\(pad(mins % 60))"
        }
        if let m = s.firstMatch(#"^(\d{1,2}):(\d{2})"#) {
            return "\(pad(Int(m[1])!)):\(m[2])"
        }
        return String(s.prefix(5))
    }

    /// Excel serial date-time or ISO text to a Date (for "Added"/"Updated" columns).
    static func dateTime(_ raw: String) -> Date? {
        let s = trim(raw)
        if let serial = Double(s), serial > 20000, serial < 80000 {
            return Date(timeIntervalSince1970: -2209161600 + serial * 86400)
        }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let i = iso(s)
        return i.isEmpty ? nil : isoFormatter.date(from: i)
    }

    static func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    static func isoString(_ d: Date) -> String { isoFormatter.string(from: d) }
    static func isoDate(_ iso: String) -> Date? { isoFormatter.date(from: iso) }
}

extension String {
    /// Capture groups of the first regex match, index 0 = whole match.
    func firstMatch(_ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: self) else { return "" }
            return String(self[r])
        }
    }
}

// MARK: - Shared food rules (same as Code.gs)

enum FoodRules {
    static let meals = ["Breakfast", "Lunch", "Dinner", "Snacks"]
    static let stepsRowName = "Apple Health Steps"

    /// mealFromTime_
    static func mealFromTime(_ time: String) -> String {
        guard let m = time.firstMatch(#"^(\d{1,2}):(\d{2})"#) else { return "Snacks" }
        let mins = Int(m[1])! * 60 + Int(m[2])!
        if mins < 10 * 60 + 30 { return "Breakfast" }
        if mins < 14 * 60 + 30 { return "Lunch" }
        if mins < 17 * 60 { return "Snacks" }
        if mins < 21 * 60 + 30 { return "Dinner" }
        return "Snacks"
    }

    /// cleanMeal_
    static func cleanMeal(_ meal: String, time: String) -> String {
        let m = Parse.trim(meal).lowercased()
        return meals.first { $0.lowercased() == m } ?? mealFromTime(time)
    }

    /// foodKey_
    static func key(_ name: String) -> String {
        var s = name.lowercased()
        s = s.replacingOccurrences(of: #"\(\s*\d+(\.\d+)?\s*(g|ml)\s*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[^a-z0-9 ]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return Parse.trim(s)
    }

    /// workoutType_: "TraditionalStrengthTraining" -> "Strength training"
    static func workoutType(_ raw: String) -> String {
        var s = Parse.trim(raw.isEmpty ? "Other" : raw)
        s = s.replacingOccurrences(of: "^HKWorkoutActivityType", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = Parse.trim(s).lowercased()
        let map = ["traditional strength training": "Strength training", "high intensity interval training": "HIIT"]
        if let m = map[s] { return m }
        return s.isEmpty ? "Other" : s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: - Importing a workbook into the database

struct ImportSummary {
    var counts: [(String, Int)] = []
    var warnings: [String] = []
}

@MainActor
enum SheetImporter {

    /// Replaces everything in the database with the contents of `book`.
    static func importAll(_ book: Workbook, into ctx: ModelContext) throws -> ImportSummary {
        func sheet(_ name: String) -> [[String]]? {
            book.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        let known = ["UserProfile", "DailyLog", "WeightHistory", "HealthMetrics", "Favourites", "FoodMemory",
                     "SavedMeals", "Workouts", "Mounjaro", "SideEffects", "MounjaroPens", "MealPlan"]
        guard known.contains(where: { sheet($0) != nil }) else { throw ImportError.nothingFound }

        for model in AppSchema.models { try ctx.delete(model: model) }

        var summary = ImportSummary()
        func cell(_ row: [String], _ i: Int) -> String { i < row.count ? row[i] : "" }
        func body(_ rows: [[String]]) -> ArraySlice<[String]> { rows.dropFirst() }
        /// Column index by header name, with a default position.
        func column(_ rows: [[String]], _ name: String, _ dflt: Int) -> Int {
            guard let head = rows.first else { return dflt }
            return head.firstIndex { Parse.trim($0) == name } ?? dflt
        }

        // UserProfile (row 2)
        let profile = Profile()
        if let rows = sheet("UserProfile"), rows.count >= 2 {
            let r = rows[1]
            profile.feet = Parse.num(cell(r, 0))
            profile.inches = Parse.num(cell(r, 1))
            profile.gender = Parse.trim(cell(r, 2))
            profile.activity = Parse.number(cell(r, 3)) ?? 1.2
            if profile.activity == 0 { profile.activity = 1.2 }
            profile.startWeight = Parse.number(cell(r, 4))
            profile.weightLbs = Parse.num(cell(r, 5))
            profile.storedCals = Parse.number(cell(r, 6)) ?? 2000
            profile.storedPro = Parse.number(cell(r, 7)) ?? 150
            profile.storedFib = Parse.number(cell(r, 8)) ?? 30
            profile.age = Parse.num(cell(r, 9))
            profile.goalWeight = Parse.number(cell(r, 10))
            profile.deficit = Parse.number(cell(r, 11)) ?? 500
            profile.maintenance = Parse.number(cell(r, 12))
            profile.maintenanceSource = Parse.trim(cell(r, 13))
            let mode = Parse.trim(cell(r, 14)).lowercased()
            profile.exerciseMode = mode == "all" ? "sedentary" : (["sedentary", "above", "off"].contains(mode) ? mode : "sedentary")
            profile.exercisePct = min(100, max(0, Parse.number(cell(r, 15)) ?? 100))
            summary.counts.append(("Profile", 1))
        } else {
            summary.warnings.append("No UserProfile row 2 found. Set your height, age and gender in Settings.")
        }
        ctx.insert(profile)

        // DailyLog. "Apple Health Steps" rows are the old way of storing steps.
        var legacySteps: [String: Double] = [:]
        var foods = 0
        if let rows = sheet("DailyLog") {
            for r in body(rows) {
                let rawName = cell(r, 2)
                let iso = Parse.iso(cell(r, 0))
                if iso.isEmpty || Parse.trim(rawName).isEmpty { continue }
                if rawName == FoodRules.stepsRowName {
                    legacySteps[iso] = max(legacySteps[iso] ?? 0, Parse.num(cell(r, 6)).rounded())
                    continue
                }
                var name = rawName
                var grams = Parse.num(cell(r, 8))
                if let m = rawName.firstMatch(#"^(.*?)\s*\((\d+(?:\.\d+)?)\s*g\)\s*$"#) {
                    name = m[1]
                    if !(grams > 0) { grams = Double(m[2]) ?? 0 }
                }
                let time = Parse.time(cell(r, 1))
                ctx.insert(FoodEntry(
                    iso: iso, time: time, name: name,
                    cals: Int(max(0, Parse.num(cell(r, 3))).rounded()),
                    pro: round1(max(0, Parse.num(cell(r, 4)))),
                    fib: round1(max(0, Parse.num(cell(r, 5)))),
                    meal: FoodRules.cleanMeal(cell(r, 7), time: time),
                    grams: grams > 0 ? Int(grams.rounded()) : nil))
                foods += 1
            }
        }
        summary.counts.append(("Food diary entries", foods))

        // WeightHistory (last entry for a day wins; future dates skipped)
        var weights: [String: Double] = [:]
        var weightExtras: [String: [String]] = [:]
        var skippedFuture = 0
        let today = Parse.isoString(Date())
        if let rows = sheet("WeightHistory") {
            for r in body(rows) {
                let iso = Parse.iso(cell(r, 0))
                guard !iso.isEmpty, let w = Parse.number(cell(r, 1)), w > 0 else { continue }
                if iso > today { skippedFuture += 1; continue }
                weights[iso] = w
                weightExtras[iso] = [cell(r, 2), cell(r, 3), cell(r, 4), cell(r, 5)]
            }
        }
        for (iso, lbs) in weights {
            let w = WeighIn(iso: iso, lbs: lbs)
            if let x = weightExtras[iso] {
                w.impedance = Parse.number(x[0])
                w.impedanceEncoded = x[1].isEmpty ? nil : x[1]
                w.measuredAt = Parse.dateTime(x[2])
                if !Parse.trim(x[3]).isEmpty { w.source = Parse.trim(x[3]) }
            }
            ctx.insert(w)
        }
        summary.counts.append(("Weigh-ins", weights.count))
        if skippedFuture > 0 {
            summary.warnings.append("\(skippedFuture) weigh-in(s) dated in the future were skipped (usually a typo'd date).")
        }

        // HealthMetrics, then old step rows where there's no value yet
        var health: [String: HealthDay] = [:]
        if let rows = sheet("HealthMetrics") {
            let cols = (
                steps: column(rows, "Steps", 1), active: column(rows, "ActiveEnergy", 2),
                rhr: column(rows, "RestingHR", 3), hrv: column(rows, "HRV", 4),
                sleep: column(rows, "SleepHours", 5), ex: column(rows, "ExerciseMinutes", 6),
                bf: column(rows, "BodyFat", 7), upd: column(rows, "Updated", 8))
            for r in body(rows) {
                let iso = Parse.iso(cell(r, 0))
                if iso.isEmpty { continue }
                let h = health[iso] ?? HealthDay(iso: iso)
                h.steps = Parse.number(cell(r, cols.steps)) ?? h.steps
                h.activeEnergy = Parse.number(cell(r, cols.active)) ?? h.activeEnergy
                h.restingHR = Parse.number(cell(r, cols.rhr)) ?? h.restingHR
                h.hrv = Parse.number(cell(r, cols.hrv)) ?? h.hrv
                h.sleepHours = Parse.number(cell(r, cols.sleep)) ?? h.sleepHours
                h.exerciseMinutes = Parse.number(cell(r, cols.ex)) ?? h.exerciseMinutes
                h.bodyFat = Parse.number(cell(r, cols.bf)) ?? h.bodyFat
                h.updated = Parse.dateTime(cell(r, cols.upd)) ?? h.updated
                health[iso] = h
            }
        }
        for (iso, steps) in legacySteps {
            let h = health[iso] ?? HealthDay(iso: iso)
            if h.steps == nil { h.steps = steps }
            health[iso] = h
        }
        health.values.forEach { ctx.insert($0) }
        summary.counts.append(("Health days", health.count))

        // Favourites
        var favs = 0
        if let rows = sheet("Favourites") {
            for r in body(rows) where !Parse.trim(cell(r, 0)).isEmpty {
                let unit = Parse.trim(cell(r, 1)) == "portion" ? "portion" : "g"
                ctx.insert(Favourite(name: Parse.trim(cell(r, 0)), unit: unit,
                                     qty: Parse.number(cell(r, 2)) ?? (unit == "g" ? 100 : 1),
                                     cals: Parse.num(cell(r, 3)), pro: Parse.num(cell(r, 4)), fib: Parse.num(cell(r, 5)),
                                     added: Parse.dateTime(cell(r, 6)) ?? .now))
                favs += 1
            }
        }
        summary.counts.append(("Favourites", favs))

        // FoodMemory
        var mem = 0
        if let rows = sheet("FoodMemory") {
            for r in body(rows) where !Parse.trim(cell(r, 0)).isEmpty {
                ctx.insert(FoodMemory(key: Parse.trim(cell(r, 0)), name: cell(r, 1),
                                      unit: Parse.trim(cell(r, 2)) == "portion" ? "portion" : "g",
                                      usualQty: Parse.num(cell(r, 3), 1),
                                      cals: Parse.num(cell(r, 4)), pro: Parse.num(cell(r, 5)), fib: Parse.num(cell(r, 6)),
                                      updated: Parse.dateTime(cell(r, 7)) ?? .distantPast))
                mem += 1
            }
        }
        summary.counts.append(("Remembered foods", mem))

        // SavedMeals
        var meals = 0
        if let rows = sheet("SavedMeals") {
            for r in body(rows) where !Parse.trim(cell(r, 0)).isEmpty {
                ctx.insert(SavedMeal(name: cell(r, 0), cals: Parse.num(cell(r, 1)).rounded(),
                                     pro: round1(Parse.num(cell(r, 2))), fib: round1(Parse.num(cell(r, 3))),
                                     ingredientsJSON: cell(r, 4).isEmpty ? "[]" : cell(r, 4)))
                meals += 1
            }
        }
        summary.counts.append(("Saved meals", meals))

        // Workouts (columns found by header, like readWorkouts_)
        var workouts = 0
        if let rows = sheet("Workouts") {
            let cD = column(rows, "Date", 0), cS = column(rows, "Start", 1), cT = column(rows, "Type", 2),
                cM = column(rows, "DurationMin", 3), cK = column(rows, "Calories", 4),
                cX = column(rows, "DistanceKm", 5), cH = column(rows, "AvgHR", 6), cSrc = column(rows, "Source", 7)
            for r in body(rows) {
                let iso = Parse.iso(cell(r, cD))
                if iso.isEmpty { continue }
                let type = Parse.trim(cell(r, cT))
                ctx.insert(Workout(iso: iso, start: Parse.time(cell(r, cS)), type: type.isEmpty ? "Other" : type,
                                   mins: Parse.number(cell(r, cM)), kcal: Parse.number(cell(r, cK)),
                                   km: Parse.number(cell(r, cX)).map(round2), hr: Parse.number(cell(r, cH)),
                                   source: cell(r, cSrc).isEmpty ? "Apple Watch" : cell(r, cSrc)))
                workouts += 1
            }
        }
        summary.counts.append(("Workouts", workouts))

        // Mounjaro doses
        var doses = 0
        if let rows = sheet("Mounjaro") {
            for r in body(rows) {
                let iso = Parse.iso(cell(r, 0))
                guard !iso.isEmpty, let dose = Parse.number(cell(r, 2)) else { continue }
                let pen = Parse.number(cell(r, 5)), clicks = Parse.number(cell(r, 6))
                let both = pen != nil && clicks != nil && pen! > 0 && clicks! > 0
                let t = Parse.time(cell(r, 1))
                ctx.insert(Dose(iso: iso, time: t.isEmpty ? "08:00" : t, dose: dose,
                                site: cell(r, 3), notes: cell(r, 4),
                                pen: both ? pen : nil, clicks: both ? clicks : nil))
                doses += 1
            }
        }
        summary.counts.append(("Mounjaro doses", doses))

        // Side effects
        var effects = 0
        if let rows = sheet("SideEffects") {
            for r in body(rows) {
                let iso = Parse.iso(cell(r, 0))
                guard !iso.isEmpty, !Parse.trim(cell(r, 1)).isEmpty else { continue }
                ctx.insert(SideEffect(iso: iso, symptom: cell(r, 1),
                                      severity: cell(r, 2).isEmpty ? "Mild" : cell(r, 2), notes: cell(r, 3)))
                effects += 1
            }
        }
        summary.counts.append(("Side effects", effects))

        // Pen purchases
        var pens = 0
        if let rows = sheet("MounjaroPens") {
            for r in body(rows) {
                let iso = Parse.iso(cell(r, 0))
                guard !iso.isEmpty, let pen = Parse.number(cell(r, 1)), let price = Parse.number(cell(r, 2)) else { continue }
                ctx.insert(PenPurchase(iso: iso, pen: pen, price: price, supplier: cell(r, 3), notes: cell(r, 4)))
                pens += 1
            }
        }
        summary.counts.append(("Pen purchases", pens))

        // Latest meal plan only
        if let rows = sheet("MealPlan"), let r = body(rows).last(where: { !cell($0, 3).isEmpty }) {
            ctx.insert(MealPlanRecord(created: Parse.dateTime(cell(r, 0)) ?? .now, start: Parse.iso(cell(r, 1)),
                                      days: Int(Parse.num(cell(r, 2), 7)), planJSON: cell(r, 3),
                                      ticksJSON: cell(r, 4).isEmpty ? "[]" : cell(r, 4)))
            summary.counts.append(("Meal plan", 1))
        }

        try ctx.save()
        return summary
    }
}

func round1(_ n: Double) -> Double { (n * 10).rounded() / 10 }
func round2(_ n: Double) -> Double { (n * 100).rounded() / 100 }
