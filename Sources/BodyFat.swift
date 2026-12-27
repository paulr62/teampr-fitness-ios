import Foundation
import SwiftData
import SwiftUI

/// A scale reading taken alongside an INSMART body fat value, used to calibrate the formula.
@Model final class CalibrationPair {
    var iso: String
    var lbs: Double
    var impedance: Double
    /// INSMART's body fat, %.
    var bodyFat: Double
    var included: Bool = true
    var note: String = ""

    init(iso: String, lbs: Double, impedance: Double, bodyFat: Double, note: String = "") {
        self.iso = iso; self.lbs = lbs; self.impedance = impedance; self.bodyFat = bodyFat; self.note = note
    }
}

struct BodyFatResult {
    let percent: Double
    let fatLbs: Double
    let leanLbs: Double
}

/// Body fat from weight and impedance.
///
/// Lean mass (kg) = a × height² / impedance + b × weight (kg) + c
///
/// a and b start at the Deurenberg (1991) bioimpedance values (0.340 and 0.273). Age, sex and
/// height are fixed for one person, so they fold into c, which is fitted to your INSMART pairs.
/// a and b only move away from the published values once there are enough pairs to justify it
/// (a ridge fit pulls them back towards the published values).
enum BodyFat {
    static let priorA = 0.340
    static let priorB = 0.273
    /// How strongly a and b are held at the published values.
    static let stiffness = 300.0

    struct Fit {
        var a: Double, b: Double, c: Double
        var pairs: Int
        /// Typical difference from INSMART on the pairs used, in body fat percentage points.
        var error: Double?
    }

    /// Height in cm: set on the calibration screen, otherwise from the profile, otherwise 191 cm.
    static func heightCm(_ ctx: ModelContext) -> Double {
        let set = UserDefaults.standard.double(forKey: "heightCm")
        if set >= 100 && set <= 250 { return set }
        if let p = try? ctx.fetch(FetchDescriptor<Profile>()).first, p.feet > 0 {
            return (p.feet * 12 + p.inches) * 2.54
        }
        return API.mode == .sheet ? 191 : 175
    }

    static func setHeight(_ cm: Double) { UserDefaults.standard.set(cm, forKey: "heightCm") }

    static func fit(_ ctx: ModelContext) -> Fit {
        let h = heightCm(ctx)
        let pairs = ((try? ctx.fetch(FetchDescriptor<CalibrationPair>())) ?? []).filter { $0.included && $0.impedance > 0 }
        guard !pairs.isEmpty else {
            // No pairs: Deurenberg's constant for your age and sex at your height.
            let b = UserDefaults.standard.double(forKey: "birthday")
            let age = b > 0 ? Double(Calendar.current.dateComponents([.year], from: Date(timeIntervalSince1970: b), to: Date()).year ?? 45) : 45
            let male = (UserDefaults.standard.string(forKey: "sex") ?? "Male") != "Female"
            let c = 15.34 * h / 100 - 0.127 * age + (male ? 4.56 : 0) - 12.44
            return Fit(a: priorA, b: priorB, c: c, pairs: 0, error: nil)
        }
        // Normal equations with a ridge penalty on a and b towards the published values.
        var m = [[Double]](repeating: [0, 0, 0], count: 3)
        var v = [0.0, 0, 0]
        for p in pairs {
            let w = p.lbs / 2.20462
            let x = [h * h / p.impedance, w, 1]
            let y = w * (1 - p.bodyFat / 100)
            for i in 0..<3 {
                v[i] += x[i] * y
                for j in 0..<3 { m[i][j] += x[i] * x[j] }
            }
        }
        let la = stiffness * 100, lb = stiffness
        m[0][0] += la; v[0] += la * priorA
        m[1][1] += lb; v[1] += lb * priorB
        m[2][2] += 1e-9
        guard let t = solve3(m, v) else { return Fit(a: priorA, b: priorB, c: 0, pairs: pairs.count, error: nil) }
        var f = Fit(a: t[0], b: t[1], c: t[2], pairs: pairs.count, error: nil)
        let diffs = pairs.map { p in (estimate(lbs: p.lbs, impedance: p.impedance, heightCm: h, fit: f)?.percent ?? 0) - p.bodyFat }
        f.error = (diffs.map { $0 * $0 }.reduce(0, +) / Double(diffs.count)).squareRoot()
        return f
    }

    static func estimate(lbs: Double, impedance: Double, heightCm h: Double, fit f: Fit) -> BodyFatResult? {
        guard impedance > 100, impedance < 1500, lbs > 50 else { return nil }
        let w = lbs / 2.20462
        let ffm = f.a * h * h / impedance + f.b * w + f.c
        let pct = (w - ffm) / w * 100
        guard pct > 3, pct < 70 else { return nil }
        let fat = lbs * pct / 100
        return BodyFatResult(percent: round1(pct), fatLbs: round1(fat), leanLbs: round1(lbs - fat))
    }

    static func estimate(lbs: Double, impedance: Double, _ ctx: ModelContext) -> BodyFatResult? {
        estimate(lbs: lbs, impedance: impedance, heightCm: heightCm(ctx), fit: fit(ctx))
    }

    /// Adds the morning pairs captured before the app could store them (8 and 9 Dec 2026).
    /// The 7 Dec reading was taken clothed in the evening, so it is left out.
    static func seedIfNeeded(_ ctx: ModelContext) {
        let key = "bodyFatSeeded.v1"
        // These are Paul's readings: only for the original Google Sheet install.
        guard API.mode == .sheet, !UserDefaults.standard.bool(forKey: key) else { return }
        ctx.insert(CalibrationPair(iso: "2026-12-08", lbs: 215.8, impedance: 505.0, bodyFat: 25.0, note: "Morning"))
        ctx.insert(CalibrationPair(iso: "2026-12-09", lbs: 216.3, impedance: 503.0, bodyFat: 25.0, note: "Morning"))
        let evening = CalibrationPair(iso: "2026-12-07", lbs: 219.7, impedance: 432.0, bodyFat: 25.1, note: "Evening, clothed")
        evening.included = false
        ctx.insert(evening)
        try? ctx.save()
        UserDefaults.standard.set(true, forKey: key)
    }

    /// When the health Shortcut brings in INSMART body fat for a day that has a scale reading, pair them.
    static func pairFromHealth(_ ctx: ModelContext) {
        guard let weighIns = try? ctx.fetch(FetchDescriptor<WeighIn>()),
              let days = try? ctx.fetch(FetchDescriptor<HealthDay>()),
              let existing = try? ctx.fetch(FetchDescriptor<CalibrationPair>()) else { return }
        let have = Set(existing.map(\.iso))
        let bf = Dictionary(days.compactMap { d in d.bodyFat.map { (d.iso, $0) } }, uniquingKeysWith: { a, _ in a })
        var added = false
        for w in weighIns where !have.contains(w.iso) {
            guard let z = w.impedance, let fat = bf[w.iso] else { continue }
            ctx.insert(CalibrationPair(iso: w.iso, lbs: w.lbs, impedance: z, bodyFat: fat, note: "From health Shortcut"))
            added = true
        }
        if added { try? ctx.save() }
    }

    /// Recalculates every stored scale reading with the current formula (after new pairs).
    static func recalculateAll(_ ctx: ModelContext) {
        let h = heightCm(ctx), f = fit(ctx)
        for w in (try? ctx.fetch(FetchDescriptor<WeighIn>())) ?? [] {
            guard let z = w.impedance else { continue }
            w.bodyFat = estimate(lbs: w.lbs, impedance: z, heightCm: h, fit: f)?.percent
        }
        try? ctx.save()
    }

    /// Recalculates stored weigh-ins once, after the formula's inputs change in an update.
    static func recalculateOnce(_ ctx: ModelContext, key: String) {
        let k = "bodyFatRecalc." + key
        guard !UserDefaults.standard.bool(forKey: k) else { return }
        let h = heightCm(ctx), f = fit(ctx)
        for w in (try? ctx.fetch(FetchDescriptor<WeighIn>())) ?? [] {
            guard let z = w.impedance else { continue }
            w.bodyFat = estimate(lbs: w.lbs, impedance: z, heightCm: h, fit: f)?.percent
        }
        try? ctx.save()
        UserDefaults.standard.set(true, forKey: k)
    }

    static var sendToSheet: Bool {
        get { UserDefaults.standard.object(forKey: "bodyFatToSheet") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "bodyFatToSheet") }
    }

    private static func solve3(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a.enumerated().map { $0.element + [b[$0.offset]] }
        for col in 0..<3 {
            guard let piv = (col..<3).max(by: { abs(m[$0][col]) < abs(m[$1][col]) }), abs(m[piv][col]) > 1e-12 else { return nil }
            m.swapAt(col, piv)
            for r in 0..<3 where r != col {
                let f = m[r][col] / m[col][col]
                for k in col..<4 { m[r][k] -= f * m[col][k] }
            }
        }
        return (0..<3).map { m[$0][3] / m[$0][$0] }
    }
}

// MARK: - BMR and body water, standard or matched to INSMART

/// How BMR and body water are worked out on the Weigh in screen.
enum CompositionStyle: String {
    case standard, insmart
    static let key = "compositionStyle"
}

/// One set of figures INSMART showed, typed in by the person.
struct CompositionReading: Codable, Identifiable, Equatable {
    var id = UUID()
    var iso: String
    var weightKg: Double
    var leanKg: Double
    var insmartBMR: Double
    var insmartWaterPct: Double
}

/// Scales the standard BMR and body water estimates to agree with INSMART's figures,
/// using the average ratio over the saved readings.
struct CompositionCalibration {
    static let key = "compositionReadings"
    static let limit = 10

    let readings: [CompositionReading]

    /// `data` is what's stored under `key`. Empty means nothing has been saved yet.
    init(data: Data) {
        if data.isEmpty {
            readings = Self.seed
        } else {
            readings = (try? JSONDecoder().decode([CompositionReading].self, from: data)) ?? []
        }
    }

    static func encode(_ list: [CompositionReading]) -> Data {
        (try? JSONEncoder().encode(list)) ?? Data()
    }

    /// Katch-McArdle, kcal a day.
    static func standardBMR(leanKg: Double) -> Double { 370 + 21.6 * leanKg }

    /// Body water as a percentage of weight, taking water as 73% of lean mass.
    static func standardWaterPct(leanKg: Double, weightKg: Double) -> Double { 73 * leanKg / weightKg }

    /// 1 when there are no readings, which leaves the standard estimate as it is.
    var bmrRatio: Double {
        Self.mean(readings.map { $0.insmartBMR / Self.standardBMR(leanKg: $0.leanKg) })
    }

    var waterRatio: Double {
        Self.mean(readings.map { $0.insmartWaterPct / Self.standardWaterPct(leanKg: $0.leanKg, weightKg: $0.weightKg) })
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 1 : values.reduce(0, +) / Double(values.count)
    }

    /// Paul's reading, so only for the original Google Sheet install (as in `BodyFat.seedIfNeeded`).
    private static var seed: [CompositionReading] {
        guard API.mode == .sheet else { return [] }
        // A fixed id, so the row keeps its identity until the list is first saved.
        let id = UUID(uuidString: "00000000-0000-0000-0000-000020261211") ?? UUID()
        return [CompositionReading(id: id, iso: "2026-12-11", weightKg: 96.65, leanKg: 73.2, insmartBMR: 1767, insmartWaterPct: 49)]
    }
}

/// The "Body composition" section of the Weigh in screen.
struct BodyCompositionSection: View {
    let result: BodyFatResult
    let heightM: Double
    @AppStorage(CompositionStyle.key) private var style = CompositionStyle.standard
    @AppStorage(CompositionCalibration.key) private var readingsData = Data()

    private var weightKg: Double { (result.fatLbs + result.leanLbs) / 2.20462 }
    private var leanKg: Double { result.leanLbs / 2.20462 }
    private var calibration: CompositionCalibration { CompositionCalibration(data: readingsData) }

    private var bmr: Double {
        let standard = CompositionCalibration.standardBMR(leanKg: leanKg)
        return style == .insmart ? standard * calibration.bmrRatio : standard
    }

    private var water: String {
        let ratio = style == .insmart ? calibration.waterRatio : 1
        let litres = leanKg * 0.73 * ratio
        let percent = CompositionCalibration.standardWaterPct(leanKg: leanKg, weightKg: weightKg) * ratio
        return String(format: "%.1f L · %.0f%% of weight", litres, percent)
    }

    var body: some View {
        Section {
            headline
            WeightRow(label: "Fat mass", lbs: result.fatLbs)
            WeightRow(label: "Lean mass (everything that isn't fat)", lbs: result.leanLbs)
            LabeledContent("Body water (estimate)", value: water)
            Picker("BMR and body water", selection: $style) {
                Text("Standard").tag(CompositionStyle.standard)
                Text("Match INSMART").tag(CompositionStyle.insmart)
            }
            NavigationLink { CompositionReadingsView() } label: {
                IconLabel("INSMART readings", "list.number")
            }
        } header: {
            Text("Body composition").font(.system(.footnote, design: .rounded).weight(.semibold))
        } footer: {
            Text(explanation)
        }
    }

    private var headline: some View {
        HStack {
            stat(String(format: "%.1f%%", result.percent), "Body fat", .brand)
            stat(String(format: "%.1f", heightM > 0 ? weightKg / (heightM * heightM) : 0), "BMI", Color.protein)
            stat("\(Int(bmr.rounded()).formatted())", "BMR kcal", Color.fibre)
        }
        .padding(.vertical, 4)
    }

    private var explanation: String {
        let shared = "Body fat from the app's calibrated formula. BMI from your weight and height. BMR is the calories your body uses at rest."
        let count = calibration.readings.count
        let method: String
        if style == .standard {
            method = "Showing Standard: BMR from lean mass (Katch–McArdle formula) and body water as about 73% of lean mass."
        } else if count == 0 {
            method = "Match INSMART is on, but there are no INSMART readings yet, so these are the standard figures. Add one under INSMART readings."
        } else {
            method = "Showing Match INSMART: BMR and body water are adjusted to agree with your \(count) saved INSMART \(count == 1 ? "reading" : "readings")."
        }
        return "\(shared) \(method) Both styles are estimates, not medical measurements."
    }

    private func stat(_ value: String, _ label: String, _ colour: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(colour)
            Text(label).font(.caption).foregroundStyle(Color.brandMuted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Add and remove the INSMART figures used by "Match INSMART".
struct CompositionReadingsView: View {
    private enum LeanEntry: Hashable { case leanMass, bodyFat }

    @AppStorage(CompositionCalibration.key) private var readingsData = Data()
    @State private var date = Date()
    @State private var inKg = false
    @State private var weight = ""
    @State private var leanEntry = LeanEntry.leanMass
    @State private var lean = ""
    @State private var bmr = ""
    @State private var water = ""

    private var readings: [CompositionReading] { CompositionCalibration(data: readingsData).readings }
    private var unit: String { inKg ? "kg" : "lb" }

    var body: some View {
        List {
            savedSection
            if readings.count < CompositionCalibration.limit {
                addSection
            } else {
                Section {
                    Text("You have \(CompositionCalibration.limit) readings, the most the app keeps. Delete one to add another.")
                }
            }
        }
        .brandedList()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("INSMART readings")
        .toolbar { EditButton() }
    }

    private var savedSection: some View {
        Section {
            if readings.isEmpty {
                Text("No readings yet.").foregroundStyle(Color.brandMuted)
            }
            ForEach(readings) { reading in
                row(reading)
            }
            .onDelete(perform: delete)
        } header: {
            Text("Saved")
        } footer: {
            Text("Match INSMART averages these to adjust the app's BMR and body water. Swipe a reading to delete it.")
        }
    }

    private var addSection: some View {
        Section {
            DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
            Picker("Weights in", selection: $inKg) {
                Text("lb").tag(false)
                Text("kg").tag(true)
            }
            field("Weight (\(unit))", text: $weight)
            Picker("Enter", selection: $leanEntry) {
                Text("Lean mass").tag(LeanEntry.leanMass)
                Text("Body fat %").tag(LeanEntry.bodyFat)
            }
            field(leanEntry == .leanMass ? "Lean mass (\(unit))" : "Body fat (%)", text: $lean)
            field("BMR (kcal)", text: $bmr)
            field("Body water (%)", text: $water)
            Button("Add reading", action: add)
                .disabled(draft == nil)
        } header: {
            Text("Add a reading")
        } footer: {
            Text("Copy the figures INSMART shows for one weigh-in.")
        }
    }

    private func row(_ reading: CompositionReading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reading.iso)
            Text(String(format: "%.1f kg, lean %.1f kg", reading.weightKg, reading.leanKg))
                .font(.caption).foregroundStyle(Color.brandMuted)
            Text(String(format: "BMR %.0f kcal, body water %.1f%%", reading.insmartBMR, reading.insmartWaterPct))
                .font(.caption).foregroundStyle(Color.brandMuted)
        }
        .accessibilityElement(children: .combine)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(title)
        }
    }

    private func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    /// The reading in the form, or nil until every figure is there and believable.
    private var draft: CompositionReading? {
        guard let typedWeight = number(weight), let typedLean = number(lean),
              let typedBMR = number(bmr), let typedWater = number(water) else { return nil }
        let perKg = inKg ? 1 : 2.20462
        let weightKg = typedWeight / perKg
        let leanKg = leanEntry == .leanMass ? typedLean / perKg : weightKg * (1 - typedLean / 100)
        guard weightKg >= 30, weightKg <= 300,
              leanKg >= weightKg * 0.3, leanKg <= weightKg * 0.97,
              typedBMR >= 700, typedBMR <= 5000,
              typedWater >= 25, typedWater <= 80 else { return nil }
        return CompositionReading(iso: Parse.isoString(date), weightKg: weightKg, leanKg: leanKg,
                                  insmartBMR: typedBMR, insmartWaterPct: typedWater)
    }

    private func add() {
        guard let new = draft else { return }
        let list = (readings + [new]).sorted { $0.iso > $1.iso }
        readingsData = CompositionCalibration.encode(list)
        weight = ""
        lean = ""
        bmr = ""
        water = ""
    }

    private func delete(_ offsets: IndexSet) {
        var list = readings
        list.remove(atOffsets: offsets)
        readingsData = CompositionCalibration.encode(list)
    }
}
