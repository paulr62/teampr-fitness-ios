import Foundation

/// How weights are shown. Everything is stored in pounds; this only changes the display
/// and how typed weights are read.
enum WeightUnit: String, CaseIterable, Identifiable {
    case all, st, kg, lb
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "All three (lb, st and lb, kg)"
        case .st: return "Stone and pounds"
        case .kg: return "Kilograms"
        case .lb: return "Pounds"
        }
    }
    /// Units you can type a weight in.
    static let entry: [WeightUnit] = [.lb, .st, .kg]
}

enum Units {
    static let key = "weightUnit"

    static var weight: WeightUnit {
        WeightUnit(rawValue: UserDefaults.standard.string(forKey: key) ?? "all") ?? .all
    }

    /// e.g. "15 st 6.3 lb", "98.1 kg", "216.3 lb".
    static func w(_ lbs: Double?, _ unit: WeightUnit = weight) -> String {
        guard let lbs else { return "–" }
        switch unit {
        case .all: return "\(w(lbs, .lb)) · \(w(lbs, .st)) · \(w(lbs, .kg))"
        case .lb: return String(format: "%.1f lb", lbs)
        case .kg: return String(format: "%.1f kg", lbs / 2.20462)
        case .st:
            let r = (lbs * 10).rounded() / 10
            let st = Int(r / 14)
            return String(format: "%d st %.1f lb", st, r - Double(st) * 14)
        }
    }

    /// A change, with a sign: "-1.4 lb", "-0.6 kg", "-1 st 2.0 lb".
    static func change(_ lbs: Double, _ unit: WeightUnit = weight) -> String {
        let sign = lbs > 0 ? "+" : (lbs < 0 ? "−" : "")
        let a = abs(lbs)
        switch unit {
        case .all:
            return a < 14 ? "\(change(lbs, .lb)) · \(change(lbs, .kg))"
                          : "\(change(lbs, .lb)) · \(change(lbs, .st)) · \(change(lbs, .kg))"
        case .lb: return sign + String(format: "%.1f lb", a)
        case .kg: return sign + String(format: "%.1f kg", a / 2.20462)
        case .st:
            if a < 14 { return sign + String(format: "%.1f lb", a) }
            let st = Int(a / 14)
            return sign + String(format: "%d st %.1f lb", st, a - Double(st) * 14)
        }
    }

    /// An amount without a sign, e.g. "12.4 lb", "1 st 3.2 lb", "5.6 kg".
    static func amount(_ lbs: Double, _ unit: WeightUnit = weight) -> String {
        let a = abs(lbs)
        if unit == .all {
            return a < 14 ? "\(amount(a, .lb)) · \(amount(a, .kg))"
                          : "\(amount(a, .lb)) · \(amount(a, .st)) · \(amount(a, .kg))"
        }
        let c = change(a, unit)
        return c.hasPrefix("+") ? String(c.dropFirst()) : c
    }

    /// The number to plot on a chart, and the axis unit.
    static func chart(_ lbs: Double, _ unit: WeightUnit = weight) -> Double {
        switch unit {
        case .lb, .all: return lbs
        case .kg: return lbs / 2.20462
        case .st: return lbs / 14
        }
    }
    static var chartUnit: String { weight == .all ? "lb" : weight.rawValue }

    /// The first unit, for a big headline figure; the others go underneath (see secondary).
    static func primary(_ lbs: Double) -> String { amount(lbs, weight == .all ? .lb : weight) }
    /// With All three: the stone and kg versions of a headline figure, else nil.
    static func secondary(_ lbs: Double) -> String? {
        guard weight == .all else { return nil }
        // Under a stone the stone version would just repeat the pounds, so show kg alone.
        return abs(lbs) < 14 ? amount(lbs, .kg) : "\(amount(lbs, .st)) · \(amount(lbs, .kg))"
    }

    /// Reads a typed weight in the chosen unit. Stone accepts "15 6.5", "15st 6.5" or "15.5".
    static func parse(_ text: String, _ unit: WeightUnit = weight) -> Double? {
        let t = text.lowercased().replacingOccurrences(of: ",", with: ".")
        let nums = t.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard let first = nums.first, first > 0 else { return nil }
        let lbs: Double
        switch unit {
        case .lb, .all: lbs = first
        case .kg: lbs = first * 2.20462
        case .st: lbs = nums.count >= 2 ? first * 14 + nums[1] : first * 14
        }
        return lbs >= 50 && lbs <= 1000 ? (lbs * 10).rounded() / 10 : nil
    }

    static var entryHint: String {
        switch weight {
        case .lb, .all: return "lb"
        case .kg: return "kg"
        case .st: return "st lb, e.g. 15 6.5"
        }
    }
}
