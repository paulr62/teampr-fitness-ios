import Foundation
import SwiftData

// On-phone database. Each model mirrors one tab of the MyFitnessApp_Database
// Google Sheet, so every calculation from the web app can be ported as-is.
// Days are stored as "yyyy-MM-dd" strings (local calendar day), times as "HH:mm".

/// UserProfile tab, row 2 (A2:P2). There is only ever one.
@Model final class Profile {
    var feet: Double = 0
    var inches: Double = 0
    var gender: String = ""
    var activity: Double = 1.2
    var startWeight: Double?
    var weightLbs: Double = 0
    var storedCals: Double = 2000
    var storedPro: Double = 150
    var storedFib: Double = 30
    var age: Double = 0
    var goalWeight: Double?
    var deficit: Double = 500
    var maintenance: Double?
    var maintenanceSource: String = ""
    /// "sedentary" (default), "above" or "off"
    var exerciseMode: String = "sedentary"
    var exercisePct: Double = 100

    init() {}
}

/// DailyLog: Date | Time | Food | Calories | Protein | Fiber | Steps | Meal | Grams
@Model final class FoodEntry {
    var iso: String
    var time: String
    var name: String
    var cals: Int
    var pro: Double
    var fib: Double
    var meal: String
    var grams: Int?
    var created: Date

    init(iso: String, time: String, name: String, cals: Int, pro: Double, fib: Double,
         meal: String, grams: Int?, created: Date = .now) {
        self.iso = iso; self.time = time; self.name = name; self.cals = cals
        self.pro = pro; self.fib = fib; self.meal = meal; self.grams = grams; self.created = created
    }
}

/// WeightHistory: Date | Weight (lbs). One per day; the last one for a day wins.
@Model final class WeighIn {
    var iso: String
    var lbs: Double
    var source: String
    /// From the Bluetooth scale: plain impedance in ohms, Lefu's encoded impedance
    /// (kept so readings can be recalculated later), and when it was taken.
    var impedance: Double?
    var impedanceEncoded: String?
    var measuredAt: Date?
    /// Body fat % worked out by the app's calibrated formula.
    var bodyFat: Double?

    init(iso: String, lbs: Double, source: String = "import") {
        self.iso = iso; self.lbs = lbs; self.source = source
    }
}

/// HealthMetrics: Date | Steps | ActiveEnergy | RestingHR | HRV | SleepHours | ExerciseMinutes | BodyFat | Updated
@Model final class HealthDay {
    var iso: String
    var steps: Double?
    var activeEnergy: Double?
    var restingHR: Double?
    var hrv: Double?
    var sleepHours: Double?
    var exerciseMinutes: Double?
    var bodyFat: Double?
    var updated: Date

    init(iso: String, updated: Date = .now) {
        self.iso = iso; self.updated = updated
    }
}

/// Favourites: Name | Unit | Qty | Cals | Pro | Fib | Added (values per 100 g or per portion)
@Model final class Favourite {
    var name: String
    var unit: String
    var qty: Double
    var cals: Double
    var pro: Double
    var fib: Double
    var added: Date

    init(name: String, unit: String, qty: Double, cals: Double, pro: Double, fib: Double, added: Date = .now) {
        self.name = name; self.unit = unit; self.qty = qty
        self.cals = cals; self.pro = pro; self.fib = fib; self.added = added
    }
}

/// FoodMemory: Key | Name | Unit | UsualQty | Cals | Pro | Fib | Updated
@Model final class FoodMemory {
    var key: String
    var name: String
    var unit: String
    var usualQty: Double
    var cals: Double
    var pro: Double
    var fib: Double
    var updated: Date

    init(key: String, name: String, unit: String, usualQty: Double,
         cals: Double, pro: Double, fib: Double, updated: Date = .now) {
        self.key = key; self.name = name; self.unit = unit; self.usualQty = usualQty
        self.cals = cals; self.pro = pro; self.fib = fib; self.updated = updated
    }
}

/// SavedMeals: MealName | TotalCals | TotalPro | TotalFib | IngredientsJSON
@Model final class SavedMeal {
    var name: String
    var cals: Double
    var pro: Double
    var fib: Double
    var ingredientsJSON: String

    init(name: String, cals: Double, pro: Double, fib: Double, ingredientsJSON: String) {
        self.name = name; self.cals = cals; self.pro = pro; self.fib = fib
        self.ingredientsJSON = ingredientsJSON
    }
}

/// Workouts: Date | Start | Type | DurationMin | Calories | DistanceKm | AvgHR | Source
@Model final class Workout {
    var iso: String
    var start: String
    var type: String
    var mins: Double?
    var kcal: Double?
    var km: Double?
    var hr: Double?
    var source: String

    init(iso: String, start: String, type: String, mins: Double?, kcal: Double?,
         km: Double?, hr: Double?, source: String) {
        self.iso = iso; self.start = start; self.type = type; self.mins = mins
        self.kcal = kcal; self.km = km; self.hr = hr; self.source = source
    }
}

/// Mounjaro: Date | Time | Dose (mg) | Site | Notes | Pen (mg) | Clicks
@Model final class Dose {
    var iso: String
    var time: String
    var dose: Double
    var site: String
    var notes: String
    var pen: Double?
    var clicks: Double?

    init(iso: String, time: String, dose: Double, site: String, notes: String, pen: Double?, clicks: Double?) {
        self.iso = iso; self.time = time; self.dose = dose; self.site = site
        self.notes = notes; self.pen = pen; self.clicks = clicks
    }
}

/// SideEffects: Date | Symptom | Severity | Notes
@Model final class SideEffect {
    var iso: String
    var symptom: String
    var severity: String
    var notes: String

    init(iso: String, symptom: String, severity: String, notes: String) {
        self.iso = iso; self.symptom = symptom; self.severity = severity; self.notes = notes
    }
}

/// MounjaroPens: Date | Pen (mg) | Price (£) | Supplier | Notes
@Model final class PenPurchase {
    var iso: String
    var pen: Double
    var price: Double
    var supplier: String
    var notes: String

    init(iso: String, pen: Double, price: Double, supplier: String, notes: String) {
        self.iso = iso; self.pen = pen; self.price = price; self.supplier = supplier; self.notes = notes
    }
}

/// MealPlan: Created | Start | Days | PlanJSON | TicksJSON. Only the latest plan matters.
@Model final class MealPlanRecord {
    var created: Date
    var start: String
    var days: Int
    var planJSON: String
    var ticksJSON: String

    init(created: Date, start: String, days: Int, planJSON: String, ticksJSON: String) {
        self.created = created; self.start = start; self.days = days
        self.planJSON = planJSON; self.ticksJSON = ticksJSON
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Profile.self, FoodEntry.self, WeighIn.self, HealthDay.self, Favourite.self,
        FoodMemory.self, SavedMeal.self, Workout.self, Dose.self, SideEffect.self,
        PenPurchase.self, MealPlanRecord.self, CalibrationPair.self
    ]
}
