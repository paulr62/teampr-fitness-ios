import SwiftUI
import WatchKit

struct IntervalPlan {
    let title: String
    let work: Int
    let rest: Int
    let rounds: Int
    let workoutKind: String      // a name from WorkoutManager.kinds
    let workName: String
    let restName: String

    var detail: String { "\(CountdownTimer.text(work)) / \(CountdownTimer.text(rest)) × \(rounds)" }

    static let presets = [
        IntervalPlan(title: "Walk and jog", work: 60, rest: 90, rounds: 8, workoutKind: "Run", workName: "Jog", restName: "Walk"),
        IntervalPlan(title: "HIIT", work: 30, rest: 30, rounds: 10, workoutKind: "HIIT", workName: "Work", restName: "Rest"),
    ]
}

/// Runs the work and rest phases. Lives outside the screen so it keeps going if you leave.
final class IntervalRunner: ObservableObject {
    static let shared = IntervalRunner()

    struct Phase {
        let isWork: Bool
        let seconds: Int
        let round: Int
    }

    let timer = CountdownTimer()
    @Published private(set) var plan: IntervalPlan?
    @Published private(set) var index = 0
    @Published private(set) var finished = false
    @Published private(set) var starting = false
    private var phases: [Phase] = []
    /// The start time of the workout this timer began, so it only ends its own.
    private var ownWorkout: Date?

    var phase: Phase? { phases.indices.contains(index) ? phases[index] : nil }

    private init() {
        timer.onFinish = { [weak self] end in self?.advance(from: end) }
    }

    @MainActor
    func start(_ p: IntervalPlan, trackWorkout: Bool) async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        let workouts = WorkoutManager.shared
        ownWorkout = nil
        // Start the workout first, so a permission prompt doesn't eat into the first interval.
        if trackWorkout, !workouts.running, let kind = WorkoutManager.kinds.first(where: { $0.name == p.workoutKind }) {
            await workouts.start(kind)
            if workouts.running { ownWorkout = workouts.started }
        }
        var list: [Phase] = []
        for round in 1...max(1, p.rounds) {
            list.append(Phase(isWork: true, seconds: p.work, round: round))
            if round < p.rounds { list.append(Phase(isWork: false, seconds: p.rest, round: round)) }
        }
        phases = list
        index = 0
        finished = false
        plan = p
        timer.start(seconds: list[0].seconds)
        WKInterfaceDevice.current().play(.start)
    }

    func togglePause() {
        let workouts = WorkoutManager.shared
        let pausing = !timer.paused
        if pausing { timer.pause() } else { timer.resume() }
        if ownWorkout != nil, workouts.started == ownWorkout, workouts.paused != pausing { workouts.togglePause() }
        WKInterfaceDevice.current().play(.click)
    }

    /// Stops and returns to the list of timers.
    func close() {
        timer.stop()
        endOwnWorkout(after: 0)
        plan = nil
        finished = false
    }

    private func advance(from end: Date) {
        var begin = end
        var next = index + 1
        // Skip any phases that went by while the app was paused by the system.
        while next < phases.count && begin.addingTimeInterval(TimeInterval(phases[next].seconds)) <= Date() {
            begin = begin.addingTimeInterval(TimeInterval(phases[next].seconds))
            next += 1
        }
        guard next < phases.count else {
            finished = true
            WKInterfaceDevice.current().play(.success)
            endOwnWorkout(after: 2)
            return
        }
        index = next
        timer.start(seconds: phases[next].seconds, from: begin)
        WKInterfaceDevice.current().play(phases[next].isWork ? .start : .stop)
    }

    private func endOwnWorkout(after seconds: UInt64) {
        guard let mine = ownWorkout else { return }
        ownWorkout = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if WorkoutManager.shared.started == mine && WorkoutManager.shared.running { await WorkoutManager.shared.end() }
        }
    }
}

struct WatchIntervals: View {
    @ObservedObject private var runner = IntervalRunner.shared
    @AppStorage("intervalTrackWorkout") private var track = true
    @AppStorage("intervalWork") private var work = 40
    @AppStorage("intervalRest") private var rest = 20
    @AppStorage("intervalRounds") private var rounds = 8

    private var custom: IntervalPlan {
        IntervalPlan(title: "Custom", work: work, rest: rest, rounds: rounds, workoutKind: "HIIT", workName: "Work", restName: "Rest")
    }

    var body: some View {
        Group {
            if let plan = runner.plan {
                IntervalRunning(plan: plan, timer: runner.timer)
            } else {
                setup
            }
        }
        .navigationTitle("Intervals")
    }

    private var setup: some View {
        List {
            Section {
                ForEach(IntervalPlan.presets, id: \.title) { row($0) }
            }
            Section("Custom") {
                Stepper(value: $work, in: 5...600, step: 5) { Text("Work \(CountdownTimer.text(work))") }
                    .accessibilityLabel("Work time")
                    .accessibilityValue("\(work) seconds")
                Stepper(value: $rest, in: 5...600, step: 5) { Text("Rest \(CountdownTimer.text(rest))") }
                    .accessibilityLabel("Rest time")
                    .accessibilityValue("\(rest) seconds")
                Stepper(value: $rounds, in: 1...30) { Text("Rounds \(rounds)") }
                    .accessibilityLabel("Rounds")
                    .accessibilityValue("\(rounds)")
                row(custom)
            }
            Section {
                Toggle("Track as a workout", isOn: $track)
            } footer: {
                Text("A workout keeps the timer and taps going with your wrist down. It ends with the timer.")
            }
        }
        .disabled(runner.starting)
    }

    private func row(_ p: IntervalPlan) -> some View {
        Button {
            Task { await runner.start(p, trackWorkout: track) }
        } label: {
            VStack(alignment: .leading) {
                Text(p.title).font(.headline)
                Text(p.detail).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct IntervalRunning: View {
    let plan: IntervalPlan
    @ObservedObject var timer: CountdownTimer
    @ObservedObject private var runner = IntervalRunner.shared
    @ObservedObject private var workouts = WorkoutManager.shared

    private var isWork: Bool { runner.phase?.isWork ?? true }
    private var colour: Color { runner.finished ? W.lime : (isWork ? .green : W.water) }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if runner.finished {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(colour)
                        .accessibilityHidden(true)
                    Text("Finished").font(.headline)
                    Text("\(plan.rounds) rounds done").font(.caption2).foregroundStyle(.secondary)
                    Button("Done") { runner.close() }
                } else {
                    running
                }
                if workouts.running { HeartZoneLine() }
                if let msg = workouts.message, !workouts.running { Text(msg).font(.caption2).multilineTextAlignment(.center) }
            }
        }
    }

    @ViewBuilder private var running: some View {
        Text(isWork ? plan.workName : plan.restName)
            .font(.system(.title3, design: .rounded).weight(.bold))
            .foregroundStyle(colour)
        Text(CountdownTimer.text(timer.remaining))
            .font(.system(.largeTitle, design: .rounded).weight(.bold))
            .monospacedDigit()
            .foregroundStyle(timer.paused ? Color.orange : colour)
            .accessibilityLabel("\(timer.remaining) seconds left")
        Text("Round \(runner.phase?.round ?? 1) of \(plan.rounds)").font(.caption)
        HStack {
            Button(timer.paused ? "Resume" : "Pause") { runner.togglePause() }
            Button("Stop") { runner.close() }.tint(.red)
        }
    }
}
