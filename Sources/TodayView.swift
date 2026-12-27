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
        await WidgetBridge.flushPendingWater()
        do {
            let fresh = try await API.callCaching("userData-\(day)", "getUserData", [day], as: UserData.self)
            if iso == day { data = fresh }
            if day == Parse.isoString(Date()) { WidgetBridge.publish(fresh, iso: day) }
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

    func jump(to date: Date) {
        let next = min(Parse.isoString(date), Parse.isoString(Date()))
        guard next != iso else { return }
        iso = next
        followsToday = next == Parse.isoString(Date())
        data = nil
        Task { await load() }
    }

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
    @State private var copyMessage: String?
    @State private var pickingCopyDay = false
    @State private var copyDay = Date()
    @State private var undo: (entry: DiaryEntry, iso: String)?
    @State private var explainIso: String?
    @ObservedObject private var quick = QuickActions.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TodayHeader(iso: model.iso, isToday: model.isToday, name: AppPrefs.name,
                                onShift: { model.shift($0) }, onPick: { model.jump(to: $0) }, onToday: { model.goToToday() })
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 2, trailing: 6))
                if let e = model.error {
                    Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Color.over) }
                }
                if let d = model.data {
                    if model.loading {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Updating…").font(.footnote).foregroundStyle(Color.brandMuted) }
                            .listRowBackground(Color.clear)
                    }
                    Section {
                        VStack(spacing: 14) {
                            HeroCard(data: d, onWater: { addWater($0) })
                            if model.isToday { ReadinessCard(iso: model.iso) }
                        }
                    } footer: {
                        planNote(d)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    if model.isToday { ActivePlanCard() }
                    if showsLightAppetite(d) {
                        Section {
                            ForEach(ProteinBites.list, id: \.name) { b in
                                Button { logBite(b) } label: {
                                    HStack {
                                        Text(b.name).foregroundStyle(.primary)
                                        Spacer()
                                        Text("\(Int(b.pro)) g · \(Int(b.cals)) kcal").font(.caption).foregroundStyle(Color.brandMuted)
                                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                                    }
                                }
                            }
                        } header: { Text("Light appetite today?") } footer: {
                            Text("Small, high-protein bites help you reach your protein when you don't feel like a meal. Tap to add to snacks.")
                        }
                    }
                    Section {
                        ActivityStrip(chips: activityChips(d))
                    } header: { SectionTitle("Activity and recovery") }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    Section { weightCard(d) } header: { SectionTitle("Weight") }
                    if let w = d.weekBudget { Section { weekCard(w) } header: { SectionTitle("This week") } }
                    ForEach(FoodRules.meals, id: \.self) { meal in
                        mealSection(meal, d)
                    }
                    Section {
                        Menu {
                            Button { copy(from: shiftedIso(-1), to: model.iso, meal: nil) } label: {
                                Label("Copy the whole day before here", systemImage: "doc.on.doc")
                            }
                            if !model.isToday {
                                Button { copy(from: model.iso, to: Parse.isoString(Date()), meal: nil) } label: {
                                    Label("Copy this whole day to today", systemImage: "arrow.uturn.forward")
                                }
                            }
                            Button { pickingCopyDay = true } label: { Label("Copy from another day…", systemImage: "calendar") }
                        } label: {
                            Label("Copy food from another day", systemImage: "doc.on.doc")
                        }
                        if let copyMessage { Text(copyMessage).font(.callout).foregroundStyle(Color.brandMuted) }
                    }
                    Section {
                        let tip = Learn.tip(for: model.iso)
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Tip of the day", systemImage: "lightbulb.fill")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .foregroundStyle(Color.brand)
                            Text(tip)
                                .font(.body)
                        }
                        .padding(.vertical, 2)
                        NavigationLink { LearnView() } label: { Text("More in Learn").font(.callout).foregroundStyle(Color.brand) }
                    }
                } else if model.loading {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                }
            }
            .brandedList()
            // Room for the last row to scroll clear of the floating add button.
            .contentMargins(.bottom, 72, for: .scrollContent)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The day arrows live in the navigation bar, where iOS 26 gives them Liquid Glass.
                ToolbarItem(placement: .principal) { Text("") }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { model.shift(-1) } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Previous day")
                    Button { model.shift(1) } label: { Image(systemName: "chevron.right") }
                        .accessibilityLabel("Next day")
                        .disabled(model.isToday)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.data != nil {
                    AddFoodButton {
                        addingMeal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date()))
                    }
                    .padding(.trailing, 20).padding(.bottom, 18)
                    .sensoryFeedback(.impact(weight: .medium), trigger: addingMeal)
                }
            }
            .refreshable {
                if HealthSync.enabled { await HealthSync.shared.sync(days: 2) }
                await model.load()
            }
            .onReceive(NotificationCenter.default.publisher(for: HealthSync.syncedNotification)) { _ in
                Task { await model.load() }
            }
            .task(id: reminderKey) {
                if model.isToday, let d = model.data { await Reminders.refresh(d) }
            }
            .onChange(of: model.iso) { _, _ in copyMessage = nil }
            .sheet(item: Binding(get: { explainIso.map { IsoRef(iso: $0) } }, set: { explainIso = $0?.iso })) { r in
                ExplainWeightView(iso: r.iso)
            }
            .onChange(of: quick.openAddFood) { _, open in
                if open { model.goToToday(); addingMeal = FoodRules.mealFromTime(DateFormatter.hm.string(from: Date())); quick.openAddFood = false }
            }
            .sheet(isPresented: $pickingCopyDay) {
                NavigationStack {
                    DatePicker("Copy from", selection: $copyDay, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .padding()
                        .navigationTitle("Copy food from")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingCopyDay = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Copy here") {
                                    pickingCopyDay = false
                                    copy(from: Parse.isoString(copyDay), to: model.iso, meal: nil)
                                }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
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
                TextField(Units.entryHint, text: $weightText).keyboardType(Units.weight == .st ? .numbersAndPunctuation : .decimalPad)
                Button("Save") { saveWeight() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Weight (\(Units.entryHint)) for \(model.iso).")
            }
            .overlay(alignment: .bottom) {
                if let u = undo {
                    HStack(spacing: 12) {
                        Text("Deleted \(u.entry.name)").lineLimit(1)
                        Button("Undo") { undoDelete(u) }.bold().foregroundStyle(Color.brand)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.brandCard, in: Capsule())
                    .shadow(color: .brandShadow, radius: 12, x: 0, y: 4)
                    .padding(.bottom, 90)
                    .task(id: u.entry.id) { try? await Task.sleep(for: .seconds(6)); if undo?.entry.id == u.entry.id { undo = nil } }
                } else if let toast {
                    Text(toast)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Color.brandCard, in: Capsule())
                        .shadow(color: .brandShadow, radius: 12, x: 0, y: 4)
                        .padding(.bottom, 90)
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
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trend weight").font(.system(.caption, design: .rounded).weight(.semibold)).foregroundStyle(Color.brandMuted)
                    Text(Units.primary(t))
                        .scaledFont(30, weight: .bold, design: .rounded, relativeTo: .largeTitle).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if let more = Units.secondary(t) {
                        Text(more).font(.system(.subheadline, design: .rounded).weight(.medium)).foregroundStyle(Color.brandMuted)
                    }
                }
                Spacer(minLength: 8)
                if let c = d.trend?.change7 {
                    VStack(spacing: 2) {
                        Image(systemName: c <= 0 ? "arrow.down.right" : "arrow.up.right").scaledFont(14, weight: .bold, relativeTo: .footnote, cap: 20)
                        Text(Units.change(c)).font(.system(.subheadline, design: .rounded).weight(.bold)).monospacedDigit()
                        Text("7 days").font(.caption2)
                    }
                    .foregroundStyle(c <= 0 ? Color.brand : Color.over)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background((c <= 0 ? Color.brand : Color.over).opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.vertical, 4)
        }
        if let w = d.weight?.onDate {
            WeightRow(label: "Weighed this day", lbs: w)
            if let t = d.trend?.value, w - t >= 1.5 {
                Button { explainIso = model.iso } label: {
                    Label("Why is it up \(Units.amount(w - t)) on the trend?", systemImage: "questionmark.circle")
                }
            }
        } else if let l = d.weight?.latest, let ld = d.weight?.latestDate {
            WeightRow(label: "Last weigh-in, \(ld)", lbs: l)
        }
        if let r = d.trend?.ratePerWeek {
            LabeledContent("Average per week", value: Units.change(r))
        }
        if let b = d.weight?.bmi {
            LabeledContent("BMI", value: String(format: "%.1f", b))
        }
        if let g = d.goal {
            LabeledContent {
                Text(g.reached ? "Reached" :
                        "\(Units.amount(g.toGo)) to go" + (g.projectedDate.map { " · \(shortDate($0))" } ?? ""))
                    .foregroundStyle(g.reached ? Color.brand : Color.brandMuted)
                    .fontWeight(g.reached ? .semibold : .regular)
            } label: {
                Text("Goal \(Units.w(g.weight))")
            }
        }
        if let bf = d.bodyFatLatest {
            LabeledContent("Body fat", value: String(format: "%.1f%% (%@)", bf.value, shortDate(bf.iso)))
        }
        Button("Log weight manually") { weightText = ""; logWeight = true }
    }

    private func saveWeight() {
        guard let lbs = Units.parse(weightText) else { return }
        Task {
            do {
                try await API.run("saveWeight", [lbs, model.iso])
                toast = "Weight saved"
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    // MARK: Plan and goals

    @ViewBuilder private func planNote(_ d: UserData) -> some View {
        // Kept discreet: the plan's name never appears on Today (it's in Settings).
        if let p = d.plan {
            VStack(alignment: .leading, spacing: 4) {
                if p.key == "maintain", let b = p.band {
                    Text("Your band: \(Units.w(b.low))–\(Units.w(b.high)). " + bandText(b.status))
                }
                if p.key == "glp1" {
                    let floor = d.exercise?.floor ?? 0
                    if model.isToday && floor > 0 && d.consumedCalories < floor && Calendar.current.component(.hour, from: Date()) >= 18 {
                        Text("You've had \(Int(d.consumedCalories)) kcal so far. Try to reach at least \(Int(floor)) kcal today, with protein first.")
                            .foregroundStyle(Color.fibre)
                    }
                }
            }
        }
    }

    private func bandText(_ status: String?) -> String {
        switch status {
        case "above": return "Your trend is above it: ease back a little for a week or two."
        case "below": return "Your trend is below it: you can eat a little more."
        case "in": return "You're inside it."
        default: return ""
        }
    }

    @ViewBuilder private func goalsCard(_ d: UserData) -> some View {
        let steps = d.health?.steps ?? 0
        let stepGoal = d.targetSteps ?? 8000
        let workedOut = !(d.workouts ?? []).isEmpty
        let logged = d.consumedCalories >= 800
        let water = d.water?.ml ?? 0, waterGoal = d.water?.target ?? 2500
        let _ = logged
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                MetricTile(symbol: "bolt.fill", title: "Protein", tint: .protein,
                           value: "\(Int(d.consumedProtein))", of: "/ \(Int(d.targetProtein ?? 0)) g",
                           progress: d.consumedProtein / max(1, d.targetProtein ?? 1))
                MetricTile(symbol: "leaf.fill", title: "Fibre", tint: .fibre,
                           value: "\(Int(d.consumedFiber))", of: "/ \(Int(d.targetFiber ?? 0)) g",
                           progress: d.consumedFiber / max(1, d.targetFiber ?? 1))
            }
            GridRow {
                MetricTile(symbol: "drop.fill", title: "Water", tint: .water,
                           value: String(format: "%.1f", water / 1000), of: String(format: "/ %.1f L", waterGoal / 1000),
                           progress: water / max(1, waterGoal)) {
                    HStack(spacing: 8) {
                        Button("+250") { addWater(250) }.buttonStyle(TileButton(tint: .water))
                        Button("+500") { addWater(500) }.buttonStyle(TileButton(tint: .water))
                    }
                }
                .contextMenu { Button("Take off 250 ml", systemImage: "minus.circle") { addWater(-250) } }
                MetricTile(symbol: "figure.walk", title: "Steps", tint: .steps,
                           value: Int(steps).formatted(), of: "/ \(Int(stepGoal).formatted())",
                           progress: steps / max(1, stepGoal))
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
        if workedOut {
            Label("Workout done today", systemImage: "checkmark.circle.fill")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .foregroundStyle(Color.brand)
                .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private func weekCard(_ w: UserData.WeekBudget) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(w.days) { day in
                let isSel = day.iso == model.iso
                let future = day.iso > model.iso
                let ratio = day.target > 0 ? min(1.4, day.eaten / day.target) : 0
                VStack(spacing: 4) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.brandLine).frame(height: 48)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(future ? .clear : (day.eaten > day.target + 50 ? Color.over : Color.brand.opacity(day.logged ? 1 : 0.35)))
                            .frame(height: max(3, 48 * ratio / 1.4))
                    }
                    Text(String((Parse.isoDate(day.iso) ?? Date()).formatted(.dateTime.weekday(.narrow))))
                        .font(.system(.caption2, design: .rounded).weight(isSel ? .heavy : .medium))
                        .foregroundStyle(isSel ? Color.brand : Color.brandMuted)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
        let banked = Int(w.banked), per = Int(w.perDay), days = w.remainingDays
        Group {
            if w.loggedDays == 0 {
                Text("A new week. Log each day and any calories you save will carry forward to the days left.")
            } else if banked > 50 {
                Text("You've saved \(banked.formatted()) kcal so far this week. Spread over the \(days) day\(days == 1 ? "" : "s") left, that's +\(per) a day, so this day could be **\(Int(w.todayWithBank).formatted()) kcal**.")
            } else if banked < -50 {
                Text("You're \((-banked).formatted()) kcal over so far this week. Taking \(-per) a day off the \(days) day\(days == 1 ? "" : "s") left, aim for **\(Int(w.todayWithBank).formatted()) kcal** this day.")
            } else {
                Text("Right on track for the week.")
            }
        }
        .font(.callout)
        if let a = model.data?.alcohol, a.units > 0 {
            let g = a.guideline ?? 14
            HStack {
                Image(systemName: "wineglass").foregroundStyle(a.units > g ? Color.over : Color.brandMuted)
                Text("Alcohol: \(String(format: "%.1f", a.units)) of \(Int(g)) units this week").font(.callout)
                    .foregroundStyle(a.units > g ? Color.over : .primary)
            }
        }
    }

    private func addWater(_ ml: Int) {
        Task {
            do {
                try await API.run("addWater", [ml, model.iso])
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    // MARK: Health

    @ViewBuilder private func healthCard(_ d: UserData) -> some View {
        let h = d.health
        HStack {
            tile("figure.walk", h?.steps.map { "\(Int($0))" } ?? "–", "steps", .steps)
            tile("flame.fill", h?.activeEnergy.map { "\(Int($0))" } ?? "–", "active kcal", .brand)
            tile("bed.double.fill", h?.sleepHours.map { Fmt.hoursMinutes($0) } ?? "–", "sleep", .steps)
        }
        HStack {
            tile("heart.fill", h?.restingHR.map { "\(Int($0))" } ?? "–", "resting HR", .over)
            tile("waveform.path.ecg", h?.hrv.map { "\(Int($0))" } ?? "–", "HRV ms", .water)
            tile("timer", h?.exerciseMinutes.map { "\(Int($0))" } ?? "–", "exercise min", .fibre)
        }
    }

    private func tile(_ icon: String, _ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .scaledFont(16, weight: .semibold, relativeTo: .callout, cap: 22)
                .foregroundStyle(tint)
            Text(value)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color.brandMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    // MARK: Meals

    @ViewBuilder private func mealSection(_ meal: String, _ d: UserData) -> some View {
        let entries = d.diary.filter { $0.meal == meal }
        let total = entries.reduce(0) { $0 + $1.cals }
        Section {
            ForEach(entries) { e in
                Button { editing = e } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.name).foregroundStyle(.primary)
                            HStack(spacing: 6) {
                                DensityChip(cals: e.cals, pro: e.pro, fib: e.fib)
                                Text("\(e.time)\(e.grams.map { " · \(Int($0)) g" } ?? "") · \(String(format: "%.0f", e.pro)) g protein")
                                    .font(.caption).foregroundStyle(Color.brandMuted)
                            }
                        }
                        Spacer()
                        Text("\(Int(e.cals))")
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { delete(e) } label: { Label("Delete", systemImage: "trash") }
                }
                .swipeActions(edge: .leading) {
                    if !model.isToday {
                        Button { copyEntry(e) } label: { Label("Copy to today", systemImage: "arrow.uturn.forward") }
                            .tint(.brand)
                    }
                }
            }
            if entries.isEmpty {
                Button { addingMeal = meal } label: {
                    Text("Nothing logged yet. Tap to add.")
                        .font(.system(.callout, design: .rounded))
                        .foregroundStyle(Color.brandMuted)
                }
            }
        } header: {
            HStack(spacing: 10) {
                Image(systemName: Self.mealIcon(meal))
                    .scaledFont(15, weight: .semibold, relativeTo: .subheadline, cap: 21)
                    .foregroundStyle(Self.mealTint(meal))
                    .frame(width: 32, height: 32)
                    .background(Self.mealTint(meal).opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(meal)
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(total > 0 ? "\(Int(total)) kcal" : "Nothing yet")
                        .font(.system(.caption, design: .rounded).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.brandMuted)
                }
                Spacer()
                Menu {
                    Button { copy(from: shiftedIso(-1), to: model.iso, meal: meal) } label: {
                        Label("Copy the day before's \(meal.lowercased()) here", systemImage: "doc.on.doc")
                    }
                    if !model.isToday && !entries.isEmpty {
                        Button { copy(from: model.iso, to: Parse.isoString(Date()), meal: meal) } label: {
                            Label("Copy this \(meal.lowercased()) to today", systemImage: "arrow.uturn.forward")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .scaledFont(15, weight: .bold, relativeTo: .subheadline, cap: 21)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Copy \(meal)")
                Button { addingMeal = meal } label: {
                    Image(systemName: "plus")
                        .scaledFont(15, weight: .bold, relativeTo: .subheadline, cap: 21)
                        .foregroundStyle(Color.onBrand)
                        .frame(width: 32, height: 32)
                        .background(Color.brand, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add to \(meal.lowercased())")
            }
            .textCase(nil)
            .padding(.bottom, 4)
        }
    }

    static func mealIcon(_ meal: String) -> String {
        switch meal {
        case "Breakfast": return "sunrise.fill"
        case "Lunch": return "sun.max.fill"
        case "Dinner": return "moon.stars.fill"
        default: return "carrot.fill"
        }
    }

    static func mealTint(_ meal: String) -> Color {
        switch meal {
        case "Breakfast": return .fibre
        case "Lunch": return .brand
        case "Dinner": return .steps
        default: return .water
        }
    }

    // MARK: Activity strip

    private func activityChips(_ d: UserData) -> [ActivityChip.Item] {
        let h = d.health
        let steps = h?.steps ?? 0, goal = d.targetSteps ?? 8000
        var out: [ActivityChip.Item] = [
            .init(icon: "figure.walk", value: Int(steps).formatted(), label: "of \(Int(goal).formatted()) steps", tint: .steps,
                  progress: steps / max(1, goal)),
            .init(icon: "flame.fill", value: h?.activeEnergy.map { "\(Int($0))" } ?? "–", label: "active kcal", tint: .brand),
            .init(icon: "timer", value: h?.exerciseMinutes.map { "\(Int($0))" } ?? "–", label: "exercise min", tint: .fibre),
            .init(icon: "bed.double.fill", value: h?.sleepHours.map { Fmt.hoursMinutes($0) } ?? "–", label: "sleep", tint: .steps),
            .init(icon: "heart.fill", value: h?.restingHR.map { "\(Int($0))" } ?? "–", label: "resting HR", tint: .over),
            .init(icon: "waveform.path.ecg", value: h?.hrv.map { "\(Int($0))" } ?? "–", label: "HRV ms", tint: .water),
        ]
        if let w = d.workouts?.first {
            out.insert(.init(icon: "checkmark.circle.fill", value: w.mins.map { "\(Int($0)) min" } ?? "Done",
                             label: (w.type ?? "Workout").lowercased(), tint: .brand), at: 1)
        }
        return out
    }

    /// Changes when today's meals or weigh-in change, so reminders are rebuilt.
    private var reminderKey: String {
        guard let d = model.data, model.isToday else { return "" }
        return "\(model.iso)|\(Set(d.diary.map(\.meal)).sorted().joined())|\(d.weight?.latestDate ?? "")"
    }

    private func shiftedIso(_ days: Int) -> String {
        guard let d = Parse.isoDate(model.iso), let n = Calendar.current.date(byAdding: .day, value: days, to: d) else { return model.iso }
        return Parse.isoString(n)
    }

    private func copy(from: String, to: String, meal: String?) {
        Task {
            do {
                let n = try await API.call("copyDiary", [from, to, meal ?? ""], as: Int.self)
                copyMessage = n == 0 ? "Nothing to copy from that day." : "Copied \(n) item\(n == 1 ? "" : "s")."
                if to == model.iso { await model.load() } else { model.goToToday() }
            } catch { model.error = error.localizedDescription }
        }
    }

    private func copyEntry(_ e: DiaryEntry) {
        Task {
            do {
                var item: [String: Any] = ["name": e.name, "cals": e.cals, "pro": e.pro, "fib": e.fib]
                if let g = e.grams { item["grams"] = g }
                try await API.run("saveFoodItems", [[item], Parse.isoString(Date()), e.meal])
                copyMessage = "Copied \(e.name) to today."
            } catch { model.error = error.localizedDescription }
        }
    }

    private func undoDelete(_ u: (entry: DiaryEntry, iso: String)) {
        undo = nil
        Task {
            var item: [String: Any] = ["name": u.entry.name, "cals": u.entry.cals, "pro": u.entry.pro, "fib": u.entry.fib]
            if let g = u.entry.grams { item["grams"] = g }
            do {
                try await API.run("saveFoodItems", [[item], u.iso, u.entry.meal])
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    private func showsLightAppetite(_ d: UserData) -> Bool {
        guard model.isToday, AppPrefs.showMounjaro || d.plan?.key == "glp1" else { return false }
        guard Calendar.current.component(.hour, from: Date()) >= 14 else { return false }
        return d.consumedCalories < d.dayTarget * 0.5 && d.consumedProtein < (d.targetProtein ?? 0) * 0.5
    }

    private func logBite(_ b: (name: String, cals: Double, pro: Double, fib: Double)) {
        Task {
            do {
                try await API.run("saveFoodItems", [[["name": b.name, "cals": b.cals, "pro": b.pro, "fib": b.fib]], model.iso, "Snacks"])
                toast = "Added \(b.name)"
                await model.load()
            } catch { model.error = error.localizedDescription }
        }
    }

    private func delete(_ e: DiaryEntry) {
        Task {
            do {
                try await API.run("deleteDiaryEntry", [e.row, model.iso, e.rawName])
                undo = (e, model.iso)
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 22) {
                ZStack {
                    Circle().stroke(Color.brandLine, lineWidth: 14)
                    Circle()
                        .trim(from: 0, to: target > 0 ? min(1, eaten / target) : 0)
                        .stroke(left >= 0 ? Color.brand : Color.over, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.6), value: eaten)
                    VStack(spacing: 2) {
                        Text(Int(abs(left)).formatted())
                            .scaledFont(32, weight: .bold, design: .rounded, relativeTo: .largeTitle).monospacedDigit()
                            .contentTransition(.numericText())
                        Text(left >= 0 ? "kcal left" : "kcal over")
                            .font(.system(.caption, design: .rounded).weight(.medium))
                            .foregroundStyle(left >= 0 ? Color.brandMuted : Color.over)
                    }
                }
                .frame(width: 138, height: 138)
                VStack(alignment: .leading, spacing: 14) {
                    figure("Eaten", Int(eaten).formatted(), "of \(Int(target).formatted())")
                    if let b = data.exercise?.bonus, b > 0 { figure("Activity added", "+\(Int(b))", nil) }
                    if let s = Density.score(cals: eaten, pro: data.consumedProtein, fib: data.consumedFiber), eaten >= 200 {
                        HStack(spacing: 6) {
                            DensityChip(cals: eaten, pro: data.consumedProtein, fib: data.consumedFiber)
                            Text("Food quality").font(.caption).foregroundStyle(Color.brandMuted)
                        }
                        .accessibilityLabel("Food quality today: \(Density.meaning(Density.grade(s)))")
                    }
                }
                Spacer(minLength: 0)
            }
            if let top = data.exercise?.topUp, top > 0 {
                Text("Topped up to the \(Int(data.exercise?.floor ?? 0)) kcal safety minimum.")
                    .font(.caption).foregroundStyle(Color.brandMuted)
            }
        }
        .padding(.vertical, 8)
    }

    private func figure(_ label: String, _ value: String, _ of: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Color.brandMuted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).scaledFont(19, weight: .bold, design: .rounded, relativeTo: .title3).monospacedDigit()
                if let of { Text(of).font(.footnote).foregroundStyle(Color.brandMuted) }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack { Text(value).font(.system(.headline, design: .rounded)); Text(label).font(.caption).foregroundStyle(Color.brandMuted) }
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
                if let error { Text(error).foregroundStyle(Color.over) }
            }
            .brandedList()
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

// MARK: - Date bar

/// The date heading: "TODAY" over the full date, round arrows either side.
/// Tap the date to pick a day; swipe to move.
struct DateBar: View {
    let iso: String
    let isToday: Bool
    var onShift: (Int) -> Void
    var onPick: (Date) -> Void
    var onToday: () -> Void
    @State private var picking = false
    @State private var picked = Date()

    private var date: Date { Parse.isoDate(iso) ?? Date() }

    private var relative: String {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: Date())).day ?? 0
        switch days {
        case 0: return "TODAY"
        case 1: return "YESTERDAY"
        default: return "\(days) DAYS AGO"
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                roundButton("chevron.left", "Previous day") { onShift(-1) }
                Spacer()
                Button { picked = date; picking = true } label: {
                    VStack(spacing: 2) {
                        Text(relative)
                            .font(.system(.caption2, design: .rounded).weight(.bold))
                            .tracking(1.2)
                            .foregroundStyle(isToday ? Color.brand : Color.fibre)
                        Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Pick a day")
                Spacer()
                roundButton("chevron.right", "Next day") { onShift(1) }
                    .disabled(isToday).opacity(isToday ? 0.35 : 1)
            }
            if !isToday {
                Button { onToday() } label: {
                    Label("Back to today", systemImage: "arrow.uturn.forward")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onBrand)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) else { return }
            if v.translation.width < -60 && !isToday { onShift(1) }
            else if v.translation.width > 60 { onShift(-1) }
        })
        .sensoryFeedback(.selection, trigger: iso)
        .sheet(isPresented: $picking) {
            NavigationStack {
                DatePicker("Day", selection: $picked, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Go to a day")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Today") { picking = false; onToday() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Go") { picking = false; onPick(picked) } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func roundButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .scaledFont(16, weight: .semibold, relativeTo: .callout, cap: 22)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .fill(Color.brandCard)
                        .shadow(color: .brandShadow, radius: 6, x: 0, y: 2)
                )
                .overlay(Circle().stroke(Color.brandLine, lineWidth: 1))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// One measure as a tile: icon and name, the figure, and a rounded bar.
struct MetricTile<Extra: View>: View {
    let symbol: String
    let title: String
    let tint: Color
    let value: String
    let of: String
    let progress: Double
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(.footnote, design: .rounded).weight(.medium))
                .foregroundStyle(Color.brandMuted)
                .labelStyle(TintedIconLabel(tint: tint))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .scaledFont(22, weight: .bold, design: .rounded, relativeTo: .title2)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(of)
                    .font(.footnote)
                    .foregroundStyle(Color.brandMuted)
            }
            if Extra.self == EmptyView.self {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.brandLine)
                        Capsule().fill(tint)
                            .frame(width: g.size.width * min(1, max(0, progress)))
                            .animation(.easeOut(duration: 0.5), value: progress)
                    }
                }
                .frame(height: 8)
            } else {
                extra()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.brandCard)
                .shadow(color: .brandShadow, radius: 10, x: 0, y: 4)
        )
    }
}

extension MetricTile where Extra == EmptyView {
    init(symbol: String, title: String, tint: Color, value: String, of: String, progress: Double) {
        self.init(symbol: symbol, title: title, tint: tint, value: value, of: of, progress: progress) { EmptyView() }
    }
}

struct TintedIconLabel: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.icon.foregroundStyle(tint); configuration.title }
    }
}

/// Small soft buttons inside a tile (e.g. +250 water).
struct TileButton: ButtonStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.footnote, design: .rounded).weight(.semibold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(tint.opacity(configuration.isPressed ? 0.28 : 0.14), in: Capsule())
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed)
    }
}

/// A small ring for one of today's goals.
struct GoalRing: View {
    let icon: String
    let label: String
    let value: String
    let progress: Double
    var done = false
    var over = false

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.brandLine, lineWidth: 7)
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(over ? Color.over : (done ? Color.brand : Color.brand.opacity(0.65)),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: done && !over ? "checkmark" : icon)
                    .scaledFont(15, weight: .bold, relativeTo: .subheadline, cap: 21)
                    .foregroundStyle(done && !over ? Color.brand : Color.brandMuted)
            }
            .frame(width: 50, height: 50)
            Text(value).font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(Color.brandMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

struct IsoRef: Identifiable { let iso: String; var id: String { iso } }

struct WeightReasons: Decodable {
    let weight: Double?
    let vsTrend: Double?
    let vsLast: Double?
    let reasons: [Reason]
    let note: String?
    struct Reason: Decodable, Hashable { let icon: String; let title: String; let detail: String }
}

/// "Why is my weight up?" – likely reasons from the day before.
struct ExplainWeightView: View {
    let iso: String
    @Environment(\.dismiss) private var dismiss
    @State private var r: WeightReasons?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let r {
                    Section {
                        if let t = r.vsTrend { LabeledContent("Above your trend", value: Units.amount(t)) }
                        if let l = r.vsLast { LabeledContent("Since your last weigh-in", value: Units.change(l)) }
                    }
                    Section("Likely reasons") {
                        ForEach(r.reasons, id: \.self) { x in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(x.title, systemImage: x.icon).font(.system(.headline, design: .rounded))
                                Text(x.detail).font(.callout).foregroundStyle(Color.brandMuted)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if let n = r.note { Section { Text(n).font(.callout) } }
                } else if let error {
                    Text(error).foregroundStyle(Color.over)
                } else {
                    ProgressView()
                }
            }
            .brandedList()
            .navigationTitle("Why is it up?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do { r = try await API.call("explainWeight", [iso], as: WeightReasons.self) }
                catch { self.error = error.localizedDescription }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A weight with its label. With All three, the three units sit side by side under the label.
struct WeightRow: View {
    let label: String
    let lbs: Double

    var body: some View {
        if Units.weight == .all {
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.subheadline).foregroundStyle(Color.brandMuted)
                HStack(spacing: 0) {
                    cell(Units.w(lbs, .lb))
                    cell(Units.w(lbs, .st))
                    cell(Units.w(lbs, .kg))
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        } else {
            LabeledContent(label, value: Units.w(lbs))
        }
    }

    private func cell(_ text: String) -> some View {
        Text(text)
            .font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}


// MARK: - New Today layout

/// Section header in the rounded style.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded).weight(.bold))
            .foregroundStyle(.primary)
            .textCase(nil)
    }
}

/// "Good morning, Paul" with the logo and the date. Tap the date to pick a day, swipe to move.
struct TodayHeader: View {
    let iso: String
    let isToday: Bool
    let name: String
    var onShift: (Int) -> Void
    var onPick: (Date) -> Void
    var onToday: () -> Void
    @State private var picking = false
    @State private var picked = Date()
    @Environment(\.dynamicTypeSize) private var typeSize

    private var date: Date { Parse.isoDate(iso) ?? Date() }

    private var title: String {
        if isToday {
            let h = Calendar.current.component(.hour, from: Date())
            let greeting = h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
            let first = name.split(separator: " ").first.map(String.init) ?? ""
            return first.isEmpty ? greeting : "\(greeting), \(first)"
        }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: Date())).day ?? 0
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 46, height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                    Button { picked = date; picking = true } label: {
                        HStack(spacing: 4) {
                            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        }
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundStyle(isToday ? Color.brand : Color.fibre)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityHint("Pick a day")
                }
                Spacer(minLength: 4)
            }
            if !isToday {
                Button { onToday() } label: {
                    Label("Back to today", systemImage: "arrow.uturn.forward")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onBrand)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) else { return }
            if v.translation.width < -60 && !isToday { onShift(1) }
            else if v.translation.width > 60 { onShift(-1) }
        })
        .sensoryFeedback(.selection, trigger: iso)
        .sheet(isPresented: $picking) {
            NavigationStack {
                DatePicker("Day", selection: $picked, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Go to a day")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Today") { picking = false; onToday() } }
                        ToolbarItem(placement: .confirmationAction) { Button("Go") { picking = false; onPick(picked) } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .scaledFont(14, weight: .bold, relativeTo: .footnote, cap: 20)
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.brandCard).shadow(color: .brandShadow, radius: 5, x: 0, y: 2))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// The big card at the top of Today: calories left, protein, fibre and water rings, and water buttons.
struct HeroCard: View {
    let data: UserData
    var onWater: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The calorie ring grows with the text inside it.
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 148

    /// Side by side normally; stacked at the accessibility text sizes so nothing is squeezed.
    private var stack: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                                     : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
    }
    private var figures: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                     : AnyLayout(HStackLayout(spacing: 0))
    }

    var body: some View {
        let target = data.dayTarget
        let eaten = data.consumedCalories
        let left = target - eaten
        let water = data.water?.ml ?? 0
        let waterGoal = data.water?.target ?? 2500
        let proGoal = data.targetProtein ?? 0
        let fibGoal = data.targetFiber ?? 0
        VStack(alignment: .leading, spacing: 18) {
            stack {
                ZStack {
                    Circle().stroke(Color.brandLine, lineWidth: 16)
                    Circle()
                        .trim(from: 0, to: target > 0 ? min(1, eaten / target) : 0)
                        .stroke(left >= 0 ? Color.brand : Color.over, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.6), value: eaten)
                    VStack(spacing: 0) {
                        Text(Int(abs(left)).formatted())
                            .scaledFont(34, weight: .bold, design: .rounded, relativeTo: .largeTitle).monospacedDigit()
                            .contentTransition(.numericText())
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(left >= 0 ? "kcal left" : "kcal over")
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .foregroundStyle(left >= 0 ? Color.brandMuted : Color.over)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 14)
                }
                .frame(width: min(max(ringSize, 148), 240), height: min(max(ringSize, 148), 240))
                VStack(alignment: .leading, spacing: 12) {
                    MiniRing(icon: "bolt.fill", title: "Protein", value: "\(Int(data.consumedProtein))", of: "/ \(Int(proGoal)) g",
                             tint: .protein, progress: data.consumedProtein / max(1, proGoal))
                    MiniRing(icon: "leaf.fill", title: "Fibre", value: "\(Int(data.consumedFiber))", of: "/ \(Int(fibGoal)) g",
                             tint: .fibre, progress: data.consumedFiber / max(1, fibGoal))
                    MiniRing(icon: "drop.fill", title: "Water", value: String(format: "%.1f", water / 1000),
                             of: String(format: "/ %.1f L", waterGoal / 1000), tint: .water, progress: water / max(1, waterGoal))
                }
                Spacer(minLength: 0)
            }
            figures {
                figure("Eaten", Int(eaten).formatted())
                figure("Target", Int(target).formatted())
                if let b = data.exercise?.bonus, b > 0 { figure("Activity", "+\(Int(b))") }
                if let s = Density.score(cals: eaten, pro: data.consumedProtein, fib: data.consumedFiber), eaten >= 200 {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Quality").font(.system(.caption, design: .rounded)).foregroundStyle(Color.brandMuted)
                        DensityChip(cals: eaten, pro: data.consumedProtein, fib: data.consumedFiber)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Food quality today: \(Density.meaning(Density.grade(s)))")
                }
            }
            HStack(spacing: 10) {
                Button { onWater(250) } label: { Label("250 ml", systemImage: "drop.fill") }
                    .buttonStyle(TileButton(tint: .water))
                Button { onWater(500) } label: { Label("500 ml", systemImage: "drop.fill") }
                    .buttonStyle(TileButton(tint: .water))
            }
            .contextMenu { Button("Take off 250 ml", systemImage: "minus.circle") { onWater(-250) } }
            if let top = data.exercise?.topUp, top > 0 {
                Text("Topped up to the \(Int(data.exercise?.floor ?? 0)) kcal safety minimum.")
                    .font(.caption).foregroundStyle(Color.brandMuted)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.brandCard)
                .shadow(color: .brandShadow, radius: 14, x: 0, y: 6)
        )
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(.caption, design: .rounded)).foregroundStyle(Color.brandMuted)
            Text(value).scaledFont(18, weight: .bold, design: .rounded, relativeTo: .title3).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small ring with an icon, and the figure beside it.
struct MiniRing: View {
    let icon: String
    let title: String
    let value: String
    let of: String
    let tint: Color
    let progress: Double

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(tint.opacity(0.18), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: progress)
                Image(systemName: progress >= 1 ? "checkmark" : icon)
                    .scaledFont(11, weight: .bold, relativeTo: .caption2, cap: 15)
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(.caption, design: .rounded)).foregroundStyle(Color.brandMuted)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value).font(.system(.subheadline, design: .rounded).weight(.bold)).monospacedDigit()
                    Text(of).font(.system(.caption2, design: .rounded)).foregroundStyle(Color.brandMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row of small cards to swipe across: steps, workout, energy, sleep, heart.
struct ActivityStrip: View {
    let chips: [ActivityChip.Item]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(chips) { ActivityChip(item: $0) }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 8)
        }
    }
}

struct ActivityChip: View {
    @ScaledMetric(relativeTo: .body) private var chipWidth: CGFloat = 124
    struct Item: Identifiable {
        let icon: String
        let value: String
        let label: String
        let tint: Color
        var progress: Double? = nil
        var id: String { icon + label }
    }
    let item: Item

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: item.icon)
                .scaledFont(14, weight: .semibold, relativeTo: .footnote, cap: 20)
                .foregroundStyle(item.tint)
                .frame(width: 30, height: 30)
                .background(item.tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(item.value)
                    .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(item.label)
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if let p = item.progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(item.tint.opacity(0.18))
                        Capsule().fill(item.tint).frame(width: g.size.width * min(1, max(0, p)))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(14)
        .frame(width: min(chipWidth, 240), alignment: .leading)
        .frame(minHeight: min(chipWidth, 240), alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.brandCard)
                .shadow(color: .brandShadow, radius: 8, x: 0, y: 3)
        )
        .accessibilityElement(children: .combine)
    }
}


/// The floating add button. On iOS 26 it is a prominent Liquid Glass button (glass is meant for
/// the one main control floating over content); earlier versions get a solid circle.
struct AddFoodButton: View {
    var action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            Button(action: action) {
                Image(systemName: "plus")
                    .scaledFont(22, weight: .bold, design: .rounded, relativeTo: .title2, cap: 30)
                    .foregroundStyle(Color.onBrand)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .tint(.brand)
            .accessibilityLabel("Add food")
        } else {
            Button(action: action) {
                Image(systemName: "plus")
                    .scaledFont(24, weight: .bold, design: .rounded, relativeTo: .title2, cap: 30)
                    .foregroundStyle(Color.onBrand)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(Color.brand).shadow(color: Color.brand.opacity(0.4), radius: 12, x: 0, y: 6))
            }
            .accessibilityLabel("Add food")
        }
    }
}
