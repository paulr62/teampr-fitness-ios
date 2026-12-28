import SwiftUI
import PhotosUI

// MARK: - Shapes

struct SuggestResult: Decodable {
    let summary: String
    let suggestions: [Suggestion]
    let remaining: Remaining
    let meal: String
    struct Suggestion: Decodable, Identifiable {
        let name: String
        let kind: String
        let `where`: String?
        let description: String
        let cals: Double
        let pro: Double
        let fib: Double
        let why: String?
        var id: String { name + description }
    }
    struct Remaining: Decodable { let cals: Double; let pro: Double; let fib: Double }
}

struct MealPlan: Decodable {
    let id: String
    let start: String
    let summary: String
    let targets: Targets?
    let days: [Day]
    let shopping: [Aisle]
    let tips: [String]?
    let ticks: [String]?
    struct Targets: Decodable { let cals: Double; let pro: Double; let fib: Double }
    struct Day: Decodable, Identifiable {
        let date: String
        let meals: [Meal]
        let cals: Double
        let pro: Double
        let fib: Double
        var id: String { date }
    }
    struct Meal: Decodable, Identifiable {
        let meal: String
        let name: String
        let description: String?
        let cals: Double
        let pro: Double
        let fib: Double
        var id: String { meal + name }
    }
    struct Aisle: Decodable, Identifiable {
        let aisle: String
        let items: [Item]
        var id: String { aisle }
    }
    struct Item: Decodable { let name: String; let qty: String? }
}

struct RecipeResult: Decodable {
    let name: String
    let url: String
    let servings: Double
    let ingredients: [Ingredient]
    let total: Total
    let source: String?
    struct Ingredient: Decodable, Identifiable {
        let name: String
        let grams: Double
        let cals: Double
        let pro: Double
        let fib: Double
        var id: String { name }
    }
    struct Total: Decodable { let cals: Double; let pro: Double; let fib: Double }
}

struct SavedMealRow: Decodable, Identifiable {
    let row: Int
    let name: String
    let cals: Double
    let pro: Double
    let fib: Double
    var id: Int { row }
}

private func logItems(_ items: [[String: Any]], meal: String, iso: String = Parse.isoString(Date())) async throws {
    try await API.run("saveFoodItems", [items, iso, meal])
}

// MARK: - What can I eat?

struct SuggestView: View {
    /// Opens straight on the menu photo: "Order from a menu".
    var menuMode = false
    @State private var showCamera = false
    @State private var meal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date()))
    @State private var prefs = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var menuPhoto: UIImage?
    @State private var result: SuggestResult?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                if menuMode {
                    Button { showCamera = true } label: { Label("Take a photo of the menu", systemImage: "camera") }
                }
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(menuPhoto == nil ? (menuMode ? "Choose a menu photo" : "Add a photo of a menu (optional)") : "Menu photo added ✓",
                          systemImage: "menucard")
                }
                if let menuPhoto {
                    Image(uiImage: menuPhoto).resizable().scaledToFit().frame(maxHeight: 160)
                }
                Picker("Meal", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
                TextField(menuMode ? "Anything you fancy or want to avoid?" : "Anything you fancy or want to avoid?", text: $prefs, axis: .vertical)
                Button(menuMode ? "What should I order?" : "Suggest") { suggest() }.disabled(busy || (menuMode && menuPhoto == nil))
            } footer: {
                Text(menuMode
                     ? "Picks the best dishes on the menu for what you've got left today, with simple changes to ask for. Calories are estimates."
                     : "Uses what you've got left today, your favourites and the foods you eat most.")
            }
            if busy { HStack { ProgressView(); Text("Thinking…") } }
            if let message { Text(message).foregroundStyle(.secondary) }
            if let r = result {
                Section {
                    Text(r.summary)
                    AIEngineNote(job: "suggestMeals")
                    Text("Left today: \(Int(r.remaining.cals)) kcal, \(Int(r.remaining.pro)) g protein, \(Int(r.remaining.fib)) g fibre")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(r.suggestions) { s in
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.name).font(.headline)
                            if let w = s.where, !w.isEmpty { Text(w).font(.caption).foregroundStyle(.secondary) }
                            Text(s.description).font(.callout)
                            Text("\(Int(s.cals)) kcal · \(Int(s.pro)) g protein · \(String(format: "%.1f", s.fib)) g fibre")
                                .font(.caption).monospacedDigit()
                            if let why = s.why { Text(why).font(.caption).foregroundStyle(.brand) }
                        }
                        Button("Log this to \(r.meal.lowercased())") {
                            Task {
                                do {
                                    try await logItems([["name": s.name, "cals": s.cals, "pro": s.pro, "fib": s.fib]], meal: r.meal)
                                    message = "Logged \(s.name)."
                                } catch { message = error.localizedDescription }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(menuMode ? "Order from a menu" : "What can I eat?")
        .onChange(of: photoItem) { _, item in
            Task {
                if let d = try? await item?.loadTransferable(type: Data.self) {
                    menuPhoto = UIImage(data: d)
                    if menuMode { suggest() }
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in menuPhoto = img; suggest() }.ignoresSafeArea()
        }
    }

    private func suggest() {
        busy = true
        message = nil
        var req: [String: Any] = ["meal": meal, "prefs": prefs, "date": Parse.isoString(Date())]
        if let img = menuPhoto, let jpeg = img.resizedJPEG(maxSide: 1600) {
            req["image"] = "data:image/jpeg;base64," + jpeg.base64EncodedString()
            req["mimeType"] = "image/jpeg"
        }
        Task {
            do { result = try await API.call("suggestMeals", [req], as: SuggestResult.self) }
            catch { message = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - Meal plan and shopping list

struct MealPlanView: View {
    @State private var plan: MealPlan?
    @State private var ticks: Set<String> = []
    @State private var days = 7
    @State private var prefs = ""
    @State private var busy = false
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                Stepper("\(days) days", value: $days, in: 3...7)
                TextField("Preferences (e.g. batch cook, no fish)", text: $prefs, axis: .vertical)
                Button(plan == nil ? "Make a plan" : "Make a new plan") { create() }.disabled(busy)
                if busy { HStack { ProgressView(); Text("Planning… this can take a minute") } }
                if let error { Text(error).foregroundStyle(.red) }
            }
            if let p = plan {
                Section { Text(p.summary) }
                ForEach(p.days) { d in
                    Section {
                        ForEach(d.meals) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(m.meal): \(m.name)").bold()
                                if let desc = m.description { Text(desc).font(.callout) }
                                Text("\(Int(m.cals)) kcal · \(Int(m.pro)) g protein").font(.caption).foregroundStyle(.secondary)
                            }
                            .swipeActions {
                                Button("Log") {
                                    Task { try? await logItems([["name": m.name, "cals": m.cals, "pro": m.pro, "fib": m.fib]], meal: m.meal) }
                                }.tint(.brand)
                            }
                        }
                    } header: {
                        Text("\(dayName(d.date)) · \(Int(d.cals)) kcal · \(Int(d.pro)) g protein")
                    }
                }
                ForEach(Array(p.shopping.enumerated()), id: \.offset) { ai, aisle in
                    Section("🛒 \(aisle.aisle)") {
                        ForEach(Array(aisle.items.enumerated()), id: \.offset) { ii, item in
                            let key = "\(ai):\(ii)"
                            Button { toggle(key) } label: {
                                HStack {
                                    Image(systemName: ticks.contains(key) ? "checkmark.circle.fill" : "circle")
                                    Text(item.name).strikethrough(ticks.contains(key)).foregroundStyle(.primary)
                                    Spacer()
                                    Text(item.qty ?? "").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if let tips = p.tips, !tips.isEmpty {
                    Section("Prep tips") { ForEach(tips, id: \.self) { Text($0) } }
                }
            } else if loaded {
                Text("No plan yet.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Meal plan")
        .task {
            if !loaded {
                plan = try? await API.call("getMealPlan", as: MealPlan?.self)
                ticks = Set(plan?.ticks ?? [])
                loaded = true
            }
        }
    }

    private func create() {
        busy = true
        error = nil
        Task {
            do {
                plan = try await API.call("createMealPlan", [["days": days, "prefs": prefs]], as: MealPlan.self)
                ticks = []
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func toggle(_ key: String) {
        if ticks.contains(key) { ticks.remove(key) } else { ticks.insert(key) }
        guard let id = plan?.id else { return }
        let list = Array(ticks)
        Task { try? await API.run("saveShoppingTicks", [id, list]) }
    }

    private func dayName(_ iso: String) -> String {
        Parse.isoDate(iso)?.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) ?? iso
    }
}

// MARK: - Recipe import

struct RecipeImportView: View {
    var onSavedRecipe: () -> Void = {}
    @State private var url = ""
    @State private var editing = false
    @State private var recipe: RecipeResult?
    @State private var eaten = 1.0
    @State private var meal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date()))
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                TextField("Recipe link (https://…)", text: $url).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import") { load() }.disabled(busy || !url.hasPrefix("http"))
                if busy { ProgressView() }
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            if let r = recipe {
                Section {
                    Text(r.name).font(.headline)
                    Text("Makes \(fmt(r.servings)) · whole recipe \(Int(r.total.cals)) kcal, \(Int(r.total.pro)) g protein")
                        .font(.caption)
                    Stepper("I had \(fmt(eaten)) serving\(eaten == 1 ? "" : "s")", value: $eaten, in: 0.25...r.servings, step: 0.25)
                    let f = eaten / max(1, r.servings)
                    Text("= \(Int(r.total.cals * f)) kcal · \(Int(r.total.pro * f)) g protein · \(String(format: "%.1f", r.total.fib * f)) g fibre")
                    Picker("Meal", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
                    Button("Log it") {
                        let f = eaten / max(1, r.servings)
                        act("Logged.") {
                            try await logItems([["name": "\(r.name) (\(fmt(eaten)) serving\(eaten == 1 ? "" : "s"))",
                                                 "cals": (r.total.cals * f).rounded(), "pro": round1(r.total.pro * f),
                                                 "fib": round1(r.total.fib * f)]], meal: meal)
                        }
                    }
                    Button("Check and save as a recipe") { editing = true }
                    Button("Save as a meal (per serving)") {
                        let s = max(1, r.servings)
                        let ingredients = r.ingredients.map { ["name": $0.name, "grams": $0.grams / s, "cals": $0.cals / s,
                                                               "pro": $0.pro / s, "fib": $0.fib / s] as [String: Any] }
                        act("Saved to your meals.") {
                            try await API.run("saveMealRecipe", [["name": r.name, "cals": r.total.cals / s,
                                                                  "pro": r.total.pro / s, "fib": r.total.fib / s,
                                                                  "ingredients": ingredients]])
                        }
                    }
                }
                Section("Ingredients (whole recipe)") {
                    ForEach(r.ingredients) { i in
                        LabeledContent(i.name, value: "\(Int(i.cals)) kcal")
                    }
                }
            }
        }
        .navigationTitle("Import a recipe")
        .sheet(isPresented: $editing) {
            if let r = recipe {
                RecipeEditorView(startName: r.name, startItems: r.ingredients.map { i in
                    if i.grams > 0 {
                        let f = 100 / i.grams
                        return FoodItem(name: i.name, qty: i.grams.rounded(), unit: "g",
                                        per: .init(cals: i.cals * f, pro: i.pro * f, fib: i.fib * f),
                                        origQty: i.grams, confidence: "medium", source: "recipe", row: nil)
                    }
                    return FoodItem.quick(name: i.name, cals: i.cals, pro: i.pro, fib: i.fib)
                }, startServings: r.servings) { message = "Saved to your recipes."; onSavedRecipe() }
            }
        }
    }

    private func load() {
        busy = true
        message = nil
        Task {
            do {
                recipe = try await API.call("importRecipe", [url], as: RecipeResult.self)
                eaten = 1
            } catch { message = error.localizedDescription }
            busy = false
        }
    }

    private func act(_ done: String, _ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); message = done } catch { message = error.localizedDescription }
        }
    }

    private func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
}

// MARK: - Saved meals, favourites, remembered foods

struct SavedMealsView: View {
    @State private var meals: [SavedMealRow] = []
    @State private var meal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date()))
    @State private var message: String?

    var body: some View {
        List {
            Picker("Log to", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
            if let message { Text(message).foregroundStyle(.secondary) }
            ForEach(meals) { m in
                Button {
                    Task {
                        do {
                            try await logItems([["name": m.name, "cals": m.cals, "pro": m.pro, "fib": m.fib]], meal: meal)
                            message = "Logged \(m.name)."
                        } catch { message = error.localizedDescription }
                    }
                } label: {
                    LabeledContent(m.name, value: "\(Int(m.cals)) kcal")
                }
                .swipeActions {
                    Button(role: .destructive) {
                        Task { try? await API.run("deleteMealRecipe", [m.row]); await load() }
                    } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .navigationTitle("Saved meals")
        .task { await load() }
    }

    private func load() async {
        meals = (try? await API.call("getSavedMeals", as: [SavedMealRow].self)) ?? []
    }
}

struct FoodListsView: View {
    @State private var favourites: [FoodItem] = []
    @State private var memory: [FoodItem] = []

    var body: some View {
        List {
            Section {
                ForEach(favourites) { f in
                    LabeledContent(f.name, value: "\(Int(f.per.cals)) kcal per \(f.unit == "g" ? "100 g" : "portion")")
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { try? await API.run("deleteFavorite", [f.row ?? 0, f.name]); await load() }
                            } label: { Label("Remove", systemImage: "star.slash") }
                        }
                }
            } header: { Text("Favourites") }
            Section {
                ForEach(memory) { m in
                    LabeledContent(m.name, value: m.unit == "g" ? "\(Int(m.qty)) g usual" : "1 portion")
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { try? await API.run("forgetFood", [m.name]); await load() }
                            } label: { Label("Forget", systemImage: "trash") }
                        }
                }
            } header: { Text("Remembered portions") } footer: {
                Text("Learned from your corrections. The AI uses these in future estimates. Swipe to forget one.")
            }
        }
        .navigationTitle("Favourites & memory")
        .task { await load() }
    }

    private func load() async {
        favourites = (try? await API.call("getFavorites", as: [FoodItem].self)) ?? []
        memory = (try? await API.call("getFoodMemory", as: [FoodItem].self)) ?? []
    }
}

extension DateFormatter {
    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm"
        return f
    }()
}
