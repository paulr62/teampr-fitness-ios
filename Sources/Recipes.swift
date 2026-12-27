import SwiftUI

// Recipes are kept in the SavedMeals tab, in the same layout the web app uses:
// the meal's calories, protein and fibre are for ONE portion, and each ingredient's
// cals/pro/fib are its share of one portion. This app adds the whole-recipe amount
// (qty, unit, per) and the number of portions to each ingredient, so a recipe can be
// edited later with real amounts. Recipes made in the web app still open (as portions).

struct Recipe: Decodable, Identifiable, Hashable {
    let row: Int
    let name: String
    let cals: Double
    let pro: Double
    let fib: Double
    let ingredients: [Ingredient]
    var id: Int { row }

    struct Ingredient: Decodable, Hashable {
        let name: String
        let cals: Double?
        let pro: Double?
        let fib: Double?
        let qty: Double?
        let unit: String?
        let per: FoodItem.Per?
        let servings: Double?
    }

    var servings: Double { max(1, ingredients.first?.servings ?? 1) }

    /// Ingredients as editable items, with whole-recipe amounts.
    var items: [FoodItem] {
        ingredients.map { i in
            if let q = i.qty, let u = i.unit, let p = i.per {
                return FoodItem(name: i.name, qty: q, unit: u, per: p, origQty: q, confidence: "high", source: "recipe", row: nil)
            }
            let s = servings
            return FoodItem.quick(name: i.name, cals: (i.cals ?? 0) * s, pro: (i.pro ?? 0) * s, fib: (i.fib ?? 0) * s)
        }
    }
}

/// Builds or edits a recipe: ingredients for the whole dish, how many portions it makes.
struct RecipeEditorView: View {
    var existing: Recipe?
    var startName = ""
    var startItems: [FoodItem] = []
    var startServings: Double = 1
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var servings = 1.0
    @State private var items: [FoodItem] = []
    @State private var adding = false
    @State private var busy = false
    @State private var error: String?
    @State private var started = false

    private var total: (cals: Double, pro: Double, fib: Double) {
        items.reduce((0, 0, 0)) { ($0.0 + $1.cals, $0.1 + $1.pro, $0.2 + $1.fib) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Recipe name, e.g. Chicken curry", text: $name)
                    Stepper("Makes \(fmt(servings)) portion\(servings == 1 ? "" : "s")", value: $servings, in: 1...24, step: 1)
                }

                Section {
                    let t = total, s = max(1, servings)
                    HStack {
                        stat("\(Int((t.cals / s).rounded()))", "kcal")
                        stat(String(format: "%.0f g", t.pro / s), "protein")
                        stat(String(format: "%.1f g", t.fib / s), "fibre")
                    }
                    if servings > 1 {
                        Text("Whole recipe: \(Int(t.cals.rounded())) kcal · \(Int(t.pro.rounded())) g protein · \(String(format: "%.1f", t.fib)) g fibre")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Per portion") }

                Section {
                    ForEach($items) { $it in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Ingredient", text: $it.name).font(.headline)
                            HStack {
                                TextField("Amount", value: $it.qty, format: .number).keyboardType(.decimalPad)
                                    .frame(width: 70).textFieldStyle(.roundedBorder)
                                Text(it.unit == "g" ? "g" : (it.qty == 1 ? "portion" : "portions"))
                                Spacer()
                                Text("\(Int(it.cals.rounded())) kcal · \(String(format: "%.0f", it.pro)) g P")
                                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { items.remove(atOffsets: $0) }
                    .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                    Button { adding = true } label: { IconLabel("Add ingredients", "plus.circle.fill") }
                } header: {
                    Text("Ingredients (whole recipe)")
                } footer: {
                    Text("Add ingredients by describing them, a photo, a barcode, recent foods, favourites or your own numbers. Change an amount and the totals update. Swipe left to remove.")
                }

                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(existing == nil ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save") { save() }
                        .disabled(busy || items.isEmpty || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $adding) {
                AddFoodView(pickIngredients: { picked in
                    items.append(contentsOf: picked.map { var c = $0; c.id = UUID(); return c })
                })
            }
            .onAppear {
                guard !started else { return }
                started = true
                if let r = existing { name = r.name; servings = r.servings; items = r.items }
                else { name = startName; servings = max(1, startServings.rounded()); items = startItems }
            }
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold)).foregroundStyle(Color.brand)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private func save() {
        let s = max(1, servings)
        let t = total
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let ingredients: [[String: Any]] = items.map { it in
            var d: [String: Any] = ["name": it.name, "cals": (it.cals / s).rounded(), "pro": round1(it.pro / s),
                                    "fib": round1(it.fib / s), "qty": it.qty, "unit": it.unit,
                                    "per": ["cals": it.per.cals, "pro": it.per.pro, "fib": it.per.fib], "servings": s]
            if it.unit == "g" { d["grams"] = (it.qty / s).rounded() }
            return d
        }
        let body: [String: Any] = ["name": trimmed, "cals": (t.cals / s).rounded(), "pro": round1(t.pro / s),
                                   "fib": round1(t.fib / s), "ingredients": ingredients]
        busy = true
        error = nil
        Task {
            do {
                try await API.run("saveMealRecipe", [body])
                // Renamed: the save made a new row, so remove the old one.
                if let r = existing, r.name.lowercased() != trimmed.lowercased() {
                    try await API.run("deleteMealRecipe", [r.row])
                }
                onSaved()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

    private func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
}

/// A recipe: what one portion holds, and log some of it to a meal.
struct RecipeDetailView: View {
    let recipe: Recipe
    var onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var portions = 1.0
    @State private var meal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date()))
    @State private var day = Date()
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                Stepper("I had \(fmt(portions)) portion\(portions == 1 ? "" : "s")", value: $portions, in: 0.25...12, step: 0.25)
                Text("\(Int((recipe.cals * portions).rounded())) kcal · \(Int((recipe.pro * portions).rounded())) g protein · \(String(format: "%.1f", recipe.fib * portions)) g fibre")
                    .font(.headline).foregroundStyle(Color.brand)
                Picker("Meal", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
                DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                Button(busy ? "Adding…" : "Add to \(meal.lowercased())") { log() }.bold().disabled(busy)
                if let message { Text(message).font(.callout) }
            } header: { Text("Log it") }

            Section {
                LabeledContent("Calories", value: "\(Int(recipe.cals)) kcal")
                LabeledContent("Protein", value: String(format: "%.1f g", recipe.pro))
                LabeledContent("Fibre", value: String(format: "%.1f g", recipe.fib))
                if recipe.servings > 1 { LabeledContent("Recipe makes", value: "\(fmt(recipe.servings)) portions") }
            } header: { Text("One portion") }

            Section("Ingredients (whole recipe)") {
                ForEach(Array(recipe.items.enumerated()), id: \.offset) { _, it in
                    LabeledContent(it.name, value: it.unit == "g" ? "\(Int(it.qty)) g · \(Int(it.cals.rounded())) kcal" : "\(Int(it.cals.rounded())) kcal")
                }
            }

            Section {
                RecipeShareButton(recipe: recipe)
                AddToFreezerButton(recipe: recipe)
                Button("Edit recipe") { editing = true }
                Button("Delete recipe", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) {
            RecipeEditorView(existing: recipe) { onChanged(); dismiss() }
        }
        .confirmationDialog("Delete \(recipe.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { try? await API.run("deleteMealRecipe", [recipe.row]); onChanged(); dismiss() }
            }
        }
    }

    private func log() {
        let name = portions == 1 ? recipe.name : "\(recipe.name) (\(fmt(portions)) portions)"
        busy = true
        Task {
            do {
                try await API.run("saveFoodItems", [[["name": name, "cals": (recipe.cals * portions).rounded(),
                                                       "pro": round1(recipe.pro * portions), "fib": round1(recipe.fib * portions)]],
                                                     Parse.isoString(day), meal])
                message = "Added to \(meal.lowercased())."
            } catch {
                message = "\(error.localizedDescription)"
            }
            busy = false
        }
    }

    private func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
}

/// The Food tab: log food, and your recipes.
struct FoodTab: View {
    @State private var recipes: [Recipe] = []
    @State private var loading = false
    @State private var error: String?
    @State private var adding = false
    @State private var addMode: AddFoodView.Mode = .describe
    @State private var creating = false
    @State private var search = ""
    @State private var toast: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Four across normally, two by two at the accessibility text sizes.
    private var shortcutColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 2 : 4)
    }

    private var filtered: [Recipe] {
        let list = recipes.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return search.isEmpty ? list : list.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        Button { addMode = .describe; adding = true } label: {
                            Label("Log food", systemImage: "plus")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 54)
                                .foregroundStyle(Color.onBrand)
                                .background(Color.brand, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        LazyVGrid(columns: shortcutColumns, spacing: 10) {
                            shortcut("Search", "magnifyingglass", .search)
                            shortcut("Barcode", "barcode.viewfinder", .barcode)
                            shortcut("Photo", "camera", .photo)
                            shortcut("Drinks", "cup.and.saucer", .drinks)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                Section {
                    NavigationLink { SuggestView() } label: { IconLabel("What can I eat?", "fork.knife") }
                    NavigationLink { SuggestView(menuMode: true) } label: { IconLabel("Order from a menu (photo)", "menucard") }
                    NavigationLink { DiarySearchView() } label: { IconLabel("Search my diary", "magnifyingglass") }
                    NavigationLink { FreezerView() } label: { IconLabel("Freezer", "snowflake") }
                    NavigationLink { MealPlanView() } label: { IconLabel("Meal plan & shopping list", "cart") }
                    NavigationLink { FoodListsView() } label: { IconLabel("Favourites & remembered foods", "star") }
                } footer: {
                    if let toast { Text(toast).foregroundStyle(Color.brand) }
                }

                Section {
                    Button { creating = true } label: { IconLabel("New recipe", "square.and.pencil") }
                    NavigationLink { RecipeLibraryView { Task { await load() } } } label: {
                        Label("Recipe library: fakeaways, treats, family meals", systemImage: "books.vertical")
                    }
                    NavigationLink { RecipePhotoImportView { Task { await load() } } } label: {
                        Label("Import a recipe from a photo", systemImage: "camera.viewfinder")
                    }
                    NavigationLink { RecipeImportView(onSavedRecipe: { Task { await load() } }) } label: {
                        Label("Import a recipe from a website", systemImage: "link")
                    }
                    if loading && recipes.isEmpty { HStack { ProgressView(); Text("Loading recipes…") } }
                    if let error { Text(error).foregroundStyle(.orange) }
                    if !loading && recipes.isEmpty && error == nil {
                        Text("No recipes yet. Build one from its ingredients, and it's ready to log in one tap.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { r in
                        NavigationLink {
                            RecipeDetailView(recipe: r) { Task { await load() } }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.name)
                                    Text("\(Int(r.pro)) g protein · \(String(format: "%.1f", r.fib)) g fibre\(r.servings > 1 ? " · makes \(Int(r.servings))" : "")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int(r.cals))").font(.headline).foregroundStyle(Color.brand)
                                Text("kcal").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("My recipes")
                } footer: {
                    if !recipes.isEmpty { Text("Calories are per portion.") }
                }
            }
            .brandedList()
            .navigationTitle("Food")
            .searchable(text: $search, prompt: "Search recipes")
            .refreshable { await load() }
            .task { if recipes.isEmpty { await load() } }
            .sheet(isPresented: $adding) {
                AddFoodView(iso: Parse.isoString(Date()), meal: FoodRules.mealFromTime(DateFormatter.hm.string(from: Date())), mode: addMode) {
                    toast = "Added to today's diary."
                }
            }
            .sheet(isPresented: $creating) {
                RecipeEditorView { Task { await load() } }
            }
        }
    }

    private func shortcut(_ title: String, _ symbol: String, _ mode: AddFoodView.Mode) -> some View {
        Button { addMode = mode; adding = true } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).scaledFont(20, weight: .medium, relativeTo: .title3).foregroundStyle(Color.brand)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color.brandCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            recipes = try await API.call("getSavedMeals", as: [Recipe].self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
