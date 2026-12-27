import SwiftUI
import Charts

// Strength log, muscle balance and the weekly activity guideline.
// The data and rules live in Runtime/Strength.js.

// MARK: - Shapes

struct StrengthCatalogueItem: Decodable, Identifiable {
    let name: String
    let group: String
    let bodyweight: Bool
    let timed: Bool
    var id: String { name }
}

struct StrengthSetEntry: Decodable, Identifiable {
    let id: String
    let number: Int
    let reps: Int
    let weightKg: Double
    let time: String

    enum CodingKeys: String, CodingKey {
        case id, reps, weightKg, time
        case number = "set"
    }
}

struct StrengthDay: Decodable {
    let iso: String
    let exercises: [Exercise]

    struct Exercise: Decodable, Identifiable {
        let name: String
        let group: String
        let sets: [StrengthSetEntry]
        var id: String { name }
    }
}

struct StrengthLogResult: Decodable {
    let id: String
    let number: Int
    let isPR: Bool
    let prKind: String?
    let suggestion: String?

    enum CodingKeys: String, CodingKey {
        case id, isPR, prKind, suggestion
        case number = "set"
    }
}

struct StrengthSummary: Decodable {
    let exercises: [Exercise]
    let sessionsThisWeek: Int

    struct Exercise: Decodable, Identifiable {
        let name: String
        let group: String
        let lastIso: String
        let lastTop: Top
        let bestE1rm: Double?
        let suggestion: String?
        var id: String { name }
    }
    struct Top: Decodable {
        let weightKg: Double
        let reps: Int
    }
}

struct StrengthHistory: Decodable {
    let name: String
    let sessions: [Session]
    let bestWeightKg: Double?
    let bestE1rm: Double?
    let last: Last?
    let suggestion: String?

    struct Session: Decodable, Identifiable {
        let iso: String
        let topWeightKg: Double
        let bestE1rm: Double?
        let totalReps: Int
        let sets: Int
        var id: String { iso }
    }
    struct Last: Decodable {
        let iso: String
        let sets: [StrengthSetEntry]
    }
}

struct MuscleBalance: Decodable {
    let days: Int
    let groups: [Group]
    let missing: [String]

    struct Group: Decodable, Identifiable {
        let group: String
        let sets: Int
        let lastIso: String?
        var id: String { group }
    }
}

struct ActivityGuideline: Decodable {
    let weekStart: String
    let weekEnd: String
    let activeMinutes: Int
    let activeTarget: Int
    let strengthDays: Int
    let strengthTarget: Int
    let days: [Day]
    let met: Bool
    let message: String

    struct Day: Decodable, Identifiable {
        let iso: String
        let minutes: Int
        let strength: Bool
        var id: String { iso }
    }
}

// MARK: - Units and wording

/// Gym weights are stored in kilograms; this only changes how they're shown and typed.
enum StrengthUnit: String, CaseIterable, Identifiable {
    case kg, lb

    var id: String { rawValue }
    /// One press of + or -.
    var step: Double { self == .kg ? 1 : 2.5 }
    private var perKg: Double { self == .kg ? 1 : 2.2046226218 }

    func fromKg(_ kg: Double) -> Double {
        let places: Double = self == .kg ? 100 : 10
        return (kg * perKg * places).rounded() / places
    }

    func toKg(_ value: Double) -> Double { (value / perKg * 100).rounded() / 100 }

    func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

    func text(_ kg: Double) -> String { "\(number(fromKg(kg))) \(rawValue)" }

    /// The backend words its suggestions in kilograms; show the nearest plate jump in pounds.
    func suggestion(_ text: String) -> String {
        if self == .kg { return text }
        return text.replacingOccurrences(of: "+2.5 kg", with: "+5 lb")
            .replacingOccurrences(of: "+5 kg", with: "+10 lb")
    }

    func setText(reps: Int, kg: Double, timed: Bool) -> String {
        let count = timed ? "\(reps) seconds" : (reps == 1 ? "1 rep" : "\(reps) reps")
        return kg > 0 ? "\(count) at \(text(kg))" : count
    }
}

private enum StrengthText {
    static let groups = ["quads", "hamstrings", "glutes", "chest", "back", "shoulders", "arms", "core", "calves"]

    static func group(_ key: String) -> String {
        switch key {
        case "quads": return "Quads (front of thigh)"
        case "hamstrings": return "Hamstrings (back of thigh)"
        default: return key.capitalized
        }
    }

    /// Midday, so the day doesn't slip when the phone is in another time zone.
    static func date(_ iso: String) -> Date {
        (Parse.isoDate(iso) ?? Date()).addingTimeInterval(43_200)
    }

    static func shortDay(_ iso: String) -> String {
        date(iso).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func record(_ kind: String?) -> String {
        switch kind {
        case "weight": return "New record: your heaviest weight"
        case "reps": return "New record: most reps at this weight"
        case "e1rm": return "New record: best estimated one-rep max"
        default: return "New personal record"
        }
    }

    static func isTimed(_ name: String, in catalogue: [StrengthCatalogueItem]) -> Bool {
        catalogue.first { $0.name == name }?.timed ?? false
    }
}

// MARK: - Strength home

struct StrengthHomeView: View {
    @AppStorage("strengthUnit") private var unit: StrengthUnit = .kg
    @State private var day: StrengthDay?
    @State private var summary: StrengthSummary?
    @State private var catalogue: [StrengthCatalogueItem] = []
    @State private var showingLog = false
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Color.over) }
            Section { logButton }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            todaySections
            exercisesSection
            linksSection
            unitSection
        }
        .brandedList()
        .navigationTitle("Strength")
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showingLog, onDismiss: { Task { await load() } }) {
            LogStrengthSetView()
        }
    }

    private var logButton: some View {
        Button {
            showingLog = true
        } label: {
            Label("Log a set", systemImage: "plus.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color.onBrand)
    }

    @ViewBuilder private var todaySections: some View {
        if let day {
            if day.exercises.isEmpty {
                Section("Today") {
                    Text("No sets yet today.").foregroundStyle(Color.brandMuted)
                }
            } else {
                ForEach(day.exercises) { exercise in
                    todaySection(exercise)
                }
            }
        } else if error == nil {
            ProgressView()
        }
    }

    private func todaySection(_ exercise: StrengthDay.Exercise) -> some View {
        Section("Today: \(exercise.name)") {
            ForEach(exercise.sets) { item in
                LabeledContent("Set \(item.number)",
                               value: unit.setText(reps: item.reps, kg: item.weightKg,
                                                   timed: StrengthText.isTimed(exercise.name, in: catalogue)))
                    .swipeActions {
                        Button(role: .destructive) {
                            Task { await delete(item.id) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }
        }
    }

    @ViewBuilder private var exercisesSection: some View {
        if let summary, !summary.exercises.isEmpty {
            Section {
                ForEach(summary.exercises) { exercise in
                    NavigationLink {
                        ExerciseHistoryView(name: exercise.name)
                    } label: {
                        StrengthExerciseRow(exercise: exercise, unit: unit,
                                            timed: StrengthText.isTimed(exercise.name, in: catalogue))
                    }
                }
            } header: {
                Text("Your exercises")
            } footer: {
                Text(summary.sessionsThisWeek == 1 ? "1 strength day this week." : "\(summary.sessionsThisWeek) strength days this week.")
            }
        }
    }

    private var linksSection: some View {
        Section {
            NavigationLink { MuscleBalanceView() } label: { IconLabel("Muscle balance", "chart.bar.xaxis", tint: Color.steps) }
            NavigationLink { ActivityGuidelineView() } label: { IconLabel("Weekly activity", "figure.walk", tint: Color.steps) }
        }
    }

    private var unitSection: some View {
        Section("Weight unit") {
            Picker("Weight unit", selection: $unit) {
                ForEach(StrengthUnit.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func load() async {
        do {
            catalogue = try await API.call("getExerciseCatalogue", as: [StrengthCatalogueItem].self)
            day = try await API.call("getStrengthDay", as: StrengthDay.self)
            summary = try await API.call("getStrengthSummary", as: StrengthSummary.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete(_ id: String) async {
        var failure: String?
        do { try await API.run("deleteStrengthSet", [id]) }
        catch { failure = error.localizedDescription }
        await load()
        if let failure { error = failure }
    }
}

private struct StrengthExerciseRow: View {
    let exercise: StrengthSummary.Exercise
    let unit: StrengthUnit
    let timed: Bool

    private var lastText: String {
        let top = unit.setText(reps: exercise.lastTop.reps, kg: exercise.lastTop.weightKg, timed: timed)
        return "\(StrengthText.shortDay(exercise.lastIso)): \(top)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(exercise.name)
                .font(.system(.body, design: .rounded).weight(.semibold))
            Text(lastText)
                .font(.caption)
                .foregroundStyle(Color.brandMuted)
            if let suggestion = exercise.suggestion {
                Text(unit.suggestion(suggestion))
                    .font(.caption)
                    .foregroundStyle(Color.brand)
            }
        }
    }
}

// MARK: - Logging a set

private struct LogStrengthSetView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("strengthUnit") private var unit: StrengthUnit = .kg
    @State private var catalogue: [StrengthCatalogueItem] = []
    @State private var recent: [StrengthSummary.Exercise] = []
    @State private var exercise = ""
    @State private var reps = 8
    @State private var weightText = "0"
    @State private var result: StrengthLogResult?
    @State private var records = 0
    @State private var busy = false
    @State private var error: String?
    @FocusState private var typingWeight: Bool

    private var timed: Bool { StrengthText.isTimed(exercise, in: catalogue) }

    private var weight: Double? {
        let text = weightText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? 0 : Double(text)
    }

    var body: some View {
        NavigationStack {
            Form {
                exerciseSection
                amountSection
                buttonSection
                resultSection
            }
            .brandedList()
            .navigationTitle("Log a set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarItems }
            .task { await load() }
            .sensoryFeedback(.success, trigger: records)
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Close keyboard") { typingWeight = false }
        }
    }

    private var exerciseSection: some View {
        Section("Exercise") {
            NavigationLink {
                StrengthExercisePicker(catalogue: catalogue, recent: recent.map(\.name)) { name in
                    choose(name)
                }
            } label: {
                Text(exercise.isEmpty ? "Choose an exercise" : exercise)
                    .frame(minHeight: 44)
            }
        }
    }

    private var amountSection: some View {
        Section {
            Stepper(value: $reps, in: 1...(timed ? 600 : 100), step: timed ? 5 : 1) {
                Text(timed ? "Seconds: \(reps)" : "Reps: \(reps)")
            }
            weightRow
        } footer: {
            Text("Use 0 for bodyweight.")
        }
    }

    private var weightRow: some View {
        HStack(spacing: 8) {
            Text("Weight (\(unit.rawValue))")
            Spacer()
            stepButton("minus.circle", label: "Less weight", by: -unit.step)
            TextField("0", text: $weightText)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .focused($typingWeight)
                .frame(minWidth: 56, maxWidth: 90, minHeight: 44)
                .accessibilityLabel("Weight in \(unit == .kg ? "kilograms" : "pounds")")
            stepButton("plus.circle", label: "More weight", by: unit.step)
        }
    }

    private func stepButton(_ symbol: String, label: String, by amount: Double) -> some View {
        Button {
            let value = min(max((weight ?? 0) + amount, 0), unit.fromKg(500))
            weightText = unit.number(value)
        } label: {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private var buttonSection: some View {
        Section {
            Button {
                Task { await save() }
            } label: {
                Text("Log set")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onBrand)
            .disabled(exercise.isEmpty || busy)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder private var resultSection: some View {
        if let error { Text(error).foregroundStyle(Color.over) }
        if let result {
            Section {
                Label("Set \(result.number) logged", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.brand)
                if result.isPR {
                    Label(StrengthText.record(result.prKind), systemImage: "trophy.fill")
                        .font(.headline)
                        .foregroundStyle(Color.fibre)
                }
                if let suggestion = result.suggestion {
                    Text(unit.suggestion(suggestion)).font(.callout)
                }
            }
        }
    }

    private func choose(_ name: String) {
        exercise = name
        result = nil
        error = nil
        if let previous = recent.first(where: { $0.name == name }) {
            reps = previous.lastTop.reps
            weightText = unit.number(unit.fromKg(previous.lastTop.weightKg))
        } else {
            reps = StrengthText.isTimed(name, in: catalogue) ? 30 : 8
            weightText = "0"
        }
    }

    private func load() async {
        // Runs again on returning from the picker, so only load once.
        guard catalogue.isEmpty else { return }
        do {
            recent = try await API.call("getStrengthSummary", as: StrengthSummary.self).exercises
            catalogue = try await API.call("getExerciseCatalogue", as: [StrengthCatalogueItem].self)
            if exercise.isEmpty, let first = recent.first { choose(first.name) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() async {
        guard let value = weight else {
            error = "Enter the weight as a number."
            return
        }
        typingWeight = false
        busy = true
        defer { busy = false }
        let entry: [String: Any] = ["exercise": exercise, "reps": reps, "weightKg": unit.toKg(value)]
        do {
            let saved = try await API.call("logStrengthSet", [entry], as: StrengthLogResult.self)
            result = saved
            error = nil
            if saved.isPR { records += 1 }
        } catch {
            result = nil
            self.error = error.localizedDescription
        }
    }
}

private struct StrengthExercisePicker: View {
    let catalogue: [StrengthCatalogueItem]
    let recent: [String]
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    init(catalogue: [StrengthCatalogueItem], recent: [String], onPick: @escaping (String) -> Void) {
        self.catalogue = catalogue
        self.recent = recent
        self.onPick = onPick
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isNewName: Bool {
        if query.isEmpty { return false }
        let names = catalogue.map(\.name) + recent
        return !names.contains { $0.caseInsensitiveCompare(query) == .orderedSame }
    }

    private func matching(_ names: [String]) -> [String] {
        query.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if isNewName {
                Section("Your own exercise") { row(query, title: "Add \"\(query)\"") }
            }
            nameSection("Recent", names: matching(Array(recent.prefix(8))))
            ForEach(StrengthText.groups, id: \.self) { group in
                nameSection(StrengthText.group(group),
                            names: matching(catalogue.filter { $0.group == group }.map(\.name)))
            }
        }
        .brandedList()
        .navigationTitle("Exercise")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search or add your own")
    }

    @ViewBuilder private func nameSection(_ title: String, names: [String]) -> some View {
        if !names.isEmpty {
            Section(title) {
                ForEach(names, id: \.self) { name in
                    row(name, title: name)
                }
            }
        }
    }

    private func row(_ name: String, title: String) -> some View {
        Button {
            onPick(name)
            dismiss()
        } label: {
            Text(title)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Exercise history

private struct StrengthChartPoint: Identifiable {
    let date: Date
    let value: Double
    let series: String
    var id: String { "\(series)\(date.timeIntervalSince1970)" }
}

struct ExerciseHistoryView: View {
    let name: String

    @AppStorage("strengthUnit") private var unit: StrengthUnit = .kg
    @State private var history: StrengthHistory?
    @State private var catalogue: [StrengthCatalogueItem] = []
    @State private var days = 90
    @State private var error: String?

    init(name: String) {
        self.name = name
    }

    private var timed: Bool { StrengthText.isTimed(name, in: catalogue) }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Color.over) }
            Picker("Range", selection: $days) {
                Text("3 months").tag(90)
                Text("1 year").tag(365)
                Text("All").tag(3650)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if let history {
                chartSection(history)
                bestsSection(history)
                sessionsSection(history)
            } else if error == nil {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle(name)
        .task(id: days) { await load() }
    }

    private func points(_ history: StrengthHistory) -> [StrengthChartPoint] {
        let weighted = history.sessions.contains { $0.topWeightKg > 0 }
        var out: [StrengthChartPoint] = []
        for session in history.sessions {
            let date = StrengthText.date(session.iso)
            if weighted {
                out.append(StrengthChartPoint(date: date, value: unit.fromKg(session.topWeightKg), series: "Top weight"))
                if let estimate = session.bestE1rm {
                    out.append(StrengthChartPoint(date: date, value: unit.fromKg(estimate), series: "Estimated 1RM"))
                }
            } else {
                out.append(StrengthChartPoint(date: date, value: Double(session.totalReps),
                                              series: timed ? "Total seconds" : "Total reps"))
            }
        }
        return out
    }

    @ViewBuilder private func chartSection(_ history: StrengthHistory) -> some View {
        if history.sessions.isEmpty {
            Text("No sessions in this range yet.").foregroundStyle(Color.brandMuted)
        } else {
            Section("Trend") {
                chart(points(history))
            }
        }
    }

    private func chart(_ points: [StrengthChartPoint]) -> some View {
        let weighted = points.contains { $0.series == "Top weight" }
        let names: [String] = weighted ? ["Top weight", "Estimated 1RM"] : [timed ? "Total seconds" : "Total reps"]
        let colours: [Color] = weighted ? [Color.protein, Color.brand] : [Color.brand]
        return Chart(points) { point in
            LineMark(x: .value("Date", point.date), y: .value("Amount", point.value))
                .foregroundStyle(by: .value("Measure", point.series))
                .symbol(by: .value("Measure", point.series))
        }
        .chartForegroundStyleScale(domain: names, range: colours)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(weighted ? unit.rawValue : (timed ? "seconds" : "reps"))
        .frame(height: 220)
    }

    @ViewBuilder private func bestsSection(_ history: StrengthHistory) -> some View {
        if history.last != nil {
            Section("Best so far") {
                if let best = history.bestWeightKg, best > 0 {
                    LabeledContent("Heaviest weight", value: unit.text(best))
                }
                if let estimate = history.bestE1rm {
                    LabeledContent("Estimated one-rep max", value: unit.text(estimate))
                }
                if let suggestion = history.suggestion {
                    Text(unit.suggestion(suggestion)).foregroundStyle(Color.brand)
                } else if let last = history.last {
                    lastSets(last)
                }
            }
        }
    }

    private func lastSets(_ last: StrengthHistory.Last) -> some View {
        let parts = last.sets.map { unit.setText(reps: $0.reps, kg: $0.weightKg, timed: timed) }
        return VStack(alignment: .leading, spacing: 3) {
            Text("Last time, \(StrengthText.shortDay(last.iso))")
            Text(parts.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(Color.brandMuted)
        }
    }

    @ViewBuilder private func sessionsSection(_ history: StrengthHistory) -> some View {
        if !history.sessions.isEmpty {
            Section("Sessions") {
                ForEach(Array(history.sessions.reversed())) { session in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(StrengthText.shortDay(session.iso))
                            .font(.system(.body, design: .rounded).weight(.semibold))
                        Text(detail(session))
                            .font(.caption)
                            .foregroundStyle(Color.brandMuted)
                    }
                }
            }
        }
    }

    private func detail(_ session: StrengthHistory.Session) -> String {
        var parts: [String] = [session.sets == 1 ? "1 set" : "\(session.sets) sets"]
        parts.append(timed ? "\(session.totalReps) seconds" : "\(session.totalReps) reps")
        if session.topWeightKg > 0 { parts.append("top \(unit.text(session.topWeightKg))") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        do {
            catalogue = try await API.call("getExerciseCatalogue", as: [StrengthCatalogueItem].self)
            history = try await API.call("getExerciseHistory", [name, days], as: StrengthHistory.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Muscle balance

struct MuscleBalanceView: View {
    @State private var balance: MuscleBalance?
    @State private var days = 7
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Color.over) }
            Picker("Period", selection: $days) {
                Text("7 days").tag(7)
                Text("14 days").tag(14)
                Text("28 days").tag(28)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if let balance {
                setsSection(balance)
                missingSection(balance)
            } else if error == nil {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle("Muscle balance")
        .task(id: days) { await load() }
    }

    private func setsSection(_ balance: MuscleBalance) -> some View {
        let most = max(balance.groups.map(\.sets).max() ?? 0, 1)
        return Section("Sets by muscle group") {
            ForEach(balance.groups) { item in
                row(item, most: most)
            }
        }
    }

    private func row(_ item: MuscleBalance.Group, most: Int) -> some View {
        let count = item.sets == 1 ? "1 set" : "\(item.sets) sets"
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(StrengthText.group(item.group))
                Spacer()
                Text(count).foregroundStyle(Color.brandMuted)
            }
            ProgressView(value: Double(item.sets), total: Double(most))
                .tint(.brand)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func missingSection(_ balance: MuscleBalance) -> some View {
        if !balance.missing.isEmpty {
            Section(balance.days == 7 ? "Not trained this week" : "Not trained in the last \(balance.days) days") {
                ForEach(balance.missing, id: \.self) { group in
                    Text(StrengthText.group(group))
                }
            }
        }
    }

    private func load() async {
        do {
            balance = try await API.call("getMuscleBalance", [days], as: MuscleBalance.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Weekly activity guideline

private struct ActivityGoalBar: View {
    let title: String
    let value: Int
    let target: Int
    let unitName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
            Text("\(value) of \(target) \(unitName)")
                .font(.footnote)
                .foregroundStyle(Color.brandMuted)
            ProgressView(value: Double(min(max(value, 0), target)), total: Double(max(target, 1)))
                .tint(value >= target ? Color.brand : Color.steps)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ActivityGoals: View {
    let week: ActivityGuideline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ActivityGoalBar(title: "Active minutes", value: week.activeMinutes,
                            target: week.activeTarget, unitName: "minutes")
            ActivityGoalBar(title: "Strength days", value: week.strengthDays,
                            target: week.strengthTarget, unitName: "days")
            Text(week.message).font(.callout)
        }
    }
}

struct ActivityGuidelineView: View {
    @State private var week: ActivityGuideline?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Color.over) }
            if let week {
                Section("\(StrengthText.shortDay(week.weekStart)) to \(StrengthText.shortDay(week.weekEnd))") {
                    ActivityGoals(week: week)
                }
                daysSection(week)
            } else if error == nil {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle("Weekly activity")
        .refreshable { await load() }
        .task { await load() }
    }

    private func daysSection(_ week: ActivityGuideline) -> some View {
        Section {
            ForEach(week.days) { day in
                dayRow(day)
            }
        } header: {
            Text("Day by day")
        } footer: {
            Text("The NHS suggests that adults do at least 150 minutes of moderate activity a week, and strengthening exercises on 2 or more days. This is general guidance, not medical advice.")
        }
    }

    private func dayRow(_ day: ActivityGuideline.Day) -> some View {
        HStack(spacing: 10) {
            Text(StrengthText.shortDay(day.iso))
            Spacer()
            if day.strength {
                Image(systemName: "dumbbell.fill")
                    .foregroundStyle(Color.steps)
                    .accessibilityLabel("Strength day")
            }
            Text("\(day.minutes) min")
                .foregroundStyle(Color.brandMuted)
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            week = try await API.call("getActivityGuideline", as: ActivityGuideline.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Compact version for Today or Progress. Loads itself.
struct ActivityGuidelineCard: View {
    @State private var week: ActivityGuideline?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Activity this week")
                .font(.system(.headline, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            if let week {
                ActivityGoals(week: week)
            } else if let error {
                Text(error).font(.footnote).foregroundStyle(Color.over)
            } else {
                ProgressView()
            }
        }
        .card()
        .task { await load() }
    }

    private func load() async {
        do {
            week = try await API.call("getActivityGuideline", as: ActivityGuideline.self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
