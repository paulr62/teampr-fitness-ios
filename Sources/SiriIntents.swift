import AppIntents
import SwiftData

// Siri and Shortcuts actions. Each runs without opening the app and answers out loud.
// Wording stays neutral (nothing about medication), as Siri can speak it aloud.

private func litres(_ ml: Double) -> String { String(format: "%.1f litres", ml / 1000) }

struct LogWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Add water"
    static var description = IntentDescription("Adds water to today in PR Weight and Fitness.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Amount (ml)", default: 250, inclusiveRange: (25, 3000)) var ml: Int

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$ml) ml of water") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let today = Parse.isoString(Date())
        try await API.run("addWater", [ml, today])
        let d = try await API.call("getUserData", [today], as: UserData.self)
        WidgetBridge.publish(d, iso: today)
        let have = d.water?.ml ?? 0, want = d.water?.target ?? 2500
        let text = "Added \(ml) ml. That's \(litres(have)) of \(litres(want)) today."
        return .result(dialog: "\(text)")
    }
}

struct CaloriesLeftIntent: AppIntent {
    static var title: LocalizedStringResource = "Calories left today"
    static var description = IntentDescription("Tells you how many calories you have left today, with protein and water.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let today = Parse.isoString(Date())
        let d = try await API.call("getUserData", [today], as: UserData.self)
        WidgetBridge.publish(d, iso: today)
        let left = Int((d.dayTarget - d.consumedCalories).rounded())
        let head = left >= 0 ? "You've \(left.formatted()) calories left today." : "You're \((-left).formatted()) calories over today."
        let pro = "Protein \(Int(d.consumedProtein)) of \(Int(d.targetProtein ?? 0)) grams"
        let water = "water \(litres(d.water?.ml ?? 0)) of \(litres(d.water?.target ?? 2500))."
        let text = "\(head) \(pro), \(water)"
        return .result(value: left, dialog: "\(text)")
    }
}

enum WeightUnitChoice: String, AppEnum {
    case pounds, kilograms, stone
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Unit"
    static var caseDisplayRepresentations: [WeightUnitChoice: DisplayRepresentation] = [
        .pounds: "pounds", .kilograms: "kilograms", .stone: "stone (e.g. 15.5)",
    ]
}

struct LogWeightIntent: AppIntent {
    static var title: LocalizedStringResource = "Log weight"
    static var description = IntentDescription("Saves today's weigh-in in PR Weight and Fitness.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Weight") var weight: Double
    @Parameter(title: "Unit", default: .pounds) var unit: WeightUnitChoice

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$weight) \(\.$unit)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lbs: Double
        switch unit {
        case .pounds: lbs = weight
        case .kilograms: lbs = weight * 2.20462
        case .stone: lbs = weight * 14
        }
        guard lbs >= 50 && lbs <= 1000 else { throw APIError.unreadable("That weight doesn't look right.") }
        let v = (lbs * 10).rounded() / 10
        let today = Parse.isoString(Date())
        try await API.run("saveWeight", [v, today])
        let ctx = AppData.container.mainContext
        try? HealthIngest.upsertWeight(today, lbs: v, ctx, source: "siri")
        try? ctx.save()
        HealthSync.shared.saveWeighIn(lbs: v, bodyFat: nil)
        if let d = try? await API.call("getUserData", [today], as: UserData.self) { WidgetBridge.publish(d, iso: today) }
        let text = "Saved \(Units.w(v)) for today."
        return .result(dialog: "\(text)")
    }
}

// MARK: Recipes

struct RecipeEntity: AppEntity {
    let id: String
    let name: String
    let cals: Double
    let pro: Double
    let fib: Double

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Recipe"
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(Int(cals)) kcal a portion")
    }
    static var defaultQuery = RecipeQuery()
}

struct RecipeQuery: EntityStringQuery {
    @MainActor
    private func all() async throws -> [RecipeEntity] {
        try await API.call("getSavedMeals", as: [Recipe].self).map {
            RecipeEntity(id: $0.name, name: $0.name, cals: $0.cals, pro: $0.pro, fib: $0.fib)
        }
    }
    func entities(for identifiers: [String]) async throws -> [RecipeEntity] {
        try await all().filter { identifiers.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [RecipeEntity] {
        try await all().filter { $0.name.localizedCaseInsensitiveContains(string) }
    }
    func suggestedEntities() async throws -> [RecipeEntity] { try await all() }
}

enum MealChoice: String, AppEnum {
    case breakfast = "Breakfast", lunch = "Lunch", dinner = "Dinner", snacks = "Snacks"
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
    static var caseDisplayRepresentations: [MealChoice: DisplayRepresentation] = [
        .breakfast: "breakfast", .lunch: "lunch", .dinner: "dinner", .snacks: "snacks",
    ]

    /// A sensible meal for the time of day.
    static var now: MealChoice {
        switch Calendar.current.component(.hour, from: Date()) {
        case ..<11: return .breakfast
        case 11..<15: return .lunch
        case 17..<22: return .dinner
        default: return .snacks
        }
    }
}

struct LogRecipeIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a recipe"
    static var description = IntentDescription("Logs one of your saved recipes to today, e.g. your usual breakfast.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Recipe") var recipe: RecipeEntity
    @Parameter(title: "Meal") var meal: MealChoice?
    @Parameter(title: "Portions", default: 1, inclusiveRange: (0.25, 10)) var portions: Double

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$portions) of \(\.$recipe) to \(\.$meal)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = (meal ?? .now).rawValue
        let item: [String: Any] = ["name": portions == 1 ? recipe.name : "\(recipe.name) × \(portions.formatted())",
                                   "cals": (recipe.cals * portions).rounded(), "pro": recipe.pro * portions, "fib": recipe.fib * portions]
        let today = Parse.isoString(Date())
        try await API.run("saveFoodItems", [[item], today, m])
        var left = ""
        if let d = try? await API.call("getUserData", [today], as: UserData.self) {
            WidgetBridge.publish(d, iso: today)
            left = " You've \(Int((d.dayTarget - d.consumedCalories).rounded()).formatted()) calories left."
        }
        let text = "Logged \(recipe.name) to \(m.lowercased()), \(Int((recipe.cals * portions).rounded())) calories.\(left)"
        return .result(dialog: "\(text)")
    }
}

// MARK: Food by voice

struct LoggedFood: Decodable {
    let meal: String
    let cals: Double
    let items: [Item]
    struct Item: Decodable { let name: String; let cals: Double }
}

struct LogFoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Log food"
    static var description = IntentDescription("Say what you ate, e.g. two eggs and a slice of toast. The AI works out the calories and logs it.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "What did you eat?", requestValueDialog: "What did you eat?") var food: String
    @Parameter(title: "Meal") var meal: MealChoice?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$food) to \(\.$meal)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let today = Parse.isoString(Date())
        let r = try await API.call("logFoodText", [food, (meal ?? .now).rawValue, today], as: LoggedFood.self)
        var left = ""
        if let d = try? await API.call("getUserData", [today], as: UserData.self) {
            WidgetBridge.publish(d, iso: today)
            left = " You've \(Int((d.dayTarget - d.consumedCalories).rounded()).formatted()) left today."
        }
        let names = r.items.map(\.name).joined(separator: ", ")
        let text = "Logged \(names) to \(r.meal.lowercased()), \(Int(r.cals)) calories.\(left)"
        return .result(dialog: "\(text)")
    }
}
