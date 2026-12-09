import SwiftUI

// MARK: - Search your diary

struct DiaryHit: Decodable, Identifiable {
    let iso: String
    let time: String
    let meal: String
    let name: String
    let cals: Double
    let pro: Double
    let fib: Double
    let grams: Double?
    var id: String { iso + time + name }
}

struct DiarySearchView: View {
    @State private var query = ""
    @State private var hits: [DiaryHit] = []
    @State private var searched = false
    @State private var message: String?
    @State private var relog: DiaryHit?

    var body: some View {
        List {
            if let message { Section { Text(message).foregroundStyle(Color.brand) } }
            if searched && hits.isEmpty { Text("Nothing found for \"\(query)\".").foregroundStyle(.secondary) }
            if !hits.isEmpty {
                Section {
                    LabeledContent("Times logged", value: "\(hits.count)\(hits.count >= 60 ? "+" : "")")
                    if let last = hits.first { LabeledContent("Last time", value: niceDate(last.iso)) }
                    LabeledContent("Usual amount", value: "\(Int(median(hits.map(\.cals)))) kcal")
                }
            }
            ForEach(hits) { h in
                Button { relog = h } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(h.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(Int(h.cals)) kcal").monospacedDigit().foregroundStyle(.primary)
                        }
                        Text("\(niceDate(h.iso)) · \(h.meal) · \(h.time)\(h.grams.map { " · \(Int($0)) g" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "e.g. curry, porridge")
        .onSubmit(of: .search) { search() }
        .navigationTitle("Search my diary")
        .confirmationDialog("Log \(relog?.name ?? "") again today?", isPresented: Binding(get: { relog != nil }, set: { if !$0 { relog = nil } }),
                            titleVisibility: .visible, presenting: relog) { h in
            ForEach(FoodRules.meals, id: \.self) { m in
                Button("Add to \(m.lowercased())") { log(h, meal: m) }
            }
        }
    }

    private func search() {
        Task {
            do {
                hits = try await API.call("searchDiary", [query, 60], as: [DiaryHit].self)
                searched = true
                message = nil
            } catch { message = error.localizedDescription }
        }
    }

    private func log(_ h: DiaryHit, meal: String) {
        Task {
            var item: [String: Any] = ["name": h.name, "cals": h.cals, "pro": h.pro, "fib": h.fib]
            if let g = h.grams { item["grams"] = g }
            do {
                try await API.run("saveFoodItems", [[item], Parse.isoString(Date()), meal])
                message = "Logged \(h.name) to today's \(meal.lowercased())."
            } catch { message = error.localizedDescription }
        }
    }

    private func niceDate(_ iso: String) -> String {
        (Parse.isoDate(iso) ?? Date()).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }

    private func median(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.isEmpty ? 0 : s[s.count / 2]
    }
}

// MARK: - Freezer (batch-cooked portions)

struct FreezerItem: Decodable, Identifiable {
    let row: Int
    let name: String
    let portions: Double
    let cals: Double
    let pro: Double
    let fib: Double
    let added: String?
    var id: Int { row }
}

struct FreezerView: View {
    @State private var items: [FreezerItem] = []
    @State private var message: String?
    @State private var eating: FreezerItem?
    @State private var loaded = false

    var body: some View {
        List {
            if let message { Section { Text(message).foregroundStyle(Color.brand) } }
            if loaded && items.isEmpty {
                Section {
                    Text("Nothing in the freezer. Open one of your recipes and tap \"Add portions to the freezer\" after a batch cook.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(items) { f in
                Button { eating = f } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).foregroundStyle(.primary)
                            Text("\(Int(f.cals)) kcal · \(Int(f.pro)) g protein a portion\(f.added.map { " · frozen \(short($0))" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(f.portions))").font(.title3.bold()).foregroundStyle(Color.brand)
                        Image(systemName: "snowflake").foregroundStyle(Color.water)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { remove(f) } label: { Label("Remove all", systemImage: "trash") }
                    Button { use(f, meal: nil, log: false) } label: { Label("Bin one", systemImage: "minus") }.tint(.orange)
                }
            }
        }
        .navigationTitle("Freezer")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Eat a portion of \(eating?.name ?? "")?", isPresented: Binding(get: { eating != nil }, set: { if !$0 { eating = nil } }),
                            titleVisibility: .visible, presenting: eating) { f in
            ForEach(FoodRules.meals, id: \.self) { m in
                Button("Log to \(m.lowercased())") { use(f, meal: m, log: true) }
            }
        }
    }

    private func load() async {
        items = (try? await API.call("getFreezer", as: [FreezerItem].self)) ?? []
        loaded = true
    }

    private func use(_ f: FreezerItem, meal: String?, log: Bool) {
        Task {
            do {
                items = try await API.call("useFromFreezer", [f.row, meal ?? "Dinner", Parse.isoString(Date()), log], as: [FreezerItem].self)
                message = log ? "Logged \(f.name) to \(meal?.lowercased() ?? "today"). \(Int(f.portions) - 1) left." : "One portion removed."
            } catch { message = error.localizedDescription }
        }
    }

    private func remove(_ f: FreezerItem) {
        Task { items = (try? await API.call("removeFromFreezer", [f.row], as: [FreezerItem].self)) ?? items }
    }

    private func short(_ iso: String) -> String { (Parse.isoDate(iso) ?? Date()).formatted(.dateTime.day().month(.abbreviated)) }
}

/// On a recipe: put portions from a batch cook in the freezer.
struct AddToFreezerButton: View {
    let recipe: Recipe
    @State private var asking = false
    @State private var portions = 4
    @State private var done: String?

    var body: some View {
        Button { asking = true } label: { Label("Add portions to the freezer", systemImage: "snowflake") }
            .sheet(isPresented: $asking) {
                NavigationStack {
                    Form {
                        Stepper("\(portions) portion\(portions == 1 ? "" : "s")", value: $portions, in: 1...30)
                        Text("Each portion: \(Int(recipe.cals)) kcal, \(Int(recipe.pro)) g protein.").font(.callout).foregroundStyle(.secondary)
                        if let done { Text(done).foregroundStyle(Color.brand) }
                    }
                    .navigationTitle("Batch cooked")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { asking = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add") {
                                Task {
                                    _ = try? await API.call("addToFreezer", [recipe.name, portions, recipe.cals, recipe.pro, recipe.fib], as: [FreezerItem].self)
                                    asking = false
                                }
                            }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
    }
}

// MARK: - Drinks (quick add, with UK alcohol units)

enum Drinks {
    struct Drink: Identifiable, Hashable {
        let name: String
        let cals: Double
        let units: Double?
        var id: String { name }
        var logName: String { units.map { "\(name) (\(String(format: "%.1f", $0)) units)" } ?? name }
    }
    static let alcohol: [Drink] = [
        Drink(name: "Pint of lager (4%)", cals: 200, units: 2.3),
        Drink(name: "Pint of strong lager (5%)", cals: 240, units: 2.8),
        Drink(name: "Pint of cider (4.5%)", cals: 215, units: 2.6),
        Drink(name: "Pint of Guinness", cals: 210, units: 2.4),
        Drink(name: "Bottle of beer, 330 ml (5%)", cals: 142, units: 1.7),
        Drink(name: "Small glass of wine, 125 ml", cals: 85, units: 1.6),
        Drink(name: "Medium glass of wine, 175 ml", cals: 159, units: 2.3),
        Drink(name: "Large glass of wine, 250 ml", cals: 228, units: 3.3),
        Drink(name: "Glass of prosecco, 125 ml", cals: 86, units: 1.4),
        Drink(name: "Single spirit and diet mixer", cals: 56, units: 1.0),
        Drink(name: "Single spirit and full-sugar mixer", cals: 120, units: 1.0),
        Drink(name: "Double spirit and diet mixer", cals: 112, units: 2.0),
    ]
    static let other: [Drink] = [
        Drink(name: "Latte, medium (semi-skimmed)", cals: 160, units: nil),
        Drink(name: "Cappuccino, medium (semi-skimmed)", cals: 110, units: nil),
        Drink(name: "Flat white (semi-skimmed)", cals: 100, units: nil),
        Drink(name: "Tea with semi-skimmed milk", cals: 20, units: nil),
        Drink(name: "Black coffee or tea", cals: 3, units: nil),
        Drink(name: "Can of full-sugar cola", cals: 139, units: nil),
        Drink(name: "Glass of orange juice, 200 ml", cals: 88, units: nil),
    ]
}

/// Low-appetite day: small, high-protein foods.
enum ProteinBites {
    static let list: [(name: String, cals: Double, pro: Double, fib: Double)] = [
        ("Greek yogurt 0%, 170 g pot", 97, 17, 0),
        ("Protein shake, 1 scoop with water", 120, 24, 1),
        ("Cottage cheese, 150 g", 120, 17, 0),
        ("Two boiled eggs", 143, 13, 0),
        ("High-protein yogurt drink", 110, 20, 0),
        ("Cooked chicken slices, 100 g", 110, 23, 0),
        ("Edamame beans, 100 g", 122, 11, 5),
        ("Babybel Light, 2", 84, 12, 0),
    ]
}
