import SwiftUI
import Charts

// MARK: - Shapes

struct WeightHistory: Decodable {
    let goalWeight: Double?
    let points: [Point]
    struct Point: Decodable, Identifiable {
        let iso: String
        let weight: Double?
        let trend: Double?
        var id: String { iso }
        var date: Date { Parse.isoDate(iso) ?? .distantPast }
    }
}

struct ProgressData: Decodable {
    let empty: Bool?
    let start: Double?
    let startSource: String?
    let startIso: String?
    let peak: Peak?
    let current: Double?
    let currentStone: String?
    let lost: Double?
    let goal: Double?
    let pctToGoal: Double?
    let milestones: [Milestone]?
    let next: Milestone?
    let streaks: Streaks?
    let composition: Composition?
    let achievements: Achievements?

    struct Achievements: Decodable {
        let week: [Day]
        let weekScore: Int
        let weekMax: Int
        let streaks: [String: Streak]
        let badges: [Badge]
        let earned: Int
        struct Day: Decodable, Identifiable {
            let iso: String
            let calories: Bool
            let protein: Bool
            let fibre: Bool
            let steps: Bool
            let water: Bool
            let workout: Bool
            var id: String { iso }
            func hit(_ key: String) -> Bool {
                switch key {
                case "calories": return calories
                case "protein": return protein
                case "fibre": return fibre
                case "steps": return steps
                case "water": return water
                default: return workout
                }
            }
        }
        struct Badge: Decodable, Identifiable {
            let id: String
            let icon: String
            let title: String
            let detail: String
            let earned: Bool
        }
    }

    struct Peak: Decodable { let weight: Double; let iso: String }
    struct Milestone: Decodable, Identifiable {
        let weight: Double
        let label: String
        let kind: String
        let stoneText: String?
        let reached: Bool?
        let date: String?
        let approx: Bool?
        let beforeRecords: Bool?
        let toGo: Double?
        var id: String { "\(kind)\(weight)" }
    }
    struct Streaks: Decodable { let weighIn: Streak; let food: Streak }
    struct Streak: Decodable { let current: Int; let best: Int }
    struct Composition: Decodable {
        let points: [CompPoint]
        let fatChange: Double?
        let leanChange: Double?
        let fatShareOfLoss: Double?
        let readings: Int?
        let ignored: Int?
        let from: String?
    }
    struct CompPoint: Decodable, Identifiable {
        let iso: String
        let weight: Double
        let bf: Double
        let fat: Double
        let lean: Double
        var id: String { iso }
        var date: Date { Parse.isoDate(iso) ?? .distantPast }
    }
}

struct WorkoutsData: Decodable {
    let weeks: [Week]
    let types: [TypeCount]
    let workouts: [Item]
    struct Week: Decodable, Identifiable {
        let start: String
        let label: String
        let sessions: Int
        let mins: Double
        let kcal: Double
        let km: Double
        var id: String { start }
    }
    struct TypeCount: Decodable { let type: String; let count: Int }
    struct Item: Decodable, Identifiable {
        let iso: String
        let start: String
        let type: String
        let mins: Double?
        let kcal: Double?
        let km: Double?
        let hr: Double?
        var id: String { iso + start + type }
    }
}

struct HealthDayRow: Decodable, Identifiable {
    let iso: String
    let label: String
    let steps: Double?
    let activeEnergy: Double?
    let restingHR: Double?
    let hrv: Double?
    let sleepHours: Double?
    let exerciseMinutes: Double?
    let bodyFat: Double?
    var id: String { iso }
    var date: Date { Parse.isoDate(iso) ?? .distantPast }
}

struct PatternsData: Decodable {
    let days: Int
    let from: String?
    let insights: [Insight]
    let byDow: [Dow]
    let proteinTarget: Double?
    let needMore: Bool?
    struct Insight: Decodable, Identifiable {
        let icon: String
        let title: String
        let headline: String
        let text: String
        let tone: String
        var id: String { title }
    }
    struct Dow: Decodable, Identifiable {
        let dow: String
        let n: Int
        let cals: Double?
        let pro: Double?
        var id: String { dow }
    }
}

// MARK: - Progress tab

struct ProgressTab: View {
    @State private var progress: ProgressData?
    @State private var history: WeightHistory?
    @State private var range = 90
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { Section { Text(error).foregroundStyle(.orange) } }

                if let p = progress, p.empty != true {
                    Section { summary(p) }
                }

                PlateauBanner()

                if let a = progress?.achievements {
                    RewardsSection(a: a)
                }

                Section {
                    Picker("Range", selection: $range) {
                        Text("30 d").tag(30); Text("90 d").tag(90); Text("1 y").tag(365); Text("All").tag(0)
                    }
                    .pickerStyle(.segmented)
                    if let h = history { weightChart(h) } else { ProgressView() }
                } header: { Text("Weight") }

                if let p = progress, let ms = p.milestones, !ms.isEmpty {
                    Section("Milestones") {
                        ForEach(ms) { m in
                            HStack {
                                Image(systemName: (m.reached ?? false) ? "checkmark.seal.fill" : "circle")
                                    .foregroundStyle((m.reached ?? false) ? .brand : .secondary)
                                VStack(alignment: .leading) {
                                    Text(m.label)
                                    Text(milestoneDetail(m)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(m.stoneText ?? String(format: "%.0f lb", m.weight)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let s = progress?.streaks {
                    Section("Streaks") {
                        LabeledContent("Weigh-ins", value: "\(s.weighIn.current) days (best \(s.weighIn.best))")
                        LabeledContent("Food logged", value: "\(s.food.current) days (best \(s.food.best))")
                        if let a = progress?.achievements {
                            ForEach(RewardsSection.goals, id: \.key) { g in
                                if let st = a.streaks[g.key] {
                                    LabeledContent(g.title, value: "\(st.current) days (best \(st.best))")
                                }
                            }
                        }
                    }
                }

                if let c = progress?.composition, !c.points.isEmpty {
                    Section {
                        compositionChart(c)
                        if let f = c.fatChange, let l = c.leanChange {
                            LabeledContent("Fat", value: Units.change(f))
                            LabeledContent("Lean", value: Units.change(l))
                        }
                        if let share = c.fatShareOfLoss {
                            Text("About \(Int(share))% of what you've lost is fat.").font(.callout)
                        }
                    } header: {
                        Text("Fat vs lean")
                    } footer: {
                        Text("From \(c.readings ?? c.points.count) scale readings\((c.ignored ?? 0) > 0 ? "; \(c.ignored!) odd readings ignored" : ""). Scale body fat is an estimate; the trend matters more than any one reading.")
                    }
                }

                Section {
                    NavigationLink { WorkoutsView() } label: { IconLabel("Workouts", "figure.run") }
                    NavigationLink { HealthHistoryView() } label: { IconLabel("Health history", "heart.text.square") }
                    NavigationLink { PatternsView() } label: { IconLabel("Patterns", "lightbulb") }
                    NavigationLink { ReportsView() } label: { IconLabel("Report for your GP, and export", "doc.text") }
                    NavigationLink { WeeklyReviewView() } label: { IconLabel("Weekly review", "text.bubble") }
                    NavigationLink { PlateauView() } label: { IconLabel("Plateau check", "pause.circle") }
                    NavigationLink { HeartRecoveryView() } label: { IconLabel("Heart and recovery", "heart.text.square") }
                }
            }
            .navigationTitle("Progress")
            .refreshable { await load() }
            .task { if progress == nil { await load() } }
            .onChange(of: range) { _, _ in Task { await loadHistory() } }
        }
    }

    private func load() async {
        do {
            progress = try await API.call("getProgress", as: ProgressData.self)
            error = nil
        } catch { self.error = error.localizedDescription }
        await loadHistory()
    }

    private func loadHistory() async {
        history = try? await API.call("getWeightHistory", [range], as: WeightHistory.self)
    }

    @ViewBuilder private func summary(_ p: ProgressData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let lost = p.lost ?? 0
            let since = p.startIso.flatMap { Parse.isoDate($0) }.map { $0.formatted(.dateTime.day().month(.abbreviated).year()) }
            HStack(alignment: .firstTextBaseline) {
                Text(Units.primary(lost)).font(.system(size: 40, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(lost >= 0 ? "lost" : "gained").foregroundStyle(lost >= 0 ? Color.brandMuted : Color.over)
            }
            if let more = Units.secondary(lost) {
                Text(more).font(.subheadline.weight(.semibold)).foregroundStyle(Color.brandMuted)
            }
            if let since { Text("Since your first weigh-in on \(since)").font(.footnote).foregroundStyle(Color.brandMuted) }
            if Units.weight == .all {
                if let s = p.start { WeightRow(label: "Start", lbs: s) }
                if let c = p.current { WeightRow(label: "Now (trend)", lbs: c) }
            } else {
                Text("From \(Units.w(p.start)) to \(Units.w(p.current))")
                    .font(.callout)
            }
            if let pct = p.pctToGoal, let g = p.goal {
                ProgressView(value: pct / 100) { Text("\(Int(pct))% of the way to \(Units.w(g))") }.tint(.brand)
            }
            if let n = p.next {
                Text("Next: \(n.label) – \(Units.amount(n.toGo ?? 0)) to go").font(.callout)
            }
        }
    }

    private func weightChart(_ h: WeightHistory) -> some View {
        Chart {
            ForEach(h.points) { p in
                if let w = p.weight {
                    PointMark(x: .value("Date", p.date), y: .value("Weight", Units.chart(w)))
                        .symbolSize(12).foregroundStyle(.gray.opacity(0.6))
                }
                if let t = p.trend {
                    LineMark(x: .value("Date", p.date), y: .value("Trend", Units.chart(t)))
                        .foregroundStyle(.blue).interpolationMethod(.monotone)
                }
            }
            if let g = h.goalWeight {
                RuleMark(y: .value("Goal", Units.chart(g))).foregroundStyle(.brand).lineStyle(StrokeStyle(dash: [4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(Units.chartUnit)
        .frame(height: 220)
    }

    private func compositionChart(_ c: ProgressData.Composition) -> some View {
        Chart {
            ForEach(c.points) { p in
                LineMark(x: .value("Date", p.date), y: .value(Units.chartUnit, Units.chart(p.fat))).foregroundStyle(by: .value("Type", "Fat"))
                LineMark(x: .value("Date", p.date), y: .value(Units.chartUnit, Units.chart(p.lean))).foregroundStyle(by: .value("Type", "Lean"))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 180)
    }

    private func milestoneDetail(_ m: ProgressData.Milestone) -> String {
        if m.beforeRecords ?? false { return "Before your records start" }
        if m.reached ?? false, let d = m.date { return "Reached \(d)\((m.approx ?? false) ? " (approx.)" : "")" }
        if let t = m.toGo { return "\(Units.amount(t)) to go" }
        return ""
    }
}

// MARK: - Workouts

struct WorkoutsView: View {
    @State private var data: WorkoutsData?
    @State private var error: String?

    private func detail(_ w: WorkoutsData.Item) -> String {
        var parts: [String] = ["\(w.iso) \(w.start)", "\(Int(w.mins ?? 0)) min"]
        if let k = w.kcal { parts.append("\(Int(k)) kcal") }
        if let km = w.km { parts.append(String(format: "%.2f km", km)) }
        if let hr = w.hr { parts.append("avg HR \(Int(hr))") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            if let d = data {
                Section("Minutes per week") {
                    Chart(d.weeks) { w in
                        BarMark(x: .value("Week", w.label), y: .value("Minutes", w.mins))
                    }
                    .frame(height: 180)
                }
                Section("Recent") {
                    ForEach(d.workouts.prefix(40)) { w in
                        VStack(alignment: .leading) {
                            Text(w.type).bold()
                            Text(detail(w)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Workouts")
        .task {
            do { data = try await API.call("getWorkouts", [Parse.isoString(Date())], as: WorkoutsData.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Health history

struct HealthHistoryView: View {
    @State private var rows: [HealthDayRow] = []
    @State private var days = 30
    @State private var error: String?

    var body: some View {
        List {
            Picker("Range", selection: $days) {
                Text("14 d").tag(14); Text("30 d").tag(30); Text("90 d").tag(90)
            }
            .pickerStyle(.segmented)
            if let error { Text(error).foregroundStyle(.orange) }
            chart("Steps", \.steps, .brand)
            chart("Sleep", \.sleepHours, Color.steps, hoursMinutes: true)
            chart("Resting heart rate", \.restingHR, .red)
            chart("HRV (ms)", \.hrv, .purple)
            chart("Active energy (kcal)", \.activeEnergy, .orange)
        }
        .navigationTitle("Health history")
        .task(id: days) {
            do { rows = try await API.call("getHealthHistory", [days, Parse.isoString(Date())], as: [HealthDayRow].self) }
            catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private func chart(_ title: String, _ key: KeyPath<HealthDayRow, Double?>, _ color: Color, hoursMinutes: Bool = false) -> some View {
        let vals = rows.compactMap { r in r[keyPath: key].map { (r.date, $0) } }
        Section {
            if vals.isEmpty {
                Text("No data").foregroundStyle(.secondary)
            } else {
                Chart(vals, id: \.0) { v in
                    BarMark(x: .value("Day", v.0, unit: .day), y: .value(title, v.1)).foregroundStyle(color)
                }
                .frame(height: 140)
                let avg = vals.reduce(0) { $0 + $1.1 } / Double(vals.count)
                LabeledContent("Average", value: hoursMinutes ? Fmt.hoursMinutes(avg) : (avg >= 100 ? "\(Int(avg))" : String(format: "%.1f", avg)))
            }
        } header: { Text(title) }
    }
}

// MARK: - Patterns

struct PatternsView: View {
    @State private var data: PatternsData?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            if let d = data {
                Section {
                    Text("From \(d.days) fully logged days\(d.from.map { " since \($0)" } ?? "").")
                        .font(.callout).foregroundStyle(.secondary)
                    if d.needMore ?? false {
                        Text("Log a few more full days for more insights.").font(.callout)
                    }
                }
                ForEach(d.insights) { i in
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(i.icon) \(i.title)").font(.caption).foregroundStyle(.secondary)
                            Text(i.headline).font(.headline)
                                .foregroundStyle(i.tone == "warn" ? .orange : (i.tone == "good" ? .brand : .primary))
                            Text(i.text).font(.callout)
                        }
                    }
                }
                Section("Calories by day of week") {
                    Chart(d.byDow.filter { $0.cals != nil }) { x in
                        BarMark(x: .value("Day", x.dow), y: .value("kcal", x.cals ?? 0))
                    }
                    .frame(height: 160)
                }
            } else if error == nil { ProgressView() }
        }
        .navigationTitle("Patterns")
        .task {
            do { data = try await API.call("getPatterns", as: PatternsData.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}
