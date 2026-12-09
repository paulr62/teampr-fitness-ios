import SwiftUI

/// Starter recipes. Nutrition is per 100 g of each ingredient, from typical UK
/// values; check against your own brands when you copy one into your recipes.
enum RecipeLibrary {
    struct Ing: Hashable {
        let name: String
        let grams: Double
        let kcal: Double, pro: Double, fib: Double   // per 100 g
    }
    struct Item: Identifiable, Hashable {
        let id: String
        let name: String
        let category: String
        let serves: Int
        let minutes: Int
        let ingredients: [Ing]
        let method: [String]

        var total: (cals: Double, pro: Double, fib: Double) {
            ingredients.reduce((0, 0, 0)) { ($0.0 + $1.kcal * $1.grams / 100, $0.1 + $1.pro * $1.grams / 100, $0.2 + $1.fib * $1.grams / 100) }
        }
        var perPortion: (cals: Double, pro: Double, fib: Double) {
            let t = total, s = Double(serves)
            return (t.cals / s, t.pro / s, t.fib / s)
        }
        var foodItems: [FoodItem] {
            ingredients.map { i in
                FoodItem(name: i.name, qty: i.grams, unit: "g", per: .init(cals: i.kcal, pro: i.pro, fib: i.fib),
                         origQty: i.grams, confidence: "medium", source: "library", row: nil)
            }
        }
    }

    static let categories = ["Fakeaway", "Sweet treat", "Family favourite"]

    static func i(_ n: String, _ g: Double, _ k: Double, _ p: Double, _ f: Double) -> Ing { Ing(name: n, grams: g, kcal: k, pro: p, fib: f) }

    // Common ingredients (per 100 g)
    static func chicken(_ g: Double) -> Ing { i("Chicken breast, raw", g, 106, 24, 0) }
    static func mince(_ g: Double) -> Ing { i("Beef mince 5% fat, raw", g, 124, 21, 0) }
    static func onion(_ g: Double) -> Ing { i("Onion", g, 36, 1.2, 1.9) }
    static func peppers(_ g: Double) -> Ing { i("Peppers", g, 26, 1, 1.6) }
    static func tomatoes(_ g: Double) -> Ing { i("Chopped tomatoes, tinned", g, 21, 1.1, 0.9) }
    static func rice(_ g: Double) -> Ing { i("Basmati rice, dry", g, 353, 8, 1) }
    static func oil(_ g: Double) -> Ing { i("Olive oil", g, 899, 0, 0) }
    static func yogurt(_ g: Double) -> Ing { i("Greek yogurt 0% fat", g, 57, 10, 0) }
    static func oats(_ g: Double) -> Ing { i("Porridge oats", g, 374, 11, 9) }

    static let all: [Item] = [
        Item(id: "tikka", name: "Chicken tikka masala", category: "Fakeaway", serves: 4, minutes: 35,
             ingredients: [chicken(600), onion(200), i("Tikka masala curry paste", 80, 300, 4, 5), tomatoes(400),
                           i("Reduced-fat crème fraîche", 150, 160, 2.7, 0), oil(10), rice(300)],
             method: ["Cook the rice.", "Fry the onion in the oil for 5 minutes, add the paste and cook for 1 minute.",
                      "Add the diced chicken and brown it.", "Add the tomatoes and simmer for 15 minutes.",
                      "Take off the heat and stir in the crème fraîche. Serve with the rice."]),
        Item(id: "saltpepper", name: "Salt & pepper chicken", category: "Fakeaway", serves: 2, minutes: 25,
             ingredients: [chicken(400), i("Cornflour", 25, 354, 0.6, 0.1), peppers(150), onion(100),
                           i("Light soy sauce", 15, 55, 8, 0.8), oil(5)],
             method: ["Cut the chicken into strips and toss in cornflour, salt, pepper and Chinese five spice.",
                      "Air fry at 200°C for 12–14 minutes, shaking halfway (or bake at 220°C for 20 minutes).",
                      "Stir-fry the sliced peppers and onion in the oil with chilli and garlic.",
                      "Toss the chicken through with the soy sauce."]),
        Item(id: "kebab", name: "Doner-style kebab", category: "Fakeaway", serves: 4, minutes: 40,
             ingredients: [mince(500), i("Wholemeal pitta", 240, 245, 10, 6), i("Lettuce", 100, 15, 1, 1.2),
                           i("Tomato", 150, 18, 0.9, 1.2), onion(80), yogurt(120), i("Chilli sauce", 20, 100, 1, 1)],
             method: ["Mix the mince with garlic, cumin, oregano, paprika and salt. Knead well for 3 minutes.",
                      "Press into a loaf tin and bake at 180°C for 30 minutes. Rest, then slice very thinly.",
                      "Mix the yogurt with crushed garlic and mint for the sauce.",
                      "Warm the pittas and fill with meat, salad, garlic sauce and chilli sauce."]),
        Item(id: "pizza", name: "Wrap pizza", category: "Fakeaway", serves: 2, minutes: 15,
             ingredients: [i("Wholemeal tortilla wrap", 124, 280, 9, 6), i("Passata", 100, 30, 1.3, 1),
                           i("Light mozzarella", 100, 165, 18, 0), i("Pepperoni", 30, 490, 22, 0),
                           peppers(80), i("Mushrooms", 60, 13, 1.8, 1.1)],
             method: ["Spread passata on each wrap and add oregano.", "Top with torn mozzarella, pepperoni and sliced veg.",
                      "Bake at 200°C for 8–10 minutes, or air fry for 5–6 minutes, until crisp."]),
        Item(id: "burger", name: "Burger and wedges", category: "Fakeaway", serves: 4, minutes: 40,
             ingredients: [mince(500), onion(50), i("Egg", 50, 131, 12.6, 0), i("Wholemeal burger bun", 240, 240, 10, 6),
                           i("Potatoes", 800, 77, 2, 1.3), oil(10), i("Lettuce", 50, 15, 1, 1.2), i("Tomato", 100, 18, 0.9, 1.2),
                           i("Light mayonnaise", 40, 260, 0.7, 0)],
             method: ["Cut the potatoes into wedges, toss with the oil, paprika and salt. Roast at 200°C for 35 minutes.",
                      "Mix the mince, grated onion and egg; shape into 4 burgers.", "Grill or fry for 4–5 minutes each side.",
                      "Serve in the buns with salad and mayo."]),
        Item(id: "oats", name: "Protein overnight oats", category: "Sweet treat", serves: 1, minutes: 5,
             ingredients: [oats(40), yogurt(100), i("Semi-skimmed milk", 100, 47, 3.6, 0),
                           i("Mixed berries, frozen", 80, 40, 0.9, 3), i("Honey", 10, 330, 0.3, 0)],
             method: ["Mix the oats, yogurt and milk in a jar.", "Top with the berries and honey.", "Leave in the fridge overnight."]),
        Item(id: "cookies", name: "Banana oat cookies", category: "Sweet treat", serves: 10, minutes: 25,
             ingredients: [i("Banana", 240, 95, 1.2, 1.7), oats(150), i("Dark chocolate chips", 40, 540, 6, 8),
                           i("Peanut butter", 40, 600, 25, 6.5)],
             method: ["Mash the bananas and mix with the peanut butter.", "Stir in the oats and chocolate chips.",
                      "Make 10 cookies on a lined tray and flatten slightly.", "Bake at 180°C for 15 minutes."]),
        Item(id: "bark", name: "Frozen yogurt bark", category: "Sweet treat", serves: 6, minutes: 10,
             ingredients: [yogurt(500), i("Strawberries", 150, 30, 0.7, 2), i("Dark chocolate", 50, 550, 7, 10),
                           i("Honey", 20, 330, 0.3, 0)],
             method: ["Mix the yogurt and honey and spread on a lined tray about 1 cm thick.",
                      "Top with sliced strawberries and drizzle with melted chocolate.",
                      "Freeze for 3 hours, then break into pieces. Keep in the freezer."]),
        Item(id: "mugcake", name: "Chocolate protein mug cake", category: "Sweet treat", serves: 1, minutes: 5,
             ingredients: [i("Chocolate whey protein", 30, 380, 75, 3), i("Cocoa powder", 10, 360, 20, 28),
                           i("Egg", 50, 131, 12.6, 0), i("Banana", 60, 95, 1.2, 1.7)],
             method: ["Mash the banana in a large mug.", "Mix in the egg, protein powder, cocoa and a pinch of baking powder.",
                      "Microwave for 60–90 seconds until just set."]),
        Item(id: "bolognese", name: "Spaghetti bolognese", category: "Family favourite", serves: 4, minutes: 45,
             ingredients: [mince(500), onion(150), i("Carrot", 100, 35, 0.6, 2.4), i("Mushrooms", 150, 13, 1.8, 1.1),
                           tomatoes(400), i("Wholewheat spaghetti, dry", 300, 340, 13, 9), i("Parmesan", 20, 390, 36, 0)],
             method: ["Brown the mince in a dry pan, then add the chopped onion, carrot and mushrooms.",
                      "Add the tomatoes, a stock cube, herbs and a splash of water. Simmer for 25 minutes.",
                      "Cook the spaghetti and serve topped with the sauce and parmesan."]),
        Item(id: "fajita", name: "Chicken fajita traybake", category: "Family favourite", serves: 4, minutes: 35,
             ingredients: [chicken(600), peppers(300), onion(150), i("Fajita seasoning", 30, 300, 8, 10), oil(10),
                           i("Wholemeal tortilla wrap", 496, 280, 9, 6), yogurt(150), i("Salsa", 100, 40, 1, 1.3)],
             method: ["Slice the chicken, peppers and onion and toss with the seasoning and oil on a tray.",
                      "Roast at 200°C for 20–25 minutes.", "Warm the wraps and serve with yogurt and salsa."]),
        Item(id: "chilli", name: "Chilli con carne", category: "Family favourite", serves: 4, minutes: 45,
             ingredients: [mince(500), i("Kidney beans, drained", 240, 100, 7, 7), onion(150), peppers(150),
                           tomatoes(400), rice(280)],
             method: ["Brown the mince with the onion and peppers.", "Add chilli powder, cumin, paprika and garlic; cook 1 minute.",
                      "Add the tomatoes, beans and a stock cube; simmer for 25 minutes.", "Serve with the rice."]),
        Item(id: "cottage", name: "Cottage pie", category: "Family favourite", serves: 4, minutes: 60,
             ingredients: [mince(500), onion(150), i("Carrot", 150, 35, 0.6, 2.4), i("Frozen peas", 100, 70, 6, 5),
                           i("Gravy granules", 20, 350, 4, 1), i("Potatoes", 800, 77, 2, 1.3),
                           i("Semi-skimmed milk", 60, 47, 3.6, 0), i("Butter", 10, 740, 0.6, 0)],
             method: ["Brown the mince with the onion and carrot. Add the gravy made with 300 ml water and the peas; simmer 15 minutes.",
                      "Boil the potatoes and mash with the milk and butter.",
                      "Put the mince in a dish, top with mash and bake at 200°C for 25 minutes."]),
    ]
}

struct RecipeLibraryView: View {
    var onSaved: () -> Void = {}
    @State private var category = "Fakeaway"

    var body: some View {
        List {
            Picker("Category", selection: $category) {
                ForEach(RecipeLibrary.categories, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            ForEach(RecipeLibrary.all.filter { $0.category == category }) { r in
                NavigationLink { LibraryRecipeView(recipe: r, onSaved: onSaved) } label: {
                    let p = r.perPortion
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name)
                            HStack(spacing: 6) {
                                DensityChip(cals: p.cals, pro: p.pro, fib: p.fib)
                                Text("\(Int(p.pro)) g protein · serves \(r.serves) · \(r.minutes) min")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(Int(p.cals))").font(.headline).foregroundStyle(Color.brand)
                        Text("kcal").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Recipe library")
    }
}

struct LibraryRecipeView: View {
    let recipe: RecipeLibrary.Item
    var onSaved: () -> Void
    @State private var copying = false
    @State private var saved = false

    var body: some View {
        let p = recipe.perPortion
        List {
            Section {
                HStack {
                    stat("\(Int(p.cals))", "kcal")
                    stat("\(Int(p.pro)) g", "protein")
                    stat(String(format: "%.1f g", p.fib), "fibre")
                }
                HStack {
                    DensityChip(cals: p.cals, pro: p.pro, fib: p.fib, showScore: true)
                    Text("Per portion · serves \(recipe.serves) · \(recipe.minutes) min").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Ingredients") {
                ForEach(recipe.ingredients, id: \.self) { i in
                    HStack {
                        Text(i.name)
                        Spacer()
                        Text("\(Int(i.grams)) g").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            Section("Method") {
                ForEach(Array(recipe.method.enumerated()), id: \.offset) { n, step in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(n + 1)").font(.headline).foregroundStyle(Color.brand)
                        Text(step)
                    }
                }
            }
            Section {
                Button(saved ? "Added to My recipes ✓" : "Add to My recipes") { copying = true }
                    .bold().disabled(saved)
            } footer: {
                Text("Copies it into My recipes on the Food tab, where you can change amounts to match your brands, then log it in one tap. Values are typical UK figures.")
            }
        }
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $copying) {
            RecipeEditorView(startName: recipe.name, startItems: recipe.foodItems, startServings: Double(recipe.serves)) {
                saved = true
                onSaved()
            }
        }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold)).foregroundStyle(Color.brand)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }
}
