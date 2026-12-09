import SwiftUI
import HealthKit

/// Test screen: proves the sideloaded build can read (and is allowed to write)
/// Apple Health data. Nothing is written to Health from this screen.
@MainActor
final class HealthCheckModel: ObservableObject {
    @Published var status = "Tap \"Run HealthKit check\" to start."
    @Published var rows: [(String, String)] = []
    @Published var busy = false

    private let store = HKHealthStore()

    private var readTypes: Set<HKObjectType> {
        var set: Set<HKObjectType> = [HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis)]
        let ids: [HKQuantityTypeIdentifier] = [
            .bodyMass, .bodyFatPercentage, .stepCount, .activeEnergyBurned,
            .restingHeartRate, .heartRateVariabilitySDNN, .appleExerciseTime
        ]
        ids.forEach { set.insert(HKQuantityType($0)) }
        return set
    }

    private var writeTypes: Set<HKSampleType> {
        [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage)]
    }

    func run() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = "Apple Health isn't available on this device."
            return
        }
        busy = true
        defer { busy = false }

        do {
            try await store.requestAuthorization(toShare: writeTypes, read: readTypes)
        } catch {
            status = "❌ HealthKit refused the request: \(error.localizedDescription)\n\nThis normally means the app was signed without the HealthKit entitlement."
            rows = []
            return
        }

        var out: [(String, String)] = []

        if let s = try? await latest(.bodyMass) {
            out.append(("Latest weight", "\(fmt(s.quantity.doubleValue(for: .pound()), 1)) lb, \(dateText(s.endDate))"))
        } else { out.append(("Latest weight", "none found")) }

        if let s = try? await latest(.bodyFatPercentage) {
            out.append(("Latest body fat", "\(fmt(s.quantity.doubleValue(for: .percent()) * 100, 1))%, \(dateText(s.endDate))"))
        } else { out.append(("Latest body fat", "none found")) }

        if let v = try? await sumToday(.stepCount, unit: .count()) {
            out.append(("Steps today", fmt(v, 0)))
        } else { out.append(("Steps today", "none found")) }

        if let v = try? await sumToday(.activeEnergyBurned, unit: .kilocalorie()) {
            out.append(("Active energy today", "\(fmt(v, 0)) kcal"))
        } else { out.append(("Active energy today", "none found")) }

        if let s = try? await latest(.restingHeartRate) {
            out.append(("Resting heart rate", "\(fmt(s.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())), 0)) bpm, \(dateText(s.endDate))"))
        } else { out.append(("Resting heart rate", "none found")) }

        if let s = try? await latest(.heartRateVariabilitySDNN) {
            out.append(("HRV", "\(fmt(s.quantity.doubleValue(for: .secondUnit(with: .milli)), 0)) ms, \(dateText(s.endDate))"))
        } else { out.append(("HRV", "none found")) }

        if let h = try? await sleepLastNight() {
            out.append(("Sleep last night", h > 0 ? Fmt.hoursMinutes(h) : "none found"))
        } else { out.append(("Sleep last night", "none found")) }

        if let w = try? await workoutsLast30Days() {
            let latestText = w.first.map { " (latest: \($0.workoutActivityType.name), \(dateText($0.startDate)))" } ?? ""
            out.append(("Workouts, last 30 days", "\(w.count)\(latestText)"))
        } else { out.append(("Workouts, last 30 days", "none found")) }

        rows = out
        let found = out.filter { $0.1 != "none found" }.count
        status = found > 0
            ? "✅ HealthKit works. \(found) of \(out.count) checks returned data."
            : "⚠️ The request went through but nothing came back. Check Settings > Health > Data Access & Devices > PR Weight and Fitness and turn every category on, then run the check again."
    }

    // MARK: Queries

    private func latest(_ id: HKQuantityTypeIdentifier) async throws -> HKQuantitySample? {
        let d = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1)
        return try await d.result(for: store).first
    }

    private func sumToday(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async throws -> Double? {
        let start = Calendar.current.startOfDay(for: Date())
        let pred = HKQuery.predicateForSamples(withStart: start, end: Date())
        let d = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: pred),
            options: .cumulativeSum)
        return try await d.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    /// Same rule as the web app: samples starting between 6pm yesterday and
    /// midday today, awake / in bed dropped, overlaps merged.
    private func sleepLastNight() async throws -> Double {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .hour, value: -6, to: today)!
        let to = cal.date(byAdding: .hour, value: 12, to: today)!
        let pred = HKQuery.predicateForSamples(withStart: from, end: to)
        let d = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: pred)],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let intervals = try await d.result(for: store)
            .filter { asleep.contains($0.value) && $0.startDate >= from && $0.startDate < to }
            .map { ($0.startDate, $0.endDate) }
            .sorted { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for iv in intervals {
            if let last = merged.last, iv.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, iv.1)
            } else {
                merged.append(iv)
            }
        }
        return merged.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) } / 3600
    }

    private func workoutsLast30Days() async throws -> [HKWorkout] {
        let since = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let d = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since, end: Date()))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        return try await d.result(for: store)
    }

    // MARK: Formatting

    private func fmt(_ v: Double, _ dp: Int) -> String { String(format: "%.\(dp)f", v) }

    private func dateText(_ d: Date) -> String {
        d.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}

extension HKWorkoutActivityType {
    var name: String {
        switch self {
        case .walking: return "Walking"
        case .running: return "Running"
        case .cycling: return "Cycling"
        case .traditionalStrengthTraining: return "Strength training"
        case .functionalStrengthTraining: return "Functional strength"
        case .highIntensityIntervalTraining: return "HIIT"
        case .archery: return "Archery"
        case .swimming: return "Swimming"
        case .elliptical: return "Elliptical"
        case .rowing: return "Rowing"
        case .yoga: return "Yoga"
        case .hiking: return "Hiking"
        default: return "Workout"
        }
    }
}

struct HealthCheckView: View {
    @StateObject private var model = HealthCheckModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(model.status)
                    Button {
                        Task { await model.run() }
                    } label: {
                        HStack {
                            Text("Run HealthKit check")
                            if model.busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(model.busy)
                } footer: {
                    Text("The first time, iOS asks which Health data PR Weight and Fitness may use. Turn all categories on. This screen only reads; nothing is saved to Health.")
                }

                if !model.rows.isEmpty {
                    Section("What came back") {
                        ForEach(model.rows.indices, id: \.self) { i in
                            LabeledContent(model.rows[i].0, value: model.rows[i].1)
                        }
                    }
                }
            }
            .navigationTitle("HealthKit check")
        }
    }
}
