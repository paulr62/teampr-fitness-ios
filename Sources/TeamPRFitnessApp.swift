import SwiftUI
import SwiftData
import UIKit

@main
struct TeamPRFitnessApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appearance") private var appearance = "system"
    init() {
        DemoMode.prepare()
        Brand.applyAppearance()
        // Once: show weights in lb, stone and kg together (asked for after a single unit was picked).
        if !UserDefaults.standard.bool(forKey: "unitsAllOnce") {
            UserDefaults.standard.set("all", forKey: Units.key)
            UserDefaults.standard.set(true, forKey: "unitsAllOnce")
        }
        // Started here too, so Health can wake the app in the background.
        HealthSync.shared.startBackgroundObservers()
        WatchBridge.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(.brand)
                .preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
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
    @State private var tab = 0
    @ObservedObject private var quick = QuickActions.shared
    @AppStorage("tourDone") private var tourDone = false
    @State private var incomingError: String?
    var body: some View {
        if let demo = DemoMode.screen {
            NavigationStack { if demo == "ai" { AISettingsView() } else { AICompareView() } }
        } else if !onboarded || API.mode == nil {
            OnboardingView { onboarded = API.mode != nil }
        } else {
            TabView(selection: $tab) {
                TodayView()
                    .tabItem { Label("Today", systemImage: "sun.max") }.tag(0)
                FoodTab()
                    .tabItem { Label("Food", systemImage: "fork.knife") }.tag(1)
                WeighInView()
                    .tabItem { Label("Weigh in", systemImage: "scalemass") }.tag(2)
                ProgressTab()
                    .tabItem { Label("Progress", systemImage: "chart.line.downtrend.xyaxis") }.tag(3)
                MoreView()
                    .tabItem { Label("More", systemImage: "ellipsis.circle") }.tag(4)
            }
            .modifier(MinimizeTabBarOnScroll())
            .onChange(of: quick.tab) { _, t in if let t { tab = t; quick.tab = nil } }
            .onAppear { if let t = quick.tab { tab = t; quick.tab = nil } }
            .fullScreenCover(isPresented: Binding(get: { !tourDone }, set: { if !$0 { tourDone = true } })) {
                TourView { tourDone = true }
            }
            .task {
                await Gemini.preload()
                await DemoMode.seedIfNeeded()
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


/// iOS 26: the tab bar shrinks as you scroll down a long screen and comes back when you scroll up.
struct MinimizeTabBarOnScroll: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}
