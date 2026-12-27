import SwiftUI
import HealthKit

/// What's needed to work out heart rate zones (Karvonen method).
struct WatchZoneInputs {
    let rest: Double
    let max: Double

    static let phoneKey = "watchZones"

    /// Saves the figures the iPhone sent: {"rest": Int, "max": Int}. Rest is 0 if unknown.
    static func save(_ d: [String: Any]) {
        guard let max = (d["max"] as? NSNumber)?.intValue, max > 0 else { return }
        let rest = (d["rest"] as? NSNumber)?.intValue ?? 0
        UserDefaults.standard.set(["rest": rest, "max": max], forKey: phoneKey)
    }

    /// The iPhone's figures first, then this watch's Health data. Nil if the age is unknown.
    static func load(_ store: HKHealthStore) async -> WatchZoneInputs? {
        let phone = UserDefaults.standard.dictionary(forKey: phoneKey)
        var maxHR = (phone?["max"] as? NSNumber)?.doubleValue ?? 0
        var rest = (phone?["rest"] as? NSNumber)?.doubleValue ?? 0
        if maxHR <= 0, let born = try? store.dateOfBirthComponents(),
           let date = Calendar(identifier: .gregorian).date(from: born),
           let age = Calendar.current.dateComponents([.year], from: date, to: Date()).year, age > 0 {
            maxHR = 208 - 0.7 * Double(age)
        }
        guard maxHR > 0 else { return nil }
        if rest <= 0 {
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate))],
                sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
                limit: 1)
            if let s = try? await query.result(for: store).first {
                rest = s.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            }
        }
        if rest <= 0 { rest = 60 }      // a typical figure until Health has one
        guard maxHR > rest else { return nil }
        return WatchZoneInputs(rest: rest, max: maxHR)
    }

    /// 0 is below zone 1; 1 to 5 are the zones.
    func zone(_ bpm: Double) -> Int {
        let part = (bpm - rest) / (max - rest)
        switch part {
        case ..<0.5: return 0
        case ..<0.6: return 1
        case ..<0.7: return 2
        case ..<0.8: return 3
        case ..<0.9: return 4
        default: return 5
        }
    }

    static func label(_ zone: Int) -> String {
        switch zone {
        case 1: return "Zone 1 · Very easy"
        case 2: return "Zone 2 · Easy"
        case 3: return "Zone 3 · Moderate"
        case 4: return "Zone 4 · Hard"
        case 5: return "Zone 5 · Very hard"
        default: return "Below zone 1"
        }
    }

    static func colour(_ zone: Int) -> Color {
        switch zone {
        case 1: return .blue
        case 2: return .green
        case 3: return .yellow
        case 4: return .orange
        case 5: return .red
        default: return .gray
        }
    }
}

/// The current zone, shown during a workout.
struct HeartZoneLine: View {
    @ObservedObject private var w = WorkoutManager.shared

    var body: some View {
        if let inputs = w.zones {
            if w.heartRate > 0 {
                let zone = inputs.zone(w.heartRate)
                Text(WatchZoneInputs.label(zone))
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .foregroundStyle(WatchZoneInputs.colour(zone))
            }
        } else if w.zonesChecked {
            Text("Zones need your age").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
