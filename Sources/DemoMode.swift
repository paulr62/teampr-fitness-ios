import Foundation

#if DEBUG

/// Sample data for simulator screenshots, used only when the app is launched with the
/// `-PRDemo` argument (the build service does this). Never runs for a normal launch.
enum DemoMode {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-PRDemo") }

    /// The tab to open, from `-PRTab N`.
    static var startTab: Int? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-PRTab"), i + 1 < a.count else { return nil }
        return Int(a[i + 1])
    }

    /// A screen to open on its own, from `-PRScreen name`.
    static var screen: String? {
        let a = ProcessInfo.processInfo.arguments
        guard isOn, let i = a.firstIndex(of: "-PRScreen"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    /// Called from the app's init, before the first screen is chosen.
    @MainActor static func prepare() {
        guard isOn else { return }
        UserDefaults.standard.set(true, forKey: "onboardingDone")
        UserDefaults.standard.set(true, forKey: "tourDone")
        UserDefaults.standard.set("Paul", forKey: AppPrefs.nameKey)
        API.mode = .phone
        if let t = startTab { QuickActions.shared.tab = t }
    }

    /// Fills the phone store with a few weeks of weigh-ins, food, water and activity.
    @MainActor static func seedIfNeeded() async {
        guard isOn, !LocalBackend.shared.hasUser else { return }
        do {
            try await LocalBackend.shared.setupNewUser([
                "feet": 6, "inches": 3.2, "gender": "Male", "activity": 1.375, "age": 50, "deficit": 500,
                "plan": "lose", "pace": "moderate", "weightLbs": 226, "startWeight": 226, "goalWeight": 196,
            ])
            let cal = Calendar.current
            for d in stride(from: 35, through: 0, by: -1) {
                guard let day = cal.date(byAdding: .day, value: -d, to: Date()) else { continue }
                let iso = Parse.isoString(day)
                let wobble = sin(Double(d) * 1.7) * 0.9
                try? await API.run("saveWeight", [((222 - Double(35 - d) * 0.2 + wobble) * 10).rounded() / 10, iso])
                if d > 0 {
                    try? await API.run("ingestHealth", [["date": iso, "steps": 6500 + (d * 397) % 6000,
                                                         "sleepHours": 6.4 + Double(d % 5) * 0.35,
                                                         "restingHR": 58 + d % 4, "activeEnergy": 420 + (d * 53) % 300]])
                    try? await API.run("saveFoodItems", [[["name": "Porridge with berries", "cals": 380, "pro": 14, "fib": 9],
                                                          ["name": "Chicken salad wrap", "cals": 520, "pro": 38, "fib": 7],
                                                          ["name": "Salmon, potatoes and greens", "cals": 690, "pro": 44, "fib": 8]],
                                                         iso, "Dinner"])
                }
            }
            let today = Parse.isoString(Date())
            try? await API.run("saveFoodItems", [[["name": "Greek yoghurt and granola", "cals": 340, "pro": 22, "fib": 4]], today, "Breakfast"])
            try? await API.run("saveFoodItems", [[["name": "Chicken and rice bowl", "cals": 610, "pro": 46, "fib": 6]], today, "Lunch"])
            try? await API.run("addWater", [1250, today])
            try? await API.run("ingestHealth", [["date": today, "steps": 7412, "sleepHours": 7.2, "restingHR": 57, "hrv": 48, "activeEnergy": 310]])
            NotificationCenter.default.post(name: HealthSync.syncedNotification, object: nil)
        } catch {
            print("Demo seed failed: \(error)")
        }
    }
}

#else
/// Release and TestFlight builds: the screenshot demo mode isn't included.
enum DemoMode {
    static var isOn: Bool { false }
    static var screen: String? { nil }
    @MainActor static func prepare() {}
    @MainActor static func seedIfNeeded() async {}
}
#endif
