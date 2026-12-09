import SwiftUI

@MainActor
final class TodayModel: ObservableObject {
    @Published var iso = Parse.isoString(Date())
    @Published var data: UserData?
    /// True while the user is looking at today rather than a past day they chose.
    private var followsToday = true
    @Published var loading = false
    @Published var error: String?

    /// Moves to the new day if the app was left on "today" and the date has changed.
    func rollOverIfNeeded() {
        let today = Parse.isoString(Date())
        if followsToday && iso != today { iso = today; data = nil }
    }

    func load() async {
        rollOverIfNeeded()
        guard API.isConfigured else { error = APIError.notConfigured.errorDescription; return }
        let day = iso
        if data == nil { data = API.cached("userData-\(day)", as: UserData.self) }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await API.callCaching("userData-\(day)", "getUserData", [day], as: UserData.self)
            if iso == day { data = fresh }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func shift(_ days: Int) {
        guard let d = Parse.isoDate(iso),
              let n = Calendar.current.date(byAdding: .day, value: days, to: d) else { return }
        let next = Parse.isoString(n)
        if next > Parse.isoString(Date()) { return }
        iso = next
        followsToday = next == Parse.isoString(Date())
        data = nil
        Task { await load() }
    }

    var isToday: Bool { iso == Parse.isoString(Date()) }

    func goToToday() {
        iso = Parse.isoString(Date())
        followsToday = true
        data = nil
        Task { await load() }
    }
}

struct TodayView: View {
    @StateObject private var model = TodayModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var addingMeal: String?
    @State private var editing: DiaryEntry?
    @State private var logWeight = false
    @State private var weightText = ""
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            List {
                BrandHeader(subtitle: (AppPrefs.name.isEmpty ? "" : "Hi \(AppPrefs.name) · ") + (model.isToday ? "Today" : title))
                if !model.isToday {
                    Section {
                        Button { model.goToToday() } label: {
                            Label("You're viewing \(title). Back to today", systemImage: "calendar.badge.exclamationmark")
                        }
                    }
                }
                if let e = model.error {
                    Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                if let d = model.data {
                    if model.loading {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Updating from your sheet…").font(.footnote).foregroundStyle(.secondary) }
                    }
                    Section { CalorieSummary(data: d) }
                    Section("Weight") { weightCard(d) }
                    Section("Activity & recovery") { healthCard(d) }
                    ForEach(FoodRules.meals, id: \.self) { meal in
                        mealSection(meal, d)
                    }
                } else if model.loading {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                }
            }
            .brandedList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.shift(-1) } label: { Image(systemName: "chevron.left") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.shift(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(model.isToday)
                }
            }
            .refreshable { await model.load() }
            .task { if model.data == nil { await model.load() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.load() } }
            }
            .sheet(item: Binding(get: { addingMeal.map { MealRef(meal: $0) } }, set: { addingMeal = $0?.meal })) { ref in
                AddFoodView(iso: model.iso, meal: ref.meal) {
                    Task { await model.load() }
                }
            }
            .sheet(item: $editing) { entry in
                EditEntryView(iso: model.iso, entry: entry) { Task { await model.load() } }
            }
            .alert("Log weight", isPresented: $logWeight) {
                TextField("lb", text: $weightText).keyboardType(.decimalPad)
                Button("Save") { saveWeight() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Weight in lb for \(model.iso).")
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast).padding(10).background(.thinMaterial, in: Capsule()).padding(.bottom, 12)
                        .task { try? await Task.sleep(for: .seconds(2.5)); self.toast = nil }
                }
            }
        }
    }

    private var title: String {
        if model.isToday { return "Today" }
        guard let d = Parse.isoDate(model.iso) else { return model.iso }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: Weight

    @ViewBuilder private func weightCard(_ d: UserData) -> some View {
        if let t = d.trend?.value {
            LabeledContent("Trend weight", value: String(format: "%.1f lb", t))
        }
        if let w = d.weight?.onDate {
            LabeledContent("Weighed this day", value: String(format: "%.1f lb (%.1f kg)", w, d.weight?.kg ?? w / 2.20462))
        } else if let l = d.weight?.latest, let ld = d.weight?.latestDate {
            LabeledContent("Last weigh-in", value: String(format: "%.1f lb on %@", l, ld))
        }
        if let c = d.trend?.change7 {
            LabeledContent("Last 7 days", value: signed(c, "lb"))
        }
        if let r = d.trend?.ratePerWeek {
            LabeledContent("Average per week", value: signed(r, "lb"))
        }
        if let b = d.weight?.bmi {
            LabeledContent("BMI", value: String(format: "%.1f", b))
        }
        if let g = d.goal {
            LabeledContent("Goal \(Int(g.weight)) lb",
                           value: g.reached ? "Reached 🎉" :
                            String(format: "%.1f lb to go", g.toGo) + (g.projectedDate.map { " · \(shortDate($0))" } ?? ""))
        }
        if let bf = d.bodyFatLatest {
            LabeledContent("Body fat", value: String(format: "%.1f%% (%@)", bf.value, shortDate(bf.iso)))
        }
        Button("Log weight manually") { weightText = ""; logWeight = true }
    }

    private func saveWeight() {
        guard let lbs = Parse.number(weightText), lbs > 50 else { return }
        Task {
            do {
                try await API.run("saveWeight", [lbs, model.iso])
                toast = "Weight saved"
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    // MARK: Health

    @ViewBuilder private func healthCard(_ d: UserData) -> some View {
        let h = d.health
        HStack {
            tile("figure.walk", h?.steps.map { "\(Int($0))" } ?? "–", "steps")
            tile("flame", h?.activeEnergy.map { "\(Int($0))" } ?? "–", "active kcal")
            tile("bed.double", h?.sleepHours.map { String(format: "%.1f", $0) } ?? "–", "h sleep")
        }
        HStack {
            tile("heart", h?.restingHR.map { "\(Int($0))" } ?? "–", "resting HR")
            tile("waveform.path.ecg", h?.hrv.map { "\(Int($0))" } ?? "–", "HRV ms")
            tile("timer", h?.exerciseMinutes.map { "\(Int($0))" } ?? "–", "exercise min")
        }
    }

    private func tile(_ icon: String, _ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(value).font(.headline)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Meals

    @ViewBuilder private func mealSection(_ meal: String, _ d: UserData) -> some View {
        let entries = d.diary.filter { $0.meal == meal }
        let total = entries.reduce(0) { $0 + $1.cals }
        Section {
            ForEach(entries) { e in
                Button { editing = e } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(e.name).foregroundStyle(.primary)
                            Text("\(e.time)\(e.grams.map { " · \(Int($0)) g" } ?? "") · \(String(format: "%.0f", e.pro)) g protein")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(e.cals))").monospacedDigit().foregroundStyle(.primary)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { delete(e) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            Button { addingMeal = meal } label: { Label("Add to \(meal.lowercased())", systemImage: "plus.circle") }
        } header: {
            HStack { Text(meal); Spacer(); if total > 0 { Text("\(Int(total)) kcal") } }
        }
    }

    private func delete(_ e: DiaryEntry) {
        Task {
            do {
                try await API.run("deleteDiaryEntry", [e.row, model.iso, e.rawName])
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    // MARK: Formatting

    private func signed(_ v: Double, _ unit: String) -> String {
        String(format: "%@%.1f %@", v > 0 ? "+" : "", v, unit)
    }

    private func shortDate(_ iso: String) -> String {
        guard let d = Parse.isoDate(iso) else { return iso }
        return d.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits))
    }
}

private struct MealRef: Identifiable { let meal: String; var id: String { meal } }

// MARK: - Calorie ring

struct CalorieSummary: View {
    let data: UserData

    var body: some View {
        let target = data.dayTarget
        let eaten = data.consumedCalories
        let left = target - eaten
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 16)
                Circle()
                    .trim(from: 0, to: target > 0 ? min(1, eaten / target) : 0)
                    .stroke(left >= 0 ? Color.brand : Color.red, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack {
                    Text("\(Int(abs(left)))").font(.system(size: 40, weight: .bold, design: .rounded))
                    Text(left >= 0 ? "kcal left" : "kcal over").foregroundStyle(.secondary)
                }
            }
            .frame(width: 180, height: 180)
            .padding(.top, 6)

            HStack {
                stat("Eaten", "\(Int(eaten))")
                stat("Target", "\(Int(target))")
                if let b = data.exercise?.bonus, b > 0 { stat("Earned", "+\(Int(b))") }
            }
            macro("Protein", data.consumedProtein, data.targetProtein ?? 0, .blue)
            macro("Fibre", data.consumedFiber, data.targetFiber ?? 0, .brown)
            if let top = data.exercise?.topUp, top > 0 {
                Text("Topped up to the \(Int(data.exercise?.floor ?? 0)) kcal safety minimum.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack { Text(value).font(.headline); Text(label).font(.caption).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity)
    }

    private func macro(_ label: String, _ have: Double, _ goal: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.subheadline)
                Spacer()
                Text("\(Int(have)) / \(Int(goal)) g").font(.subheadline).monospacedDigit()
            }
            ProgressView(value: goal > 0 ? min(1, have / goal) : 0).tint(color)
        }
    }
}

// MARK: - Edit a diary entry

struct EditEntryView: View {
    let iso: String
    let entry: DiaryEntry
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var meal = "Snacks"
    @State private var grams = ""
    @State private var cals = ""
    @State private var pro = ""
    @State private var fib = ""
    @State private var remember = false
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Picker("Meal", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
                Section("Amount and nutrition") {
                    field("Grams", $grams, "optional")
                    field("Calories", $cals, "kcal")
                    field("Protein", $pro, "g")
                    field("Fibre", $fib, "g")
                }
                Toggle("Remember these values for next time", isOn: $remember)
                if iso != Parse.isoString(Date()) {
                    Section {
                        Button("Move to today") { moveToToday() }.disabled(saving)
                    } footer: {
                        Text("This entry is on \(iso). Moving it puts it in today's \(meal.lowercased()) instead.")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(saving || name.isEmpty)
                }
            }
            .onAppear {
                name = entry.name; meal = entry.meal
                grams = entry.grams.map { "\(Int($0))" } ?? ""
                cals = "\(Int(entry.cals))"; pro = String(format: "%.1f", entry.pro); fib = String(format: "%.1f", entry.fib)
            }
        }
    }

    private func field(_ label: String, _ text: Binding<String>, _ unit: String) -> some View {
        HStack {
            Text(label)
            TextField(unit, text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        }
    }

    private func moveToToday() {
        saving = true
        var item: [String: Any] = ["name": name, "cals": Parse.number(cals) ?? 0, "pro": Parse.number(pro) ?? 0,
                                   "fib": Parse.number(fib) ?? 0]
        if let g = Parse.number(grams), g > 0 { item["grams"] = g }
        Task {
            do {
                try await API.run("saveFoodItems", [[item], Parse.isoString(Date()), meal])
                try await API.run("deleteDiaryEntry", [entry.row, iso, entry.rawName])
                onDone()
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }

    private func save() {
        saving = true
        let changes: [String: Any] = ["name": name, "meal": meal, "grams": Parse.number(grams) ?? 0,
                                      "cals": Parse.number(cals) ?? 0, "pro": Parse.number(pro) ?? 0,
                                      "fib": Parse.number(fib) ?? 0, "remember": remember]
        Task {
            do {
                try await API.run("updateDiaryEntry", [entry.row, iso, entry.rawName, changes])
                onDone()
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
