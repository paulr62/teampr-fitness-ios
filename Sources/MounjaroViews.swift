import SwiftUI
import Charts

// MARK: - Shapes (getMounjaro)

struct MounjaroData: Decodable {
    let doses: [Dose]
    let sideEffects: [Effect]
    let sites: [String]
    let doseOptions: [Double]
    let clicksPerDose: Int?
    let sinceStart: SinceStart?
    let periods: [Period]
    let costs: Costs?

    struct Dose: Decodable, Identifiable {
        let row: Int
        let iso: String
        let time: String
        let dose: Double
        let site: String
        let notes: String
        let pen: Double?
        let clicks: Double?
        var id: String { "\(row)|\(iso)|\(time)" }
        var date: Date { MJ.date(iso, time) }
        var text: String {
            "\(fmtMg(dose)) mg" + (clicks.map { " (\(Int($0)) clicks, \(fmtMg(pen ?? 0)) mg pen)" } ?? "")
        }
    }
    struct Effect: Decodable, Identifiable {
        let row: Int
        let iso: String
        let symptom: String
        let severity: String
        let notes: String
        var id: String { "\(row)|\(iso)|\(symptom)" }
    }
    struct SinceStart: Decodable { let from: String; let startWeight: Double; let current: Double; let change: Double; let weeks: Double }
    struct Period: Decodable, Identifiable {
        let dose: Double
        let from: String
        let days: Double
        let injections: Int
        let change: Double?
        let perWeek: Double?
        var id: String { "\(dose)|\(from)" }
    }
    struct Costs: Decodable {
        let pens: [Pen]
        let spent: Double
        let used: Double
        let inHand: Double
        let perMonth: Double?
        let lastDoseCost: Double?
        let monthlyAtCurrent: Double?
        let perLb: Double?
    }
    struct Pen: Decodable, Identifiable {
        let row: Int
        let iso: String
        let pen: Double
        let price: Double
        let supplier: String
        var id: String { "\(row)|\(iso)|\(price)" }
    }
}

private func fmtMg(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%g", v) }
private func gbp(_ v: Double) -> String { String(format: "£%.2f", v) }

// MARK: - Level model (port of MJ_PK in Index.html)
// One-compartment model with first-order absorption, using published average
// tirzepatide figures: half-life about 5 days, absorption peak about 24 h, ~80% bioavailable.
// An estimate of the amount in the body, not a blood test.

enum MJ {
    static let ke = log(2.0) / 120
    static let ka = 0.138008
    static let F = 0.8
    static let siteOrder = ["Arm left", "Arm right", "Abdomen left", "Abdomen right", "Thigh left", "Thigh right"]
    static let symptoms = ["Nausea", "Vomiting", "Constipation", "Diarrhoea", "Heartburn / reflux", "Burping", "Bloating",
                           "Stomach pain", "Fatigue", "Headache", "Dizziness", "Injection site reaction", "Hair thinning",
                           "Low appetite", "Food noise gone"]

    static func date(_ iso: String, _ time: String) -> Date {
        let p = time.split(separator: ":").compactMap { Int($0) }
        let d = Parse.isoDate(iso) ?? Date()
        return Calendar.current.date(bySettingHour: p.first ?? 8, minute: p.count > 1 ? p[1] : 0, second: 0, of: d) ?? d
    }

    /// Estimated mg in the body at `t`.
    static func amount(_ doses: [(Date, Double)], at t: Date) -> Double {
        var a = 0.0
        for (dt, dose) in doses {
            let h = t.timeIntervalSince(dt) / 3600
            if h > 0 { a += F * dose * ka / (ka - ke) * (exp(-ke * h) - exp(-ka * h)) }
        }
        return a
    }

    /// Steady-state weekly peak per mg (simulated 10 weeks), as in the web app.
    static let steadyPeak: Double = {
        let base = Date(timeIntervalSince1970: 0)
        let list = (0..<10).map { (base.addingTimeInterval(Double($0) * 168 * 3600), 1.0) }
        let start = base.addingTimeInterval(9 * 168 * 3600)
        return (0...168).map { amount(list, at: start.addingTimeInterval(Double($0) * 3600)) }.max() ?? 1
    }()
}

// MARK: - Tab

struct MounjaroTab: View {
    /// True when opened from More (already inside a navigation stack).
    var embedded = false
    @State private var data: MounjaroData?
    @State private var error: String?
    @State private var sheet: Sheet?
    @State private var reportURL: URL?

    enum Sheet: String, Identifiable { case dose, effect, pen, ask; var id: String { rawValue } }

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
            List {
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                if let d = data {
                    statusSection(d)
                    levelSection(d)
                    dosesSection(d)
                    weightSection(d)
                    effectsSection(d)
                    costsSection(d)
                    Section {
                        NavigationLink { MjPatternsView() } label: { Label("Patterns: appetite and side effects", systemImage: "chart.bar.xaxis") }
                        Button { sheet = .ask } label: { Label("Ask about my Mounjaro", systemImage: "bubble.left.and.text.bubble.right") }
                        Button { makeReport() } label: { Label("PDF report for my GP", systemImage: "doc.richtext") }
                        if let reportURL {
                            if reportURL.isFileURL {
                                ShareLink(item: reportURL) { Label("Share or save the PDF report", systemImage: "square.and.arrow.up") }
                            } else {
                                Link("Open the report in Google Drive", destination: reportURL)
                            }
                        }
                    } footer: {
                        Text("Levels are estimates from average published figures for tirzepatide, not blood tests, and not medical advice. For anything about your dose, speak to your prescriber or pharmacist. If you're seriously unwell, call 999; if you're unsure, NHS 111.")
                    }
                } else if error == nil {
                    ProgressView()
                }
            }
            .navigationTitle("Mounjaro")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Log a dose") { sheet = .dose }
                        Button("Log side effects") { sheet = .effect }
                        Button("Log a pen purchase") { sheet = .pen }
                    } label: { Image(systemName: "plus") }
                }
            }
            .refreshable { await load() }
            .task { if data == nil { await load() } }
            .sheet(item: $sheet) { s in
                switch s {
                case .dose: LogDoseView(data: data) { Task { await load() } }
                case .effect: LogEffectView { Task { await load() } }
                case .pen: LogPenView(options: data?.doseOptions ?? [2.5, 5, 7.5, 10, 12.5, 15]) { Task { await load() } }
                case .ask:
                    ChatView(title: "Ask about Mounjaro",
                             intro: "Ask anything about your doses, side effects, levels or progress. Answers use your logged data.", job: "askMounjaro") { q, history in
                        try await API.call("askMounjaro", [q, history, context()], as: String.self)
                    }
                }
            }
    }

    private func load() async {
        do { data = try await API.call("getMounjaro", as: MounjaroData.self); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private var doseList: [(Date, Double)] { (data?.doses ?? []).map { ($0.date, $0.dose) } }

    // MARK: Sections

    @ViewBuilder private func statusSection(_ d: MounjaroData) -> some View {
        if let last = d.doses.last {
            let now = Date()
            let level = MJ.amount(doseList, at: now)
            let due = Calendar.current.date(byAdding: .day, value: 7, to: last.date)!
            Section {
                LabeledContent("Estimated in body now", value: String(format: "%.2f mg", level))
                LabeledContent("Of steady-state peak", value: "\(Int(level / (MJ.steadyPeak * last.dose) * 100))%")
                LabeledContent("Last dose", value: "\(last.text), \(last.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))")
                if due < now {
                    LabeledContent("Overdue by", value: relative(now.timeIntervalSince(due)))
                        .foregroundStyle(.orange)
                } else {
                    LabeledContent("Next due", value: "\(due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) (in \(relative(due.timeIntervalSince(now))))")
                }
                LabeledContent("Suggested site", value: nextSite(d))
            }
        } else {
            Section { Button("Log your first dose") { sheet = .dose } }
        }
    }

    private func levelSection(_ d: MounjaroData) -> some View {
        let now = Date()
        let points: [(Date, Double)] = stride(from: -28 * 24, through: 7 * 24, by: 3).map { h in
            let t = now.addingTimeInterval(Double(h) * 3600)
            return (t, MJ.amount(doseList, at: t))
        }
        return Section("Estimated level, last 4 weeks and next week") {
            Chart {
                ForEach(points, id: \.0) { p in
                    LineMark(x: .value("Time", p.0), y: .value("mg", p.1))
                        .foregroundStyle(p.0 > now ? Color.purple.opacity(0.4) : Color.purple)
                }
                RuleMark(x: .value("Now", now)).foregroundStyle(.gray).lineStyle(StrokeStyle(dash: [3]))
            }
            .frame(height: 180)
        }
    }

    private func dosesSection(_ d: MounjaroData) -> some View {
        Section("Injections") {
            ForEach(d.doses.reversed().prefix(12)) { x in
                VStack(alignment: .leading) {
                    Text(x.text).bold()
                    Text("\(x.iso) \(x.time)\(x.site.isEmpty ? "" : " · \(x.site)")\(x.notes.isEmpty ? "" : " · \(x.notes)")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        act { try await API.run("deleteDose", [x.row, x.iso, x.time]) }
                    } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
    }

    @ViewBuilder private func weightSection(_ d: MounjaroData) -> some View {
        if let s = d.sinceStart {
            Section("Weight since starting") {
                LabeledContent("Since \(s.from)", value: "\(Units.change(s.change)) over \(String(format: "%.1f", s.weeks)) weeks")
                ForEach(d.periods) { p in
                    LabeledContent("\(fmtMg(p.dose)) mg from \(p.from)",
                                   value: p.change.map { String(format: "%@%.1f lb (%.2f/wk)", $0 > 0 ? "+" : "", $0, p.perWeek ?? 0) } ?? "no weight data")
                }
            }
        }
    }

    private func effectsSection(_ d: MounjaroData) -> some View {
        Section("Side effects") {
            if d.sideEffects.isEmpty { Text("None logged.").foregroundStyle(.secondary) }
            ForEach(d.sideEffects.prefix(15)) { e in
                VStack(alignment: .leading) {
                    Text("\(e.symptom) · \(e.severity)")
                    Text(e.iso + (e.notes.isEmpty ? "" : " · \(e.notes)")).font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        act { try await API.run("deleteSideEffect", [e.row, e.iso, e.symptom]) }
                    } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
    }

    @ViewBuilder private func costsSection(_ d: MounjaroData) -> some View {
        if let c = d.costs, !c.pens.isEmpty {
            Section("Costs") {
                LabeledContent("Spent", value: gbp(c.spent))
                LabeledContent("Value used", value: gbp(c.used))
                LabeledContent("Still in hand", value: gbp(c.inHand))
                if let m = c.monthlyAtCurrent { LabeledContent("Monthly at current dose", value: gbp(m)) }
                if let l = c.lastDoseCost { LabeledContent("Last dose cost", value: gbp(l)) }
                if let p = c.perLb { LabeledContent("Per lb lost", value: gbp(p)) }
                ForEach(c.pens) { p in
                    LabeledContent("\(p.iso) · \(fmtMg(p.pen)) mg pen\(p.supplier.isEmpty ? "" : " · \(p.supplier)")", value: gbp(p.price))
                        .swipeActions {
                            Button(role: .destructive) {
                                act { try await API.run("deletePen", [p.row, p.iso, p.price]) }
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
    }

    // MARK: Helpers

    private func nextSite(_ d: MounjaroData) -> String {
        var lastUse: [String: Date] = [:]
        for x in d.doses where !x.site.isEmpty { lastUse[x.site] = x.date }
        return MJ.siteOrder.min { (lastUse[$0] ?? .distantPast) < (lastUse[$1] ?? .distantPast) } ?? MJ.siteOrder[0]
    }

    private func relative(_ secs: TimeInterval) -> String {
        if secs < 86400 { let h = Int((secs / 3600).rounded()); return "\(h) hour\(h == 1 ? "" : "s")" }
        let d = Int((secs / 86400).rounded()); return "\(d) day\(d == 1 ? "" : "s")"
    }

    private func act(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work(); await load() } catch { self.error = error.localizedDescription }
        }
    }

    private func makeReport() {
        struct Report: Decodable { let url: String; let name: String }
        act {
            let r = try await API.call("createMounjaroReport", [12], as: Report.self)
            reportURL = URL(string: r.url)
        }
    }

    /// Same snapshot the web page sends with each question (mjContext).
    private func context() -> String {
        guard let d = data, let last = d.doses.last else { return "No injections logged yet." }
        let now = Date()
        let list = doseList
        let due = Calendar.current.date(byAdding: .day, value: 7, to: last.date)!
        let level = MJ.amount(list, at: now)
        var L: [String] = []
        L.append(String(format: "Estimated amount in body now: %.2f mg (%d%% of the steady-state peak for %@ mg weekly).",
                        level, Int(level / (MJ.steadyPeak * last.dose) * 100), fmtMg(last.dose)))
        L.append("Last dose: \(last.text) on \(last.iso) \(last.time)\(last.site.isEmpty ? "" : ", \(last.site)").")
        L.append(due < now ? "Next dose was due \(due.formatted()), now \(Int(now.timeIntervalSince(due) / 3600)) hours overdue."
                           : "Next dose due \(due.formatted()).")
        var peak = 0.0
        var t = last.date
        while t <= due { peak = max(peak, MJ.amount(list, at: t)); t.addTimeInterval(3600) }
        L.append(String(format: "This cycle: estimated peak %.1f mg, falling to %.1f mg by the next dose.", peak,
                        MJ.amount(list, at: due.addingTimeInterval(-60))))
        L.append("Total injections logged: \(d.doses.count), first on \(d.doses[0].iso).")
        L.append("Recent injections (oldest first):")
        let recent = Array(d.doses.suffix(10))
        for (i, x) in recent.enumerated() {
            let gap = i > 0 ? String(format: " (%.1f days after previous)", x.date.timeIntervalSince(recent[i - 1].date) / 86400) : ""
            L.append("- \(x.iso) \(x.time): \(x.text)\(x.site.isEmpty ? "" : ", \(x.site)")\(gap)\(x.notes.isEmpty ? "" : ", note: \(x.notes)")")
        }
        if let s = d.sinceStart {
            L.append(String(format: "Weight (smoothed trend): %.1f lb at first dose, %.1f lb now (%@%.1f lb over %.1f weeks).",
                            s.startWeight, s.current, s.change > 0 ? "+" : "", s.change, s.weeks))
        }
        if !d.periods.isEmpty {
            L.append("Weight change by dose:")
            for p in d.periods {
                L.append("- \(fmtMg(p.dose)) mg from \(p.from) for \(String(format: "%.1f", p.days / 7)) weeks: " +
                         (p.change.map { String(format: "%@%.1f lb (%.2f lb/week)", $0 > 0 ? "+" : "", $0, p.perWeek ?? 0) } ?? "no weight data"))
            }
        }
        if d.sideEffects.isEmpty {
            L.append("No side effects logged.")
        } else {
            L.append("Side effects logged (newest first):")
            for e in d.sideEffects.prefix(15) {
                let day = MJ.date(e.iso, "12:00")
                let prior = d.doses.last { $0.date <= day }
                let after = prior.map { ", day \(Int(day.timeIntervalSince($0.date) / 86400) + 1) after a \(fmtMg($0.dose)) mg dose" } ?? ""
                L.append("- \(e.iso): \(e.symptom) (\(e.severity))\(after)\(e.notes.isEmpty ? "" : ", note: \(e.notes)")")
            }
        }
        if let c = d.costs, !c.pens.isEmpty {
            L.append("Cost: \(gbp(c.spent)) spent on \(c.pens.count) pens" + (c.lastDoseCost.map { ", last dose cost \(gbp($0))" } ?? "") +
                     (c.perLb.map { ", \(gbp($0)) per lb lost" } ?? "") + ".")
        }
        return L.joined(separator: "\n")
    }
}

// MARK: - Log a dose

struct LogDoseView: View {
    let data: MounjaroData?
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var when = Date()
    @State private var useClicks = false
    @State private var dose = 2.5
    @State private var pen = 15.0
    @State private var clicks = 60
    @State private var site = ""
    @State private var notes = ""
    @State private var error: String?
    @State private var saving = false

    private var options: [Double] { data?.doseOptions ?? [2.5, 5, 7.5, 10, 12.5, 15] }
    private var clicksDose: Double { (pen * Double(clicks) / 60 * 100).rounded() / 100 }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("When", selection: $when)
                Picker("How", selection: $useClicks) {
                    Text("Full dose").tag(false)
                    Text("Clicks").tag(true)
                }
                .pickerStyle(.segmented)
                if useClicks {
                    Picker("Pen strength", selection: $pen) { ForEach(options, id: \.self) { Text("\(fmtMg($0)) mg").tag($0) } }
                    Stepper("\(clicks) clicks", value: $clicks, in: 1...60)
                    Text("= \(fmtMg(clicksDose)) mg (\(Int(clicksDose / pen * 100))% of a full dose)").foregroundStyle(.secondary)
                } else {
                    Picker("Dose", selection: $dose) { ForEach(options, id: \.self) { Text("\(fmtMg($0)) mg").tag($0) } }
                }
                Picker("Site", selection: $site) {
                    Text("Not recorded").tag("")
                    ForEach(MJ.siteOrder, id: \.self) { Text($0).tag($0) }
                }
                TextField("Notes", text: $notes)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Log a dose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(saving) }
            }
            .onAppear {
                if let last = data?.doses.last {
                    dose = last.dose
                    if let p = last.pen, let c = last.clicks { useClicks = true; pen = p; clicks = Int(c) }
                }
            }
        }
    }

    private func save() {
        saving = true
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"
        var body: [String: Any] = ["date": Parse.isoString(when), "time": hm.string(from: when), "site": site, "notes": notes]
        if useClicks { body["pen"] = pen; body["clicks"] = clicks } else { body["dose"] = dose }
        Task {
            do { try await API.run("logDose", [body]); onDone(); dismiss() }
            catch { self.error = error.localizedDescription; saving = false }
        }
    }
}

// MARK: - Log side effects

struct LogEffectView: View {
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var picked: Set<String> = []
    @State private var severity = "Mild"
    @State private var notes = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Day", selection: $date, displayedComponents: .date)
                Picker("Severity", selection: $severity) {
                    ForEach(["Mild", "Moderate", "Severe"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented)
                Section("Symptoms") {
                    ForEach(MJ.symptoms, id: \.self) { s in
                        Button {
                            if picked.contains(s) { picked.remove(s) } else { picked.insert(s) }
                        } label: {
                            HStack {
                                Text(s).foregroundStyle(.primary)
                                Spacer()
                                if picked.contains(s) { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
                TextField("Notes", text: $notes)
                if severity == "Severe" {
                    Text("If you have severe stomach pain that won't go away, severe vomiting, or signs of an allergic reaction, call 999 or go to A&E. If unsure, call NHS 111.")
                        .font(.callout).foregroundStyle(.red)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Side effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let body: [String: Any] = ["date": Parse.isoString(date), "symptoms": Array(picked),
                                                   "severity": severity, "notes": notes]
                        Task {
                            do { try await API.run("logSideEffects", [body]); onDone(); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(picked.isEmpty)
                }
            }
        }
    }
}

// MARK: - Log a pen purchase

struct LogPenView: View {
    let options: [Double]
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var pen = 15.0
    @State private var price = ""
    @State private var supplier = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Bought", selection: $date, displayedComponents: .date)
                Picker("Pen strength", selection: $pen) { ForEach(options, id: \.self) { Text("\(fmtMg($0)) mg").tag($0) } }
                HStack { Text("Price £"); TextField("0.00", text: $price).keyboardType(.decimalPad) }
                TextField("Supplier", text: $supplier)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Pen purchase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let body: [String: Any] = ["date": Parse.isoString(date), "pen": pen, "price": Parse.number(price) ?? 0,
                                                   "supplier": supplier]
                        Task {
                            do { try await API.run("logPen", [body]); onDone(); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }
                    .disabled(Parse.number(price) == nil)
                }
            }
        }
    }
}

// MARK: - Chat (Mounjaro Q&A and the coach)

struct ChatView: View {
    let title: String
    let intro: String
    /// The API function that answers, so the chat can say which AI it was.
    let job: String
    var ask: (String, [[String: String]]) async throws -> String

    struct Message: Identifiable { let id = UUID(); let role: String; let text: String }

    @Environment(\.dismiss) private var dismiss
    @State private var messages: [Message] = []
    @State private var input = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(intro).font(.callout).foregroundStyle(.secondary)
                        ForEach(messages) { m in
                            Text(LocalizedStringKey(m.text))
                                .padding(10)
                                .background(m.role == "user" ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1),
                                            in: RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
                                .id(m.id)
                        }
                        if busy { ProgressView().padding() }
                        if !busy, messages.last?.role == "model" { AIEngineNote(job: job) }
                    }
                    .padding()
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    TextField("Ask…", text: $input, axis: .vertical).lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                    Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func send() {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        input = ""
        let history = messages.suffix(8).map { ["role": $0.role == "user" ? "user" : "model", "text": $0.text] }
        messages.append(Message(role: "user", text: q))
        busy = true
        Task {
            do {
                let a = try await ask(q, Array(history))
                messages.append(Message(role: "model", text: a))
            } catch {
                messages.append(Message(role: "model", text: "⚠️ \(error.localizedDescription)"))
            }
            busy = false
        }
    }
}
