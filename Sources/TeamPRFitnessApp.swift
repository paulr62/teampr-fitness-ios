import SwiftUI
import SwiftData

@main
struct TeamPRFitnessApp: App {
    init() { Brand.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.brand)
        }
        .modelContainer(AppData.container)
    }
}

struct RootView: View {
    @AppStorage("onboardingDone") private var onboarded = API.mode != nil
    @AppStorage(AppPrefs.showMounjaroKey) private var showMounjaro = AppPrefs.showMounjaro

    var body: some View {
        if !onboarded || API.mode == nil {
            OnboardingView { onboarded = API.mode != nil }
        } else {
            TabView {
                TodayView()
                    .tabItem { Label("Today", systemImage: "sun.max") }
                WeighInView()
                    .tabItem { Label("Weigh in", systemImage: "scalemass") }
                ProgressTab()
                    .tabItem { Label("Progress", systemImage: "chart.line.downtrend.xyaxis") }
                if showMounjaro {
                    MounjaroTab()
                        .tabItem { Label("Mounjaro", systemImage: "syringe") }
                }
                MoreView()
                    .tabItem { Label("More", systemImage: "ellipsis.circle") }
            }
            .task { await RootView.keepAgeCurrent() }
        }
    }

    /// Phone-only mode: update the age used for targets on birthdays.
    static func keepAgeCurrent() async {
        guard API.mode == .phone else { return }
        let b = UserDefaults.standard.double(forKey: "birthday")
        guard b > 0, let p = try? await LocalBackend.shared.profile() else { return }
        let age = Calendar.current.dateComponents([.year], from: Date(timeIntervalSince1970: b), to: Date()).year ?? 0
        if age > 0 && Double(age) != p.age { try? await LocalBackend.shared.saveProfile(["age": age]) }
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
