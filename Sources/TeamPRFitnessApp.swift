import SwiftUI
import SwiftData
import UIKit

@main
struct TeamPRFitnessApp: App {
    init() {
        Brand.applyAppearance()
        // Started here too, so Health can wake the app in the background.
        HealthSync.shared.startBackgroundObservers()
        WatchBridge.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.brand)
        }
        .modelContainer(AppData.container)
        .backgroundTask(.appRefresh(AutoBackup.taskID)) {
            await AutoBackup.runIfDue()
            AutoBackup.scheduleNightly()
        }
    }
}

struct RootView: View {
    @AppStorage("onboardingDone") private var onboarded = API.mode != nil
    @Environment(\.scenePhase) private var scenePhase
    @State private var incoming: IncomingRecipe?
    @State private var incomingError: String?
    var body: some View {
        if !onboarded || API.mode == nil {
            OnboardingView { onboarded = API.mode != nil }
        } else {
            TabView {
                TodayView()
                    .tabItem { Label("Today", systemImage: "sun.max") }
                FoodTab()
                    .tabItem { Label("Food", systemImage: "fork.knife") }
                WeighInView()
                    .tabItem { Label("Weigh in", systemImage: "scalemass") }
                ProgressTab()
                    .tabItem { Label("Progress", systemImage: "chart.line.downtrend.xyaxis") }
                MoreView()
                    .tabItem { Label("More", systemImage: "ellipsis.circle") }
            }
            .task {
                await RootView.keepAgeCurrent()
                HealthSync.shared.startBackgroundObservers()
                await HealthSync.shared.syncIfDue()
            }
            .onOpenURL { url in
                guard url.pathExtension.lowercased() == "prrecipe" else { return }
                do { incoming = IncomingRecipe(recipe: try SharedRecipe.read(url)) }
                catch { incomingError = error.localizedDescription }
            }
            .sheet(item: $incoming) { r in
                RecipeEditorView(startName: r.recipe.name, startItems: r.recipe.items, startServings: r.recipe.servings) {}
            }
            .alert("Couldn't open that recipe", isPresented: Binding(get: { incomingError != nil }, set: { if !$0 { incomingError = nil } })) {
                Button("OK") {}
            } message: { Text(incomingError ?? "") }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await HealthSync.shared.syncIfDue() } }
                if phase == .background { RootView.backupInBackground() }
            }
        }
    }

    /// When you leave the app: today's automatic backup, if it hasn't run yet.
    static func backupInBackground() {
        guard AutoBackup.enabled else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask(withName: "backup") {
            UIApplication.shared.endBackgroundTask(id)
        }
        Task {
            await AutoBackup.runIfDue()
            AutoBackup.scheduleNightly()
            UIApplication.shared.endBackgroundTask(id)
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
