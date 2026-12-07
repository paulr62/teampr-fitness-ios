import SwiftUI

@main
struct TeamPRFitnessApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            HealthCheckView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
            ScaleLabView()
                .tabItem { Label("Scale", systemImage: "scalemass") }
        }
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
