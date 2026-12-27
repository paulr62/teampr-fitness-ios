import SwiftUI
import UIKit

struct GuidedMove: Decodable {
    let name: String
    let seconds: Int
    let cue: String
    let symbol: String
}

struct GuidedRoutine: Decodable, Identifiable {
    let id: String
    let title: String
    let minutes: Int
    let moves: [GuidedMove]
}

// MARK: - List

struct RoutinesView: View {
    @State private var routines: [GuidedRoutine] = []
    @State private var playing: GuidedRoutine?
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.over)
                }
            }
            Section {
                ForEach(routines) { routine in
                    Button { playing = routine } label: { row(routine) }
                }
                if routines.isEmpty && error == nil { ProgressView() }
            } footer: {
                Text("Move gently, only as far as is comfortable, and stop if anything hurts.")
            }
        }
        .brandedList()
        .navigationTitle("Stretch and mobility")
        .task { await load() }
        .fullScreenCover(item: $playing) { routine in
            GuidedRoutinePlayer(routine: routine)
        }
    }

    private func row(_ routine: GuidedRoutine) -> some View {
        HStack {
            IconLabel(routine.title, routine.moves.first?.symbol ?? "figure.cooldown")
            Spacer()
            Text("\(routine.minutes) min")
                .foregroundStyle(Color.brandMuted)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func load() async {
        do {
            routines = try await API.call("getRoutines", as: [GuidedRoutine].self)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Guided player

struct GuidedRoutinePlayer: View {
    let routine: GuidedRoutine

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var remaining = 0
    @State private var paused = false
    @State private var finished = false

    private var move: GuidedMove? {
        routine.moves.indices.contains(index) ? routine.moves[index] : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if finished {
                        doneContent
                    } else if let move {
                        moveContent(move)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            }
            .background(Color.brandBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if !finished { controls }
            }
            .navigationTitle(routine.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: index)
        .sensoryFeedback(.success, trigger: finished)
        .task(id: "\(index) \(paused) \(finished)") { await countDown() }
        .onAppear {
            remaining = move?.seconds ?? 0
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { paused = true }
        }
    }

    @ViewBuilder private func moveContent(_ move: GuidedMove) -> some View {
        ProgressView(value: Double(index), total: Double(max(1, routine.moves.count)))
            .tint(Color.brand)
            .accessibilityLabel("Move \(index + 1) of \(routine.moves.count)")
        Text("Move \(index + 1) of \(routine.moves.count)")
            .font(.subheadline)
            .foregroundStyle(Color.brandMuted)
            .accessibilityHidden(true)
        Image(systemName: move.symbol)
            .scaledFont(72, weight: .semibold, design: .rounded, relativeTo: .largeTitle, cap: 110)
            .foregroundStyle(Color.brand)
            .accessibilityHidden(true)
        Text(move.name)
            .font(.system(.title, design: .rounded).weight(.bold))
            .multilineTextAlignment(.center)
        Text(move.cue)
            .font(.title3)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.brandMuted)
        countdown
        nextPreview
    }

    private var countdown: some View {
        Text("\(remaining)")
            .scaledFont(80, weight: .bold, design: .rounded, relativeTo: .largeTitle, cap: 120)
            .monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
            .animation(reduceMotion ? nil : .smooth, value: remaining)
            .accessibilityLabel("\(remaining) seconds left")
    }

    private var nextPreview: some View {
        let next = index + 1
        let text = routine.moves.indices.contains(next) ? "Next: \(routine.moves[next].name)" : "Last one"
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.brandMuted)
    }

    private var doneContent: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .scaledFont(72, relativeTo: .largeTitle, cap: 110)
                .foregroundStyle(Color.brand)
                .accessibilityHidden(true)
            Text("All done")
                .font(.system(.title, design: .rounded).weight(.bold))
            Button("Finish") { dismiss() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.onBrand)
                .controlSize(.large)
        }
    }

    private var controls: some View {
        HStack(spacing: 36) {
            control("backward.fill", "Previous move") { back() }
            control(paused ? "play.circle.fill" : "pause.circle.fill", paused ? "Resume" : "Pause", large: true) {
                paused.toggle()
            }
            control("forward.fill", "Skip to next move") { advance() }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func control(_ symbol: String, _ label: String, large: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(large ? .system(.largeTitle) : .system(.title2))
                .imageScale(large ? .large : .medium)
                .frame(minWidth: 56, minHeight: 56)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func countDown() async {
        guard !paused, !finished else { return }
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch {
                return
            }
            if remaining > 1 {
                remaining -= 1
            } else {
                advance()
                return
            }
        }
    }

    private func advance() {
        if index + 1 < routine.moves.count {
            show(index + 1)
        } else {
            finished = true
            UIApplication.shared.isIdleTimerDisabled = false
            announce("All done")
        }
    }

    private func back() {
        show(max(0, index - 1))
    }

    private func show(_ newIndex: Int) {
        guard routine.moves.indices.contains(newIndex) else { return }
        remaining = routine.moves[newIndex].seconds
        index = newIndex
        announce("\(routine.moves[newIndex].name). \(routine.moves[newIndex].cue)")
    }

    private func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}
