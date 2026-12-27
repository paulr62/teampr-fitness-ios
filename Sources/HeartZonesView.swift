import SwiftUI
import HealthKit

/// Heart rate zones by the Karvonen method, the same sum the watch uses.
enum HRZoneMath {
    /// Age in whole years from the date of birth given at setup, or from Apple Health.
    static func age(_ store: HKHealthStore) -> Int? {
        var born: Date?
        let saved = UserDefaults.standard.double(forKey: "birthday")
        if saved != 0 {
            born = Date(timeIntervalSince1970: saved)
        } else if let parts = try? store.dateOfBirthComponents() {
            born = Calendar(identifier: .gregorian).date(from: parts)
        }
        guard let born, let years = Calendar.current.dateComponents([.year], from: born, to: Date()).year, years > 0 else { return nil }
        return years
    }

    static func maxHeartRate(_ store: HKHealthStore = HKHealthStore()) -> Double? {
        age(store).map { 208 - 0.7 * Double($0) }
    }

    static func latestRestingHR(_ store: HKHealthStore) async -> Double? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1)
        let sample = try? await query.result(for: store).first
        return sample?.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
    }

    /// 0 is below zone 1; 1 to 5 are the zones.
    static func zone(_ bpm: Double, rest: Double, max: Double) -> Int {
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
}

private struct ZoneInfo: Identifiable {
    let id: Int
    let name: String
    let about: String
    let colour: Color

    static var all: [ZoneInfo] {
        [ZoneInfo(id: 1, name: "Very easy", about: "Gentle movement, such as warming up or a relaxed stroll. You can chat freely.", colour: .protein),
         ZoneInfo(id: 2, name: "Easy", about: "A comfortable pace you could keep up for a long while, still able to talk.", colour: .water),
         ZoneInfo(id: 3, name: "Moderate", about: "Breathing harder. You can manage short sentences.", colour: .fibre),
         ZoneInfo(id: 4, name: "Hard", about: "Tough work that you can hold for a few minutes. Only a few words at a time.", colour: .brand),
         ZoneInfo(id: 5, name: "Very hard", about: "Close to flat out, for short bursts only.", colour: .over)]
    }
}

private struct ZoneReport {
    var minutes: [Double] = Array(repeating: 0, count: 6)
    var workouts = 0
    var rest = 60.0
    var max = 0.0
    var restKnown = false

    var total: Double { minutes.reduce(0, +) }
}

/// Minutes spent in each heart rate zone during recent workouts.
struct HeartZonesView: View {
    private enum Phase {
        case loading
        case message(String)
        case ready(ZoneReport)
    }

    @State private var days = 7
    @State private var phase = Phase.loading
    private let store = HKHealthStore()

    var body: some View {
        List {
            Picker("Period", selection: $days) {
                Text("7 days").tag(7)
                Text("28 days").tag(28)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            switch phase {
            case .loading:
                HStack { ProgressView(); Text("Reading your workouts…") }
            case .message(let text):
                Text(text).foregroundStyle(Color.brandMuted)
            case .ready(let report):
                chart(report)
                explanations(report)
            }
        }
        .brandedList()
        .navigationTitle("Heart rate zones")
        .task(id: days) { await load() }
    }

    private func chart(_ r: ZoneReport) -> some View {
        let longest = Swift.max(1, r.minutes.dropFirst().max() ?? 1)
        return Section {
            ForEach(ZoneInfo.all) { z in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Zone \(z.id) · \(z.name)").font(.system(.headline, design: .rounded))
                        Spacer()
                        Text("\(Int(r.minutes[z.id].rounded())) min").monospacedDigit().foregroundStyle(Color.brandMuted)
                    }
                    ProgressView(value: Swift.min(longest, r.minutes[z.id]), total: longest).tint(z.colour)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Zone \(z.id), \(z.name)")
                .accessibilityValue("\(Int(r.minutes[z.id].rounded())) minutes")
            }
            LabeledContent("Below zone 1", value: "\(Int(r.minutes[0].rounded())) min")
        } header: {
            Text("\(r.workouts) workout\(r.workouts == 1 ? "" : "s")")
        } footer: {
            Text("Worked out from a maximum of about \(Int(r.max.rounded())) bpm for your age and a resting heart rate of \(Int(r.rest.rounded())) bpm\(r.restKnown ? "" : " (a typical figure, as Health has none for you yet)").")
        }
    }

    private func explanations(_ r: ZoneReport) -> some View {
        Section {
            ForEach(ZoneInfo.all) { z in
                VStack(alignment: .leading, spacing: 2) {
                    Text("Zone \(z.id): \(range(z.id, r))").font(.system(.subheadline, design: .rounded).weight(.semibold))
                    Text(z.about).font(.callout).foregroundStyle(Color.brandMuted)
                }
            }
        } header: {
            Text("What the zones mean")
        } footer: {
            Text("Zones are estimates, not medical advice. Speak to your GP about any heart rate you're worried about.")
        }
    }

    private func range(_ zone: Int, _ r: ZoneReport) -> String {
        let reserve = r.max - r.rest
        let low = r.rest + reserve * (0.4 + 0.1 * Double(zone))
        let high = low + reserve * 0.1
        return "\(Int(low.rounded()))–\(Int(high.rounded())) bpm"
    }

    // MARK: Health

    private func load() async {
        phase = .loading
        guard HKHealthStore.isHealthDataAvailable() else {
            phase = .message("Apple Health isn't available on this device.")
            return
        }
        var read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.restingHeartRate)]
        if UserDefaults.standard.double(forKey: "birthday") == 0 { read.insert(HKCharacteristicType(.dateOfBirth)) }
        do {
            try await store.requestAuthorization(toShare: [], read: read)
            guard let maxHR = HRZoneMath.maxHeartRate(store) else {
                phase = .message("Zones need your age. Add your date of birth in the Health app, then open this screen again.")
                return
            }
            var report = ZoneReport()
            report.max = maxHR
            if let rest = await HRZoneMath.latestRestingHR(store), rest < maxHR {
                report.rest = rest
                report.restKnown = true
            }
            try await fill(&report)
            if Task.isCancelled { return }
            if report.workouts == 0 {
                phase = .message("No workouts in the last \(days) days. Start one on your Apple Watch and it will show here. If you have some, check that this app can read workouts in the Health app.")
            } else if report.total == 0 {
                phase = .message("Your workouts from the last \(days) days have no heart rate readings. These usually come from an Apple Watch or a heart rate strap.")
            } else {
                phase = .ready(report)
            }
        } catch {
            if Task.isCancelled { return }
            phase = .message("Couldn't read Apple Health: \(error.localizedDescription)")
        }
    }

    /// Adds up each workout's heart rate, a minute at a time.
    private func fill(_ report: inout ZoneReport) async throws {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: from, end: Date()))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)])
        let workouts = try await query.result(for: store)
        report.workouts = workouts.count
        let unit = HKUnit.count().unitDivided(by: .minute())
        var counted = from
        for w in workouts {
            // Two apps can record the same session: count each moment once.
            let begin = Swift.max(w.startDate, counted)
            let end = w.endDate
            guard end > begin else { continue }
            counted = end
            let samples = HKQuery.predicateForSamples(withStart: begin, end: end)
            let perMinute = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: samples),
                options: .discreteAverage,
                anchorDate: begin,
                intervalComponents: DateComponents(minute: 1))
            let buckets = try await perMinute.result(for: store).statistics()
            for s in buckets {
                guard let bpm = s.averageQuantity()?.doubleValue(for: unit) else { continue }
                let seconds = Swift.min(s.endDate, end).timeIntervalSince(Swift.max(s.startDate, begin))
                guard seconds > 0 else { continue }
                report.minutes[HRZoneMath.zone(bpm, rest: report.rest, max: report.max)] += seconds / 60
            }
        }
    }
}
