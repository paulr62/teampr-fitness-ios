import Foundation
import SwiftData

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
