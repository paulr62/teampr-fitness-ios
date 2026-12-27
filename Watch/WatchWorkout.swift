import SwiftUI
import HealthKit

/// A workout on the watch: live heart rate and calories, saved to Apple Health.
/// The iPhone app picks it up from Health on its next sync.
final class WorkoutManager: NSObject, ObservableObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = WorkoutManager()
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    @Published var running = false
    @Published var paused = false
    @Published var heartRate: Double = 0
    @Published var calories: Double = 0
    @Published var started: Date?
    @Published var title = ""
    @Published var message: String?
    @Published var zones: WatchZoneInputs?
    @Published var zonesChecked = false

    static let kinds: [(name: String, icon: String, type: HKWorkoutActivityType, outdoor: Bool)] = [
        ("Strength", "figure.strengthtraining.traditional", .traditionalStrengthTraining, false),
        ("Walk", "figure.walk", .walking, true),
        ("Run", "figure.run", .running, true),
        ("Cycle", "figure.outdoor.cycle", .cycling, true),
        ("HIIT", "figure.highintensity.intervaltraining", .highIntensityIntervalTraining, false),
        ("Other", "figure.mixed.cardio", .other, false),
    ]

    func start(_ kind: (name: String, icon: String, type: HKWorkoutActivityType, outdoor: Bool)) async {
        guard !running else { return }
        do {
            try await store.requestAuthorization(
                toShare: [HKObjectType.workoutType(), HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate)],
                read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKObjectType.workoutType(),
                       HKQuantityType(.restingHeartRate), HKCharacteristicType(.dateOfBirth)])
            let config = HKWorkoutConfiguration()
            config.activityType = kind.type
            config.locationType = kind.outdoor ? .outdoor : .indoor
            let s = try HKWorkoutSession(healthStore: store, configuration: config)
            let b = s.associatedWorkoutBuilder()
            b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            s.delegate = self
            b.delegate = self
            session = s; builder = b
            let now = Date()
            s.startActivity(with: now)
            try await b.beginCollection(at: now)
            await MainActor.run {
                self.title = kind.name; self.started = now; self.running = true; self.paused = false
                self.heartRate = 0; self.calories = 0; self.message = nil
                self.zones = nil; self.zonesChecked = false
            }
            let inputs = await WatchZoneInputs.load(store)
            await MainActor.run { self.zones = inputs; self.zonesChecked = true }
        } catch {
            await MainActor.run { self.message = "Couldn't start: \(error.localizedDescription)" }
        }
    }

    func togglePause() {
        guard let session else { return }
        if paused { session.resume() } else { session.pause() }
    }

    func end() async {
        guard let session, let builder else { return }
        session.end()
        do {
            try await builder.endCollection(at: Date())
            _ = try await builder.finishWorkout()
            await MainActor.run {
                self.message = "Saved: \(self.title), \(Int(self.calories)) kcal. It'll appear in the app after your iPhone syncs with Health."
            }
        } catch {
            await MainActor.run { self.message = "Couldn't save: \(error.localizedDescription)" }
        }
        await MainActor.run { self.running = false; self.paused = false }
        self.session = nil; self.builder = nil
    }

    // MARK: Delegates

    func workoutSession(_ s: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async { self.paused = toState == .paused }
    }

    func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.message = error.localizedDescription }
    }

    func workoutBuilderDidCollectEvent(_ b: HKLiveWorkoutBuilder) {}

    func workoutBuilder(_ b: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        let hr = b.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?
            .doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let kcal = b.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        DispatchQueue.main.async {
            if let hr { self.heartRate = hr }
            if let kcal { self.calories = kcal }
        }
    }
}

struct WorkoutStart: View {
    @ObservedObject private var w = WorkoutManager.shared

    var body: some View {
        if w.running {
            WorkoutLive()
        } else {
            List {
                if let msg = w.message { Text(msg).font(.footnote) }
                ForEach(WorkoutManager.kinds, id: \.name) { k in
                    Button { Task { await w.start(k) } } label: { Label(k.name, systemImage: k.icon) }
                }
            }
            .navigationTitle("Workout")
        }
    }
}

struct WorkoutLive: View {
    @ObservedObject private var w = WorkoutManager.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(w.title).font(.headline)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(elapsed(ctx.date)).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(w.paused ? .orange : .primary)
                }
                HStack {
                    Label("\(Int(w.heartRate))", systemImage: "heart.fill").foregroundStyle(.red)
                        .accessibilityLabel("Heart rate \(Int(w.heartRate)) beats per minute")
                    Spacer()
                    Label("\(Int(w.calories))", systemImage: "flame.fill").foregroundStyle(.orange)
                        .accessibilityLabel("\(Int(w.calories)) kilocalories")
                }
                .font(.title3.weight(.semibold)).monospacedDigit()
                HeartZoneLine()
                HStack {
                    Button(w.paused ? "Resume" : "Pause") { w.togglePause() }
                    Button("End") { Task { await w.end() } }.tint(.red)
                }
                NavigationLink { WatchStrength() } label: {
                    Label("Strength", systemImage: "figure.strengthtraining.traditional")
                }
                NavigationLink { WatchIntervals() } label: {
                    Label("Interval timer", systemImage: "timer")
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationBarBackButtonHidden(true)
    }

    private func elapsed(_ now: Date) -> String {
        guard let s = w.started else { return "0:00" }
        let t = Int(now.timeIntervalSince(s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
