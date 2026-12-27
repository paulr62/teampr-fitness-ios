import Foundation

/// One countdown, shared by the rest timer and the interval timer. It works from an end
/// date, so it stays right if the watch pauses the app while the wrist is down.
final class CountdownTimer: ObservableObject {
    @Published private(set) var remaining = 0
    @Published private(set) var active = false
    @Published private(set) var paused = false

    /// Called when the whole seconds left change.
    var onTick: ((_ previous: Int, _ left: Int) -> Void)?
    /// Called once at zero, with the time the countdown was due to end.
    var onFinish: ((_ end: Date) -> Void)?

    private var end = Date()
    private var leftWhenPaused: TimeInterval = 0
    private var ticker: Timer?

    func start(seconds: Int, from begin: Date = Date()) {
        end = begin.addingTimeInterval(TimeInterval(seconds))
        remaining = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        active = true
        paused = false
        run()
    }

    func add(seconds: Int) {
        guard active else { return }
        if paused {
            leftWhenPaused += TimeInterval(seconds)
            remaining = max(0, Int(leftWhenPaused.rounded(.up)))
        } else {
            end = end.addingTimeInterval(TimeInterval(seconds))
            remaining = max(0, Int(end.timeIntervalSinceNow.rounded(.up)))
        }
    }

    func pause() {
        guard active, !paused else { return }
        leftWhenPaused = max(0, end.timeIntervalSinceNow)
        paused = true
        ticker?.invalidate()
    }

    func resume() {
        guard active, paused else { return }
        end = Date().addingTimeInterval(leftWhenPaused)
        paused = false
        run()
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        active = false
        paused = false
        remaining = 0
    }

    static func text(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func run() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        guard active, !paused else { return }
        let left = end.timeIntervalSinceNow
        if left <= 0 {
            let due = end
            stop()
            onFinish?(due)
            return
        }
        let whole = Int(left.rounded(.up))
        if whole != remaining {
            let previous = remaining
            remaining = whole
            onTick?(previous, whole)
        }
    }
}
