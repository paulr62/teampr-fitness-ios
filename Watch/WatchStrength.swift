import SwiftUI
import WatchConnectivity
import WatchKit

// MARK: - Data

/// An exercise on the watch, with the top set from last time if the iPhone sent it.
struct WatchLift: Identifiable {
    let name: String
    let topKg: Double?
    let topReps: Int?
    var id: String { name }

    /// Used until the iPhone answers. The names match the app's exercise catalogue.
    static let builtIn = ["Goblet squat", "Back squat", "Leg press", "Lunge", "Romanian deadlift", "Deadlift",
                          "Glute bridge", "Hip thrust", "Push-up", "Bench press", "Dumbbell bench press",
                          "Dumbbell row", "Seated cable row", "Lat pulldown", "Pull-up", "Overhead press",
                          "Lateral raise", "Bicep curl", "Tricep extension", "Plank", "Dead bug", "Calf raise"]
    static let timed: Set<String> = ["Plank", "Dead bug"]

    init(name: String, topKg: Double? = nil, topReps: Int? = nil) {
        self.name = name
        self.topKg = topKg
        self.topReps = topReps
    }

    /// `lastTop` may be a weight in kg, or a set with `weightKg` and `reps`.
    init?(_ d: [String: Any]) {
        guard let name = d["name"] as? String else { return nil }
        let top = d["lastTop"] as? [String: Any]
        self.init(name: name,
                  topKg: (top?["weightKg"] as? NSNumber)?.doubleValue ?? (d["lastTop"] as? NSNumber)?.doubleValue,
                  topReps: (top?["reps"] as? NSNumber)?.intValue)
    }
}

/// Sends sets to the iPhone and keeps the recent exercises.
final class WatchStrengthStore: ObservableObject {
    static let shared = WatchStrengthStore()
    @Published var recent: [WatchLift] = []
    @Published var result: String?
    @Published var suggestion: String?

    /// Recent exercises first, then the rest of the built-in list.
    var lifts: [WatchLift] {
        let used = Set(recent.map(\.name))
        return recent + WatchLift.builtIn.filter { !used.contains($0) }.map { WatchLift(name: $0) }
    }

    func loadRecent() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["strengthRecent": true], replyHandler: { reply in
            let list = ((reply["exercises"] as? [[String: Any]]) ?? []).compactMap { WatchLift($0) }
            guard !list.isEmpty else { return }
            DispatchQueue.main.async { self.recent = list }
        }, errorHandler: { _ in })
    }

    func logSet(exercise: String, reps: Int, weightKg: Double) {
        let set: [String: Any] = ["exercise": exercise, "reps": reps, "weightKg": weightKg]
        let msg: [String: Any] = ["strengthSet": set, "iso": SharedStore.isoDate()]
        let later = "Set will be saved when your iPhone is nearby."
        suggestion = nil
        let session = WCSession.default
        guard session.activationState == .activated else {
            result = "Not saved. Open the app on your iPhone."
            return
        }
        guard session.isReachable else {
            session.transferUserInfo(msg)
            result = later
            return
        }
        result = "Saving…"
        session.sendMessage(msg, replyHandler: { reply in
            DispatchQueue.main.async { self.show(reply) }
        }, errorHandler: { _ in
            session.transferUserInfo(msg)
            DispatchQueue.main.async { self.result = later }
        })
    }

    private func show(_ reply: [String: Any]) {
        guard reply["ok"] as? Bool == true else {
            result = "Not saved: \((reply["error"] as? String) ?? "something went wrong.")"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        let best = reply["isPR"] as? Bool == true
        result = best ? "Saved. New personal best!" : "Set saved."
        if best { WKInterfaceDevice.current().play(.success) }
        if let s = reply["suggestion"] as? String, !s.isEmpty { suggestion = s }
    }
}

/// The rest between sets. Lives outside the screen so it keeps going if you leave.
final class RestTimer {
    static let shared = RestTimer()
    let timer = CountdownTimer()

    private init() {
        timer.onTick = { previous, left in
            if previous > 10 && left <= 10 { WKInterfaceDevice.current().play(.directionUp) }
        }
        timer.onFinish = { _ in WKInterfaceDevice.current().play(.notification) }
    }
}

// MARK: - Screens

struct WatchStrength: View {
    private enum Field: Hashable { case reps, weight }

    @ObservedObject private var store = WatchStrengthStore.shared
    @ObservedObject private var rest = RestTimer.shared.timer
    @AppStorage("strengthUnit") private var unit = "kg"
    @AppStorage("restSeconds") private var restSeconds = 90
    @AppStorage("lastExercise") private var exercise = "Goblet squat"
    @State private var reps = 8.0
    @State private var weight = 0.0      // in the chosen unit
    @State private var loaded = false
    @State private var hasHistory = false      // the numbers came from last time
    @FocusState private var field: Field?

    private var step: Double { unit == "lb" ? 2.5 : 1 }
    private var timed: Bool { WatchLift.timed.contains(exercise) }
    private var maxReps: Double { timed ? 600 : 100 }

    var body: some View {
        ScrollView {
            if rest.active {
                RestCountdown(timer: rest)
            } else {
                form
            }
        }
        .navigationTitle("Strength")
        .onAppear {
            store.loadRecent()
            if !loaded { prefill(store.lifts); loaded = true }
        }
    }

    private var form: some View {
        VStack(spacing: 8) {
            Picker("Exercise", selection: $exercise) {
                ForEach(store.lifts) { Text($0.name).tag($0.name) }
            }
            .pickerStyle(.navigationLink)
            .onChange(of: exercise) { prefill(store.lifts) }
            .onReceive(store.$recent) { list in
                if !hasHistory && list.contains(where: { $0.name == exercise }) { prefill(list) }
            }

            value(timed ? "Seconds" : "Reps", "\(Int(reps))", .reps)
                .digitalCrownRotation($reps, from: 1, through: maxReps, by: 1,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            value("Weight (\(unit))", weightText, .weight)
                .digitalCrownRotation($weight, from: 0, through: unit == "lb" ? 1100 : 500, by: step,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            Text("Tap a number, then turn the Digital Crown.")
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)

            Button("Log set") {
                field = nil
                store.logSet(exercise: exercise, reps: Int(reps.rounded()), weightKg: kilograms)
                RestTimer.shared.timer.start(seconds: restSeconds)
            }
            .tint(W.lime)
            SetResult()

            Stepper(value: $restSeconds, in: 30...300, step: 15) {
                Text("Rest \(CountdownTimer.text(restSeconds))").font(.caption)
            }
            .accessibilityLabel("Rest time")
            .accessibilityValue("\(restSeconds) seconds")
            Button("Start rest") { RestTimer.shared.timer.start(seconds: restSeconds) }
            Picker("Units", selection: unitChoice) {
                Text("kg").tag("kg")
                Text("lb").tag("lb")
            }
        }
    }

    /// Converts the weight on screen when the unit is changed.
    private var unitChoice: Binding<String> {
        Binding(get: { unit }, set: { new in
            guard new != unit else { return }
            let kg = kilograms
            unit = new
            weight = shown(kg)
        })
    }

    private var kilograms: Double {
        let kg = unit == "lb" ? weight / 2.20462 : weight
        return (kg * 100).rounded() / 100
    }

    private func shown(_ kg: Double) -> Double {
        let v = unit == "lb" ? kg * 2.20462 : kg
        return (v / step).rounded() * step
    }

    private var weightText: String {
        weight == weight.rounded() ? "\(Int(weight))" : String(format: "%.1f", weight)
    }

    private func prefill(_ lifts: [WatchLift]) {
        let lift = lifts.first { $0.name == exercise }
        hasHistory = lift?.topReps != nil || lift?.topKg != nil
        weight = shown(lift?.topKg ?? 0)
        reps = Double(lift?.topReps ?? (timed ? 30 : 8))
    }

    private func value(_ label: String, _ text: String, _ this: Field) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(text).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(field == this ? W.lime : Color.white.opacity(0.2), lineWidth: 2))
        .contentShape(Rectangle())
        .focusable()
        .focused($field, equals: this)
        .onTapGesture { field = this }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(text)
        .accessibilityAdjustableAction { direction in adjust(this, up: direction == .increment) }
    }

    private func adjust(_ f: Field, up: Bool) {
        let sign = up ? 1.0 : -1.0
        switch f {
        case .reps: reps = min(maxReps, max(1, reps + sign))
        case .weight: weight = max(0, weight + sign * step)
        }
    }
}

/// What the iPhone said about the last set.
private struct SetResult: View {
    @ObservedObject private var store = WatchStrengthStore.shared

    var body: some View {
        VStack(spacing: 2) {
            if let r = store.result { Text(r).font(.footnote.weight(.semibold)) }
            if let s = store.suggestion { Text("Suggestion: \(s)").font(.caption2).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.center)
    }
}

private struct RestCountdown: View {
    @ObservedObject var timer: CountdownTimer

    var body: some View {
        VStack(spacing: 8) {
            Text("Rest").font(.headline)
            Text(CountdownTimer.text(timer.remaining))
                .font(.system(.largeTitle, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(timer.remaining <= 10 ? Color.orange : Color.primary)
                .accessibilityLabel("\(timer.remaining) seconds of rest left")
            HStack {
                Button("+15 s") { timer.add(seconds: 15) }
                    .accessibilityLabel("Add 15 seconds")
                Button("Skip") { timer.stop() }
                    .accessibilityLabel("Skip rest")
            }
            SetResult()
        }
    }
}
