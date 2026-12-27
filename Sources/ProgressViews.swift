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
    let forecast: Forecast?

    struct Forecast: Decodable {
        let perWeek: Double
        let basisDays: Int
        let status: String?
        let goalIso: String?
        let goalIsoFast: String?
        let goalIsoSlow: String?
        let nextIso: String?
        let nextLabel: String?
    }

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
                if let error { Section { Text(error).foregroundStyle(Color.fibre) } }

                if let p = progress, p.empty != true {
                    Section { ProgressHero(p: p) }
                        .listRowBackground(
                            LinearGradient(colors: [Color.brand, Color.brand.opacity(0.9)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                }

                if let p = progress, p.empty != true, let f = p.forecast {
                    ForecastSection(f: f, goal: p.goal)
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
                } header: { Text("Weight").font(.system(.footnote, design: .rounded).weight(.semibold)) }

                if let p = progress, let ms = p.milestones, !ms.isEmpty {
                    Section("Milestones") {
                        ForEach(ms) { m in
                            HStack {
                                Image(systemName: (m.reached ?? false) ? "checkmark.seal.fill" : "circle")
                                    .foregroundStyle((m.reached ?? false) ? Color.brand : Color.brandMuted)
                                VStack(alignment: .leading) {
                                    Text(m.label)
                                    Text(milestoneDetail(m)).font(.caption).foregroundStyle(Color.brandMuted)
                                }
                                Spacer()
                                Text(m.stoneText ?? String(format: "%.0f lb", m.weight))
                                    .font(.system(.subheadline, design: .rounded).weight(.medium))
                                    .foregroundStyle(Color.brandMuted)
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
                        Text("Fat vs lean").font(.system(.footnote, design: .rounded).weight(.semibold))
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
                    NavigationLink { WeightFactorsView() } label: { IconLabel("What affects your weight", "chart.bar.xaxis") }
                    NavigationLink { HeartRecoveryView() } label: { IconLabel("Heart and recovery", "heart.text.square") }
                    NavigationLink { HeartZonesView() } label: { IconLabel("Heart rate zones", "heart.circle") }
                    NavigationLink { ActivityGuidelineView() } label: { IconLabel("Activity this week (NHS guideline)", "figure.walk") }
                    NavigationLink { MuscleBalanceView() } label: { IconLabel("Muscle balance", "figure.strengthtraining.traditional") }
                }
            }
            .brandedList()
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
                Text(Units.primary(lost))
                    .scaledFont(40, weight: .bold, design: .rounded, relativeTo: .largeTitle)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(lost >= 0 ? "lost" : "gained")
                    .foregroundStyle(lost >= 0 ? Color.brandMuted : Color.over)
            }
            if let more = Units.secondary(lost) {
                Text(more)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(Color.brandMuted)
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
                        .symbolSize(12).foregroundStyle(Color.brandMuted.opacity(0.55))
                }
                if let t = p.trend {
                    LineMark(x: .value("Date", p.date), y: .value("Trend", Units.chart(t)))
                        .foregroundStyle(Color.protein).interpolationMethod(.monotone)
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
            if let error { Text(error).foregroundStyle(Color.fibre) }
            if let d = data {
                Section("Minutes per week") {
                    Chart(d.weeks) { w in
                        BarMark(x: .value("Week", w.label), y: .value("Minutes", w.mins))
                            .foregroundStyle(Color.brand)
                    }
                    .frame(height: 180)
                }
                Section("Recent") {
                    ForEach(d.workouts.prefix(40)) { w in
                        VStack(alignment: .leading) {
                            Text(w.type).font(.system(.body, design: .rounded).weight(.semibold))
                            Text(detail(w)).font(.caption).foregroundStyle(Color.brandMuted)
                        }
                    }
                }
            } else { ProgressView() }
        }
        .brandedList()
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
            if let error { Text(error).foregroundStyle(Color.fibre) }
            chart("Steps", \.steps, .brand)
            chart("Sleep", \.sleepHours, Color.steps, hoursMinutes: true)
            chart("Resting heart rate", \.restingHR, .over)
            chart("HRV (ms)", \.hrv, .water)
            chart("Active energy (kcal)", \.activeEnergy, .fibre)
        }
        .brandedList()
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
                Text("No data").foregroundStyle(Color.brandMuted)
            } else {
                Chart(vals, id: \.0) { v in
                    BarMark(x: .value("Day", v.0, unit: .day), y: .value(title, v.1)).foregroundStyle(color)
                }
                .frame(height: 140)
                let avg = vals.reduce(0) { $0 + $1.1 } / Double(vals.count)
                LabeledContent("Average", value: hoursMinutes ? Fmt.hoursMinutes(avg) : (avg >= 100 ? "\(Int(avg))" : String(format: "%.1f", avg)))
            }
        } header: { Text(title).font(.system(.footnote, design: .rounded).weight(.semibold)) }
    }
}

// MARK: - Patterns

struct PatternsView: View {
    @State private var data: PatternsData?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(Color.fibre) }
            if let d = data {
                Section {
                    Text("From \(d.days) fully logged days\(d.from.map { " since \($0)" } ?? "").")
                        .font(.callout).foregroundStyle(Color.brandMuted)
                    if d.needMore ?? false {
                        Text("Log a few more full days for more insights.").font(.callout)
                    }
                }
                ForEach(d.insights) { i in
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(i.icon) \(i.title)").font(.caption).foregroundStyle(Color.brandMuted)
                            Text(i.headline)
                                .font(.system(.headline, design: .rounded))
                                .foregroundStyle(i.tone == "warn" ? Color.fibre : (i.tone == "good" ? Color.brand : .primary))
                            Text(i.text).font(.callout)
                        }
                    }
                }
                Section("Calories by day of week") {
                    Chart(d.byDow.filter { $0.cals != nil }) { x in
                        BarMark(x: .value("Day", x.dow), y: .value("kcal", x.cals ?? 0))
                            .foregroundStyle(Color.brand)
                    }
                    .frame(height: 160)
                }
            } else if error == nil { ProgressView() }
        }
        .brandedList()
        .navigationTitle("Patterns")
        .task {
            do { data = try await API.call("getPatterns", as: PatternsData.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}


// MARK: - Forecast

/// When the goal and the next milestone should arrive at the recent pace of the trend.
struct ForecastSection: View {
    let f: ProgressData.Forecast
    let goal: Double?

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: f.status == "losing" ? "arrow.down.right" : (f.status == "gaining" ? "arrow.up.right" : "arrow.right"))
                    .foregroundStyle(f.status == "gaining" ? Color.over : Color.brand)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(paceText).font(.system(.headline, design: .rounded))
                    Text("Trend weight over the last \(f.basisDays) days").font(.caption).foregroundStyle(Color.brandMuted)
                }
            }
            if let g = goal, let iso = f.goalIso {
                LabeledContent {
                    Text(Self.date(iso)).font(.system(.body, design: .rounded).weight(.bold))
                } label: {
                    Text("Goal \(Units.primary(g))")
                }
                if let fast = f.goalIsoFast, let slow = f.goalIsoSlow {
                    Text("Between \(Self.date(fast)) and \(Self.date(slow)) if the pace speeds up or slows down by a quarter.")
                        .font(.caption).foregroundStyle(Color.brandMuted)
                }
            }
            if let label = f.nextLabel, let iso = f.nextIso, iso != f.goalIso {
                LabeledContent(label, value: Self.date(iso))
            }
            if f.status != "losing", goal != nil {
                Text(f.status == "gaining"
                     ? "Your trend is going up at the moment, so there's no date for your goal yet."
                     : "Your trend is level at the moment, so there's no date for your goal yet.")
                    .font(.callout).foregroundStyle(Color.brandMuted)
            }
        } header: {
            Text("Forecast").font(.system(.footnote, design: .rounded).weight(.semibold))
        } footer: {
            Text("Worked out from your trend weight, which smooths out daily water changes. Weight loss usually slows as you get lighter, so later dates are less certain.")
        }
    }

    private var paceText: String {
        switch f.status {
        case "losing": return "Losing \(Units.amount(f.perWeek)) a week"
        case "gaining": return "Gaining \(Units.amount(-f.perWeek)) a week"
        default: return "Holding steady"
        }
    }

    static func date(_ iso: String) -> String {
        let p = DateFormatter()
        p.calendar = Calendar(identifier: .gregorian)
        p.locale = Locale(identifier: "en_GB_POSIX")
        p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: iso) else { return iso }
        let sameYear = Calendar.current.component(.year, from: d) == Calendar.current.component(.year, from: Date())
        return sameYear ? d.formatted(.dateTime.day().month(.abbreviated)) : d.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

// MARK: - What affects your weight

struct WeightFactors: Decodable {
    let mornings: Int
    let factors: [Factor]
    let notEnough: [String]
    let note: String
    struct Factor: Decodable, Identifiable {
        let key: String
        let icon: String
        let title: String
        let diff: Double
        let withCount: Int
        let withoutCount: Int
        let detail: String
        var id: String { key }
    }
}

struct WeightFactorsView: View {
    @State private var data: WeightFactors?
    @State private var error: String?

    var body: some View {
        List {
            if let d = data {
                if d.factors.isEmpty {
                    Section {
                        Text("Not enough yet. This needs at least 4 mornings on each side of a habit, for example 4 weigh-ins after short nights and 4 after good ones. Keep weighing in and logging and check back in a few weeks.")
                    }
                } else {
                    Section {
                        ForEach(d.factors) { f in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    IconLabel(f.title, f.icon, tint: tint(f.diff))
                                    Spacer()
                                    Text(abs(f.diff) < 0.2 ? "little effect" : (f.diff > 0 ? "+" : "−") + Units.amount(abs(f.diff)))
                                        .font(.system(.subheadline, design: .rounded).weight(.bold)).monospacedDigit()
                                        .foregroundStyle(tint(f.diff))
                                }
                                Text(f.detail).font(.callout).foregroundStyle(Color.brandMuted)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Your next-morning weight, from \(d.mornings) weigh-ins")
                    }
                }
                if !d.notEnough.isEmpty {
                    Section("Not enough data yet") {
                        Text(d.notEnough.joined(separator: ", ")).foregroundStyle(Color.brandMuted)
                    }
                }
                Section { Text(d.note).font(.footnote).foregroundStyle(Color.brandMuted) }
            } else if let error {
                Text(error).foregroundStyle(Color.over)
            } else {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle("What affects your weight")
        .task {
            do { data = try await API.call("weightFactors", as: WeightFactors.self) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func tint(_ diff: Double) -> Color {
        abs(diff) < 0.2 ? Color.brandMuted : (diff > 0 ? Color.over : Color.brand)
    }
}


// MARK: - Hero card

/// The big terracotta card at the top of Progress: how much has gone, start, now and goal.
struct ProgressHero: View {
    let p: ProgressData
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Start, Now and Goal sit side by side, or one per line at the accessibility text sizes.
    private var statsLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                     : AnyLayout(HStackLayout(spacing: 0))
    }

    var body: some View {
        let lost = p.lost ?? 0
        let since = p.startIso.flatMap { Parse.isoDate($0) }.map { $0.formatted(.dateTime.day().month(.abbreviated).year()) }
        VStack(alignment: .leading, spacing: 12) {
            Text(lost >= 0 ? "LOST SO FAR" : "UP SO FAR")
                .font(.system(.caption, design: .rounded).weight(.bold))
                .tracking(1.4)
                .opacity(0.85)
            VStack(alignment: .leading, spacing: 2) {
                Text(Units.primary(abs(lost)))
                    .scaledFont(48, weight: .bold, design: .rounded, relativeTo: .largeTitle).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1)
                if let more = Units.secondary(abs(lost)) {
                    Text(more).font(.system(.subheadline, design: .rounded).weight(.semibold)).opacity(0.85)
                }
            }
            statsLayout {
                stat("Start", p.start)
                stat("Now", p.current)
                stat("Goal", p.goal)
            }
            if let pct = p.pctToGoal, p.goal != nil {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.onBrand.opacity(0.25))
                            Capsule().fill(Color.onBrand).frame(width: g.size.width * min(1, max(0, pct / 100)))
                        }
                    }
                    .frame(height: 10)
                    Text("\(Int(pct))% of the way to your goal")
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                }
            }
            if let n = p.next {
                Label("Next: \(n.label), \(Units.amount(n.toGo ?? 0)) to go", systemImage: "flag.fill")
                    .font(.system(.callout, design: .rounded).weight(.medium))
            }
            if let since {
                Text("Since your first weigh-in on \(since)").font(.caption).opacity(0.8)
            }
        }
        .foregroundStyle(Color.onBrand)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func stat(_ label: String, _ lbs: Double?) -> some View {
        if typeSize.isAccessibilitySize {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                statLabel(label)
                Spacer(minLength: 0)
                statValue(lbs).layoutPriority(1)
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                statLabel(label)
                statValue(lbs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statLabel(_ label: String) -> some View {
        Text(label).font(.system(.caption, design: .rounded)).opacity(0.8)
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func statValue(_ lbs: Double?) -> some View {
        Text(lbs.map { Units.primary($0) } ?? "–")
            .font(.system(.headline, design: .rounded).weight(.bold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
    }
}
