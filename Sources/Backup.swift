import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Backups are written in the same tab/column layout as the Google Sheet, as
/// JSON, so restoring one goes through exactly the same importer.
struct BackupFile: Codable {
    var format = "teampr-fitness-backup"
    var version = 1
    var exported: Date
    var sheets: [String: [[String]]]
}

@MainActor
enum Backup {

    static func makeWorkbook(_ ctx: ModelContext) throws -> Workbook {
        func s(_ d: Double?) -> String {
            guard let d else { return "" }
            return d == d.rounded() ? String(Int(d)) : String(d)
        }
        func t(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
        var book: Workbook = [:]

        let p = try ctx.fetch(FetchDescriptor<Profile>()).first ?? Profile()
        book["UserProfile"] = [
            ["Feet", "Inches", "Gender", "Activity", "Start Weight", "Weight (lbs)", "Calorie Target", "Protein Target",
             "Fiber Target", "Age", "Goal Weight (lbs)", "Daily Deficit (kcal)", "Maintenance (est.)", "Maintenance Source",
             "Exercise Calories (sedentary/above/off)", "Exercise Calories %"],
            [s(p.feet), s(p.inches), p.gender, s(p.activity), s(p.startWeight), s(p.weightLbs), s(p.storedCals),
             s(p.storedPro), s(p.storedFib), s(p.age), s(p.goalWeight), s(p.deficit), s(p.maintenance),
             p.maintenanceSource, p.exerciseMode, s(p.exercisePct)]
        ]

        let foods = try ctx.fetch(FetchDescriptor<FoodEntry>(sortBy: [SortDescriptor(\.iso), SortDescriptor(\.time)]))
        book["DailyLog"] = [["Date", "Time", "Food", "Calories", "Protein", "Fiber", "Steps", "Meal", "Grams"]]
            + foods.map { [$0.iso, $0.time, $0.name, String($0.cals), s($0.pro), s($0.fib), "0", $0.meal,
                           $0.grams.map(String.init) ?? ""] }

        let weights = try ctx.fetch(FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\.iso)]))
        book["WeightHistory"] = [["Date", "Weight", "Impedance", "ImpedanceEnc", "MeasuredAt", "Source"]]
            + weights.map { [$0.iso, s($0.lbs), s($0.impedance), $0.impedanceEncoded ?? "",
                             $0.measuredAt.map(t) ?? "", $0.source] }

        let health = try ctx.fetch(FetchDescriptor<HealthDay>(sortBy: [SortDescriptor(\.iso)]))
        book["HealthMetrics"] = [["Date", "Steps", "ActiveEnergy", "RestingHR", "HRV", "SleepHours", "ExerciseMinutes", "BodyFat", "Updated"]]
            + health.map { [$0.iso, s($0.steps), s($0.activeEnergy), s($0.restingHR), s($0.hrv), s($0.sleepHours),
                            s($0.exerciseMinutes), s($0.bodyFat), t($0.updated)] }

        let favs = try ctx.fetch(FetchDescriptor<Favourite>())
        book["Favourites"] = [["Name", "Unit", "Qty", "Cals", "Pro", "Fib", "Added"]]
            + favs.map { [$0.name, $0.unit, s($0.qty), s($0.cals), s($0.pro), s($0.fib), t($0.added)] }

        let mem = try ctx.fetch(FetchDescriptor<FoodMemory>())
        book["FoodMemory"] = [["Key", "Name", "Unit", "UsualQty", "Cals", "Pro", "Fib", "Updated"]]
            + mem.map { [$0.key, $0.name, $0.unit, s($0.usualQty), s($0.cals), s($0.pro), s($0.fib), t($0.updated)] }

        let meals = try ctx.fetch(FetchDescriptor<SavedMeal>())
        book["SavedMeals"] = [["MealName", "TotalCals", "TotalPro", "TotalFib", "IngredientsJSON"]]
            + meals.map { [$0.name, s($0.cals), s($0.pro), s($0.fib), $0.ingredientsJSON] }

        let workouts = try ctx.fetch(FetchDescriptor<Workout>(sortBy: [SortDescriptor(\.iso)]))
        book["Workouts"] = [["Date", "Start", "Type", "DurationMin", "Calories", "DistanceKm", "AvgHR", "Source"]]
            + workouts.map { [$0.iso, $0.start, $0.type, s($0.mins), s($0.kcal), s($0.km), s($0.hr), $0.source] }

        let doses = try ctx.fetch(FetchDescriptor<Dose>(sortBy: [SortDescriptor(\.iso), SortDescriptor(\.time)]))
        book["Mounjaro"] = [["Date", "Time", "Dose (mg)", "Site", "Notes", "Pen (mg)", "Clicks"]]
            + doses.map { [$0.iso, $0.time, s($0.dose), $0.site, $0.notes, s($0.pen), s($0.clicks)] }

        let fx = try ctx.fetch(FetchDescriptor<SideEffect>(sortBy: [SortDescriptor(\.iso)]))
        book["SideEffects"] = [["Date", "Symptom", "Severity", "Notes"]]
            + fx.map { [$0.iso, $0.symptom, $0.severity, $0.notes] }

        let pens = try ctx.fetch(FetchDescriptor<PenPurchase>(sortBy: [SortDescriptor(\.iso)]))
        book["MounjaroPens"] = [["Date", "Pen (mg)", "Price (£)", "Supplier", "Notes"]]
            + pens.map { [$0.iso, s($0.pen), s($0.price), $0.supplier, $0.notes] }

        let plans = try ctx.fetch(FetchDescriptor<MealPlanRecord>(sortBy: [SortDescriptor(\.created)]))
        book["MealPlan"] = [["Created", "Start", "Days", "PlanJSON", "TicksJSON"]]
            + plans.map { [t($0.created), $0.start, String($0.days), $0.planJSON, $0.ticksJSON] }

        return book
    }

    static func encode(_ ctx: ModelContext) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(BackupFile(exported: .now, sheets: try makeWorkbook(ctx)))
    }

    static func decode(_ data: Data) throws -> Workbook {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file = try dec.decode(BackupFile.self, from: data)
        guard file.format == "teampr-fitness-backup" else { throw ImportError.unreadable("it isn't a PR Weight and Fitness backup") }
        return file.sheets
    }
}

/// A backup as a file the share sheet / Files app can save.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
