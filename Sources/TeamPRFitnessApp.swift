import SwiftUI
import SwiftData

@main
struct TeamPRFitnessApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(AppData.container)
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            WeighInView()
                .tabItem { Label("Weigh in", systemImage: "scalemass") }
            DataView()
                .tabItem { Label("Data", systemImage: "externaldrive") }
            HealthCheckView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
        }
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
