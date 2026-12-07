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
            HealthCheckView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
            ScaleLabView()
                .tabItem { Label("Scale", systemImage: "scalemass") }
            DataView()
                .tabItem { Label("Data", systemImage: "externaldrive") }
        }
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
