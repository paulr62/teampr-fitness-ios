import SwiftUI
import Charts
import HealthKit

/// One weekly average on a cardio fitness chart.
struct CardioPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Cardio fitness (VO₂ max) and resting heart rate by week, from Apple Health.
struct CardioFitnessView: View {
    /// One store for this view, as HealthKit recommends.
    private static let store = HKHealthStore()
    private static let vo2Unit = HKUnit(from: "ml/kg*min")
    private static let bpmUnit = HKUnit.count().unitDivided(by: .minute())

    @State private var months = 12
    @State private var vo2: [CardioPoint] = []
    @State private var resting: [CardioPoint] = []
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $months) {
                    Text("3 months").tag(3)
                    Text("12 months").tag(12)
                }
                .pickerStyle(.segmented)
            }
            if loaded && vo2.isEmpty && resting.isEmpty {
                Text("No cardio fitness or resting heart rate yet. These come from an Apple Watch through Apple Health (More > Settings > Apple Health).")
                    .foregroundStyle(Color.brandMuted)
            }
            if !vo2.isEmpty {
                CardioTrendCard(title: "Cardio fitness (VO₂ max)", unit: "ml/kg/min", points: vo2, higherIsBetter: true)
            }
            if !resting.isEmpty {
                CardioTrendCard(title: "Resting heart rate", unit: "bpm", points: resting, higherIsBetter: false)
            }
            Section {
                Text("Cardio fitness (VO₂ max) is estimated by Apple Watch during outdoor walks, runs and hikes. Higher is better; it rises slowly with regular brisk activity.")
                    .font(.callout).foregroundStyle(Color.brandMuted)
            } footer: {
                Text("General information, not medical advice. Speak to your GP about any heart rate you're worried about.")
            }
        }
        .brandedList()
        .navigationTitle("Cardio fitness")
        .task(id: months) { await load() }
    }

    private func load() async {
        guard HKHealthStore.isHealthDataAvailable() else { loaded = true; return }
        let types: Set<HKObjectType> = [HKQuantityType(.vo2Max), HKQuantityType(.restingHeartRate)]
        try? await Self.store.requestAuthorization(toShare: [], read: types)
        let since = Calendar.current.date(byAdding: .month, value: -months, to: Date()) ?? Date()
        async let v = weekly(.vo2Max, unit: Self.vo2Unit, since: since)
        async let r = weekly(.restingHeartRate, unit: Self.bpmUnit, since: since)
        vo2 = (try? await v) ?? []
        resting = (try? await r) ?? []
        loaded = true
    }

    /// Weekly averages of one quantity type since the given date, oldest first.
    private func weekly(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date) async throws -> [CardioPoint] {
        let predicate = HKQuery.predicateForSamples(withStart: since, end: Date(), options: .strictStartDate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )
        let samples = try await descriptor.result(for: Self.store)
        let calendar = Calendar.current
        let byWeek = Dictionary(grouping: samples) { sample in
            calendar.dateInterval(of: .weekOfYear, for: sample.startDate)?.start ?? sample.startDate
        }
        return byWeek.map { entry -> CardioPoint in
            let values = entry.value.map { $0.quantity.doubleValue(for: unit) }
            return CardioPoint(date: entry.key, value: values.reduce(0, +) / Double(values.count))
        }
        .sorted { $0.date < $1.date }
    }
}

/// A weekly trend chart with the latest value and the change over the period.
struct CardioTrendCard: View {
    let title: String
    let unit: String
    let points: [CardioPoint]
    let higherIsBetter: Bool

    private var latest: Double { points.last?.value ?? 0 }
    private var change: Double { (points.last?.value ?? 0) - (points.first?.value ?? 0) }

    private var verdict: (text: String, color: Color) {
        if abs(change) < 0.5 { return ("About the same as the start of this period.", .brandMuted) }
        let up = change > 0
        let good = up == higherIsBetter
        if good { return (up ? "Up over this period. Keep it up." : "Down over this period, which is a good direction.", Color.brand) }
        return (up ? "Up over this period. Check your sleep and recovery." : "Down over this period. Keep an eye on it.", .fibre)
    }

    var body: some View {
        Section(title) {
            Chart(points) { p in
                LineMark(x: .value("Week", p.date), y: .value(unit, p.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.brand)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 150)
            LabeledContent("Latest week", value: String(format: "%.1f %@", latest, unit))
            LabeledContent("Change over period", value: String(format: "%+.1f %@", change, unit))
            Text(verdict.text).font(.callout).foregroundStyle(verdict.color)
        }
    }
}
