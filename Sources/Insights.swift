import SwiftUI
import Charts

// MARK: - First-run tour

struct TourView: View {
    var onDone: () -> Void
    @State private var page = 0

    private let pages: [(icon: String, title: String, text: String)] = [
        ("sun.max", "Today",
         "Your calories left, protein, fibre, water and steps. Use the arrows or swipe the date to look at other days, and pull down to refresh."),
        ("fork.knife", "Logging food",
         "Tap Add under a meal. Describe it, take a photo, scan a barcode, search by name, or pick something recent. Your recipes and freezer are on the Food tab."),
        ("scalemass", "Weighing in",
         "Weigh in each morning, ideally every day. The app smooths your weigh-ins into a trend line, so don't worry about day-to-day jumps."),
        ("chart.line.downtrend.xyaxis", "Progress",
         "Your trend, goals hit this week, badges and a weekly review. The app learns your real maintenance calories from your logging."),
        ("externaldrive.badge.icloud", "Keep a backup",
         "Your data lives only on this phone. Turn on More > Data on this phone > Back up every day, and pick a folder in iCloud Drive."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                    VStack(spacing: 18) {
                        Spacer()
                        Image(systemName: p.icon)
                            .scaledFont(64, weight: .semibold, design: .rounded, relativeTo: .largeTitle, cap: 80)
                            .foregroundStyle(Color.brand)
                        Text(p.title)
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        Text(p.text)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Color.brandMuted)
                            .padding(.horizontal, 28)
                        Spacer()
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            Button(page == pages.count - 1 ? "Get started" : "Next") {
                if page == pages.count - 1 { onDone() } else { withAnimation { page += 1 } }
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onBrand)
            .controlSize(.large)
            .padding(.bottom, 12)
            Button("Skip") { onDone() }
                .padding(.bottom, 20)
                .foregroundStyle(Color.brandMuted)
        }
        .background(Color.brandBackground.ignoresSafeArea())
    }
}

// MARK: - Weekly review (AI)

struct WeekReview: Decodable {
    let start: String
    let end: String
    let text: String
    let cached: Bool?
    let stats: Stats?
    struct Stats: Decodable {
        let loggedDays: Int
        let onTargetDays: Int
        let avgCals: Double?
        let avgTarget: Double?
        let avgProtein: Double?
        let proteinTarget: Double?
        let avgSteps: Double?
        let avgSleep: Double?
        let workouts: Int
        let trendChange: Double?
        let days: [Day]
        struct Day: Decodable, Identifiable { let iso: String; let cals: Double; let target: Double?; let logged: Bool; var id: String { iso } }
    }
}

struct WeeklyReviewView: View {
    @State private var which = "last"
    @State private var review: WeekReview?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        List {
            Picker("", selection: $which) {
                Text("Last week").tag("last")
                Text("This week so far").tag("this")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            if busy { HStack { ProgressView(); Text("Reading your week…") } }
            if let error { Text(error).foregroundStyle(Color.over) }
            if let r = review {
                if let s = r.stats {
                    Section {
                        Chart(s.days) { d in
                            BarMark(x: .value("Day", Parse.isoDate(d.iso) ?? Date(), unit: .day), y: .value("kcal", d.logged ? d.cals : 0))
                                .foregroundStyle(d.logged && d.target != nil && d.cals > (d.target ?? 0) + 50 ? Color.over : Color.brand)
                            if let t = d.target {
                                RuleMark(xStart: .value("s", Parse.isoDate(d.iso) ?? Date(), unit: .day),
                                         xEnd: .value("e", (Parse.isoDate(d.iso) ?? Date()).addingTimeInterval(86400 * 0.8)),
                                         y: .value("Target", t)).foregroundStyle(Color.brandMuted.opacity(0.6))
                            }
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                        .frame(height: 140)
                        if let c = s.trendChange { LabeledContent("Trend weight", value: Units.change(c)) }
                        LabeledContent("Days logged / on target", value: "\(s.loggedDays) / \(s.onTargetDays)")
                        if let a = s.avgCals { LabeledContent("Average calories", value: "\(Int(a)) (target \(Int(s.avgTarget ?? 0)))") }
                        if let p = s.avgProtein { LabeledContent("Average protein", value: "\(Int(p)) g of \(Int(s.proteinTarget ?? 0))") }
                        if let st = s.avgSteps { LabeledContent("Average steps", value: Int(st).formatted()) }
                        if let sl = s.avgSleep { LabeledContent("Average sleep", value: Fmt.hoursMinutes(sl)) }
                        LabeledContent("Workouts", value: "\(s.workouts)")
                    } header: { Text(range(r)) }
                }
                Section {
                    Text(LocalizedStringKey(r.text))
                    Button { load(force: true) } label: { Label("Write it again", systemImage: "arrow.clockwise") }.disabled(busy)
                } header: { Text("Your coach") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        AIEngineNote(job: "weeklyReview")
                        Text("Written by AI from the weekly figures above (no names or notes). General guidance, not medical advice.")
                    }
                }
            }
        }
        .brandedList()
        .navigationTitle("Weekly review")
        .task(id: which) { load(force: false) }
    }

    private func range(_ r: WeekReview) -> String {
        let f: (String) -> String = { (Parse.isoDate($0) ?? Date()).formatted(.dateTime.day().month(.abbreviated)) }
        return "\(f(r.start)) – \(f(r.end))"
    }

    private func load(force: Bool) {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do { review = try await API.call("weeklyReview", [which, force], as: WeekReview.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Plateau check

struct Plateau: Decodable {
    let flat: Bool
    let enough: Bool
    let change: Double?
    let plan: String?
    let findings: [Finding]
    struct Finding: Decodable, Hashable { let icon: String; let title: String; let detail: String }
}

struct PlateauView: View {
    @State private var p: Plateau?
    @State private var error: String?

    var body: some View {
        List {
            if let p {
                Section {
                    if !p.enough {
                        Text("Not enough weigh-ins yet. Check again after three weeks of weighing in.")
                    } else if p.flat {
                        Label("Your trend has moved \(Units.change(p.change ?? 0)) in three weeks.", systemImage: "pause.circle")
                            .foregroundStyle(Color.fibre)
                    } else {
                        Label("No plateau: your trend has moved \(Units.change(p.change ?? 0)) in three weeks.", systemImage: "checkmark.circle")
                            .foregroundStyle(Color.brand)
                    }
                }
                if p.enough {
                    Section(p.flat ? "What might be behind it" : "Worth knowing") {
                        ForEach(p.findings, id: \.self) { f in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(f.title, systemImage: f.icon).font(.system(.headline, design: .rounded))
                                Text(f.detail).font(.callout).foregroundStyle(Color.brandMuted)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section {
                    NavigationLink { ArticleView(article: Learn.articles.first { $0.id == "plateau" }!) } label: {
                        Label("Read: Plateaus", systemImage: "book")
                    }
                }
            } else if let error {
                Text(error).foregroundStyle(Color.over)
            } else {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle("Plateau check")
        .task {
            do { p = try await API.call("plateauCheck", as: Plateau.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// Shown on Progress only when the trend has stalled for three weeks.
struct PlateauBanner: View {
    @State private var p: Plateau?
    var body: some View {
        Group {
            if let p, p.flat {
                Section {
                    NavigationLink { PlateauView() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Your trend has stalled", systemImage: "pause.circle")
                                .font(.system(.headline, design: .rounded))
                                .foregroundStyle(Color.fibre)
                            Text("\(Units.change(p.change ?? 0)) in three weeks. Tap to see what might be behind it.").font(.callout)
                        }
                    }
                }
            }
        }
        .task { p = try? await API.call("plateauCheck", as: Plateau.self) }
    }
}

// MARK: - Heart and recovery

struct HeartDay: Decodable {
    let iso: String
    let restingHR: Double?
    let hrv: Double?
}

struct HeartPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct HeartRecoveryView: View {
    @State private var hr: [HeartPoint] = []
    @State private var hrv: [HeartPoint] = []
    @State private var loaded = false

    var body: some View {
        List {
            if loaded && hr.isEmpty && hrv.isEmpty {
                Text("No resting heart rate or HRV yet. These come from an Apple Watch through Apple Health (More > Settings > Apple Health).")
                    .foregroundStyle(Color.brandMuted)
            }
            Section {
                NavigationLink { CardioFitnessView() } label: { IconLabel("Cardio fitness (VO₂ max)", "lungs") }
            }
            if !hr.isEmpty { HeartCard(title: "Resting heart rate", unit: "bpm", points: hr, lowerIsBetter: true) }
            if !hrv.isEmpty { HeartCard(title: "Heart rate variability (HRV)", unit: "ms", points: hrv, lowerIsBetter: false) }
            Section {
                Text("Your resting heart rate drops and HRV rises as fitness improves. A resting heart rate a few beats above your usual, or HRV well below it, often follows poor sleep, alcohol, illness, stress or a hard training block. Take it easier that day.")
                    .font(.callout).foregroundStyle(Color.brandMuted)
            } footer: { Text("General information, not medical advice. Speak to your GP about any heart rate you're worried about.") }
        }
        .brandedList()
        .navigationTitle("Heart and recovery")
        .task { await load() }
    }

    private func load() async {
        let rows = (try? await API.call("getHealthHistory", [90], as: [HeartDay].self)) ?? []
        var a: [HeartPoint] = [], b: [HeartPoint] = []
        for r in rows {
            guard let d = Parse.isoDate(r.iso) else { continue }
            if let v = r.restingHR, v > 0 { a.append(HeartPoint(date: d, value: v)) }
            if let v = r.hrv, v > 0 { b.append(HeartPoint(date: d, value: v)) }
        }
        hr = a; hrv = b; loaded = true
    }
}

struct HeartCard: View {
    let title: String
    let unit: String
    let points: [HeartPoint]
    let lowerIsBetter: Bool

    private var recent: Double { avg(Array(points.suffix(7))) }
    private var usual: Double {
        let base = Array(points.dropLast(7).suffix(30))
        return base.isEmpty ? recent : avg(base)
    }
    private func avg(_ p: [HeartPoint]) -> Double {
        p.isEmpty ? 0 : p.map(\.value).reduce(0, +) / Double(p.count)
    }
    private var verdict: (text: String, color: Color) {
        let diff = recent - usual
        let worse: Bool = lowerIsBetter ? diff >= 3 : diff <= -usual * 0.12
        let better: Bool = lowerIsBetter ? diff <= -2 : diff >= usual * 0.08
        if worse { return ("Higher strain than usual: prioritise sleep and an easier day.", .fibre) }
        if better { return ("Better than usual: your recovery is looking good.", Color.brand) }
        return ("About your usual.", .brandMuted)
    }

    var body: some View {
        Section(title) {
            Chart(points) { p in
                LineMark(x: .value("Date", p.date), y: .value(unit, p.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.brand)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 150)
            LabeledContent("Last 7 days", value: "\(Int(recent.rounded())) \(unit)")
            LabeledContent("Your usual (30 days before)", value: "\(Int(usual.rounded())) \(unit)")
            Text(verdict.text).font(.callout).foregroundStyle(verdict.color)
        }
    }
}

// MARK: - Medication patterns (inside the Mounjaro section)

struct MjPatterns: Decodable {
    let byDay: [Day]
    let foods: [Food]
    let doses: Int
    let sideEffectDays: Int?
    struct Day: Decodable, Identifiable { let day: Int; let cals: Double?; let pro: Double?; let n: Int; var id: Int { day } }
    struct Food: Decodable, Hashable { let food: String; let times: Int; let lift: Double?; let symptom: String? }
}

struct MjPatternsView: View {
    @State private var p: MjPatterns?
    @State private var error: String?

    var body: some View {
        List {
            if let p {
                if p.byDay.allSatisfy({ $0.n == 0 }) {
                    Text("Log a few weeks of doses and food to see patterns.").foregroundStyle(Color.brandMuted)
                } else {
                    Section {
                        Chart(p.byDay.filter { $0.cals != nil }) { d in
                            BarMark(x: .value("Day", d.day == 0 ? "Dose" : "+\(d.day)"), y: .value("kcal", d.cals ?? 0))
                                .foregroundStyle(Color.brand)
                        }
                        .frame(height: 170)
                        ForEach(p.byDay.filter { $0.n > 0 }) { d in
                            LabeledContent(d.day == 0 ? "Injection day" : "Day \(d.day) after",
                                           value: "\(Int(d.cals ?? 0)) kcal · \(Int(d.pro ?? 0)) g protein (\(d.n) days)")
                        }
                    } header: { Text("Appetite through the week") } footer: {
                        Text("Average calories logged on each day after an injection. Low-appetite days are when to lean on small, high-protein foods.")
                    }
                }
                Section {
                    if p.foods.isEmpty {
                        Text((p.sideEffectDays ?? 0) == 0 ? "No side effects logged yet." : "No food stands out yet. Patterns need a few side-effect days to show.")
                            .foregroundStyle(Color.brandMuted)
                    }
                    ForEach(p.foods, id: \.self) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.food).font(.system(.headline, design: .rounded))
                            Text("Eaten the day of or before \(f.times) side-effect day\(f.times == 1 ? "" : "s")\(f.symptom.map { ", mostly \($0.lowercased())" } ?? "")\(f.lift.map { String(format: " · %.1f× more often than usual", $0) } ?? "").")
                                .font(.callout).foregroundStyle(Color.brandMuted)
                        }
                    }
                } header: { Text("Foods before side effects") } footer: {
                    Text("A pattern, not proof. Fatty, fried and large meals are common triggers. Talk to your prescriber about side effects.")
                }
            } else if let error {
                Text(error).foregroundStyle(Color.over)
            } else {
                ProgressView()
            }
        }
        .brandedList()
        .navigationTitle("Patterns")
        .task {
            do { p = try await API.call("mjPatterns", as: MjPatterns.self) }
            catch { self.error = error.localizedDescription }
        }
    }
}
